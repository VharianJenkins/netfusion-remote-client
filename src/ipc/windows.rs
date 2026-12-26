use super::{Connection, ConnectionTmpl, Data};
use crate::platform::windows as platform;
use hbb_common::{
    anyhow::{Context, Error},
    bail, config, timeout,
    tokio::time::sleep,
    ResultType,
};
use parity_tokio_ipc::{ConnectionClient, Endpoint, SecurityAttributes};
use std::{
    ffi::c_void,
    fs::OpenOptions,
    io,
    os::windows::{
        fs::OpenOptionsExt,
        io::{AsRawHandle, IntoRawHandle},
    },
    time::Duration,
};
use windows::{
    core::PWSTR,
    Win32::{
        Foundation::{LocalFree, ERROR_PIPE_BUSY, HANDLE, HLOCAL},
        Security::{
            Authorization::{ConvertSidToStringSidW, GetSecurityInfo, SE_FILE_OBJECT},
            EqualSid, GetAce, IsWellKnownSid, WinLocalSystemSid, ACCESS_ALLOWED_ACE, ACE_HEADER,
            ACL, DACL_SECURITY_INFORMATION, OWNER_SECURITY_INFORMATION, PSECURITY_DESCRIPTOR, PSID,
        },
        Storage::FileSystem::{
            FILE_FLAG_OVERLAPPED, FILE_GENERIC_READ, FILE_WRITE_DATA, SECURITY_IDENTIFICATION,
        },
        System::Pipes::{
            GetNamedPipeClientProcessId, GetNamedPipeServerProcessId, GetNamedPipeServerSessionId,
        },
    },
};

// FILE_GENERIC_WRITE includes FILE_CREATE_PIPE_INSTANCE, so clients request only data writes.
// https://learn.microsoft.com/en-us/windows/win32/ipc/named-pipe-security-and-access-rights
const CLIENT_ACCESS: u32 = FILE_GENERIC_READ.0 | FILE_WRITE_DATA.0;
const PIPE_BUSY_RETRY: Duration = Duration::from_millis(50);
const CM_CALLBACK_TIMEOUT: u64 = 3_000;
const AUTH_LOG_INTERVAL: Duration = Duration::from_secs(5);
const SYSTEM_SID: &str = "S-1-5-18";
const ACCESS_ALLOWED_ACE_TYPE_U8: u8 = 0;

struct LocalAllocation(*mut c_void);

impl Drop for LocalAllocation {
    fn drop(&mut self) {
        unsafe { LocalFree(Some(HLOCAL(self.0))) };
    }
}

/// Restricts creation of main/service pipe instances to SYSTEM and the owner.
///
/// Windows checks the existing pipe's DACL when CreateNamedPipe opens another
/// server instance of the same name. It requires FILE_CREATE_PIPE_INSTANCE,
/// even if the caller supplies a different security descriptor.
///
/// The ACL checks identities, so another process running as the owner may still
/// create instances. It also cannot stop an attacker from creating the name first.
/// Clients must still authenticate the server in connect(); name squatting can
/// still deny service.
pub(super) fn listener_security_attributes() -> io::Result<SecurityAttributes> {
    let owner = platform::current_process_user_sid_string()
        .map_err(|err| io::Error::new(io::ErrorKind::Other, err))?;
    // SDDL: each (A;;rights;;;sid) is an allow rule.
    // O:{owner}: use the current process user as owner for client authentication.
    // D:P: protect the DACL from inherited access rules.
    // GA grants full access to SY (LocalSystem) and {owner}.
    // WD (Everyone) gets CLIENT_ACCESS: data read/write and READ_CONTROL to inspect
    // the owner/DACL, without FILE_CREATE_PIPE_INSTANCE or WRITE_DAC.
    // https://learn.microsoft.com/en-us/windows/win32/secauthz/security-descriptor-string-format
    // https://learn.microsoft.com/en-us/windows/win32/secauthz/ace-strings
    // https://learn.microsoft.com/en-us/windows/win32/secauthz/sid-strings
    let sddl = format!("O:{owner}D:P(A;;GA;;;SY)(A;;GA;;;{owner})(A;;0x{CLIENT_ACCESS:x};;;WD)");
    SecurityAttributes::from_sddl(&sddl)
}

fn open_pipe(path: &str) -> io::Result<ConnectionClient> {
    let file = OpenOptions::new()
        .access_mode(CLIENT_ACCESS)
        .share_mode(0)
        .custom_flags(FILE_FLAG_OVERLAPPED.0)
        .security_qos_flags(SECURITY_IDENTIFICATION.0)
        .open(path)?;
    // Tokio takes ownership of the handle, including when registration fails.
    unsafe { ConnectionClient::from_raw_handle(file.into_raw_handle()) }
}

/// Authenticates a main/service pipe before exposing it for application data.
/// All accepted pipes need a restricted DACL. Service pipes require SYSTEM
/// ownership; main IPC also accepts same-user servers with a matching session
/// and executable, and no lower elevation than the client.
/// The caller must enforce the timeout, including retries while all instances are busy.
pub(super) async fn connect(path: &str, postfix: &str) -> ResultType<ConnectionClient> {
    let client = open_when_free(path).await?;
    // The UI can own the main pipe while an installed service is unavailable.
    if let Err(error) = ensure_server(&client, config::is_service_ipc_postfix(postfix)) {
        hbb_common::throttled_log!(
            AUTH_LOG_INTERVAL,
            warn,
            "Rejected untrusted Windows IPC server at '{}': {}",
            path,
            error
        );
        return Err(error);
    }
    Ok(client)
}

async fn open_when_free(path: &str) -> io::Result<ConnectionClient> {
    loop {
        match open_pipe(path) {
            Err(error) if error.raw_os_error() == Some(ERROR_PIPE_BUSY.0 as i32) => {
                sleep(PIPE_BUSY_RETRY).await;
            }
            result => return result,
        }
    }
}

/// NetFusion Remote: Verbindet mit dem Annahmefenster und prüft die Gegenstelle, bevor Daten fließen.
///
/// Zur Pipe nennt Windows nur den Prozess, der sie angelegt hat, nicht den hinter der einzelnen
/// Instanz. Deshalb ruft das Annahmefenster über eine eigene Pipe zurück (`answer_cm`). Dort nennt
/// Windows den Prozess, der die Verbindung geöffnet hat. Nur sie wird weiter benutzt.
///
/// Jeder andere Fehler als `UntrustedCm` heißt, dass es das Annahmefenster noch nicht gibt.
/// `ms_timeout` gilt für das Öffnen der Pipe, danach gilt `CM_CALLBACK_TIMEOUT`.
pub(super) async fn connect_cm(path: &str, ms_timeout: u64) -> ResultType<Connection> {
    let client = match timeout(ms_timeout, open_when_free(path)).await? {
        // Die Pipe gibt es, aber sie lässt sich nicht prüfen
        Err(error) if error.kind() != io::ErrorKind::PermissionDenied => return Err(error.into()),
        result => result,
    };
    let verified = async { request_cm_callback(client?).await };
    verified.await.map_err(|error: Error| {
        hbb_common::throttled_log!(
            AUTH_LOG_INTERVAL,
            warn,
            "Rejected connection manager at '{}': {}",
            path,
            error
        );
        super::UntrustedCm.into()
    })
}

async fn request_cm_callback(client: ConnectionClient) -> ResultType<Connection> {
    let mut pid = 0;
    unsafe { GetNamedPipeServerProcessId(HANDLE(client.as_raw_handle()), &mut pid) }
        .context("Failed to resolve connection manager process")?;
    ensure_cm_process(pid)?;

    let id = uuid::Uuid::new_v4();
    let mut endpoint = Endpoint::new(cm_callback_path(&id));
    endpoint.set_security_attributes(listener_security_attributes()?);
    let mut incoming = endpoint.incoming()?;
    let mut request = ConnectionTmpl::new(client);
    request.send(&Data::CmCallback(id.to_string())).await?;
    let callback = timeout(CM_CALLBACK_TIMEOUT, incoming.next())
        .await?
        .context("Callback pipe is closed")??;
    let mut pid = 0;
    unsafe { GetNamedPipeClientProcessId(HANDLE(callback.as_raw_handle()), &mut pid) }
        .context("Failed to resolve callback process")?;
    ensure_cm_process(pid)?;
    Ok(ConnectionTmpl::new(callback))
}

/// Gegenstück zu `connect_cm` im Annahmefenster
pub(super) async fn answer_cm(
    mut request: Connection,
) -> ResultType<ConnectionTmpl<ConnectionClient>> {
    let Some(Data::CmCallback(id)) = request.next_timeout(CM_CALLBACK_TIMEOUT).await? else {
        bail!("Expected a callback request");
    };
    // Nur die Kennung kommt von außen, nie ein Pfad
    let path = cm_callback_path(&id.parse()?);
    let client = timeout(CM_CALLBACK_TIMEOUT, open_when_free(&path)).await??;
    Ok(ConnectionTmpl::new(client))
}

fn cm_callback_path(id: &uuid::Uuid) -> String {
    format!(r"\\.\pipe\nf-cm-{id}")
}

/// Das Annahmefenster ist dasselbe Programm in derselben Windows-Sitzung. Der Dienst läuft als SYSTEM
/// und startet es als angemeldeter Benutzer (`run_as_user`), `ensure_server` passt deshalb nicht.
/// Läuft der Server mit den Rechten des Benutzers, darf das Fenster nicht weniger Rechte haben.
fn ensure_cm_process(pid: u32) -> ResultType<()> {
    if pid == 0 {
        bail!("Connection manager process is unavailable");
    }
    let session = platform::get_session_id_of_process(pid);
    if session.is_none() || session != platform::get_current_process_session_id() {
        bail!("Connection manager belongs to a different session");
    }
    super::ipc_auth::ensure_peer_executable_matches_current_by_pid_opt(Some(pid), "_cm")?;
    if !platform::is_root() && platform::is_elevated(None)? && !platform::is_elevated(Some(pid))? {
        bail!("Connection manager is less privileged than the server");
    }
    Ok(())
}

fn ensure_server(client: &ConnectionClient, require_system: bool) -> ResultType<()> {
    let pipe = HANDLE(client.as_raw_handle());
    let mut pid = 0;
    unsafe { GetNamedPipeServerProcessId(pipe, &mut pid) }
        .context("Failed to resolve IPC server process")?;
    if pid == 0 {
        bail!("IPC server process is unavailable");
    }
    if ensure_pipe_security(pipe, require_system)? {
        return Ok(());
    }
    let mut session = 0;
    unsafe { GetNamedPipeServerSessionId(pipe, &mut session) }
        .context("Failed to resolve IPC server session")?;
    if platform::get_current_process_session_id() != Some(session) {
        bail!("IPC server belongs to a different session");
    }
    super::ipc_auth::ensure_peer_executable_matches_current_by_pid_opt(Some(pid), "")?;
    if platform::is_elevated(None)? && !platform::is_elevated(Some(pid))? {
        bail!("IPC server is less privileged than the client");
    }
    Ok(())
}

fn ensure_pipe_security(pipe: HANDLE, require_system: bool) -> ResultType<bool> {
    let mut owner = PSID::default();
    let mut dacl = std::ptr::null_mut();
    let mut descriptor = PSECURITY_DESCRIPTOR::default();
    unsafe {
        GetSecurityInfo(
            pipe,
            SE_FILE_OBJECT,
            OWNER_SECURITY_INFORMATION | DACL_SECURITY_INFORMATION,
            Some(&mut owner),
            None,
            Some(&mut dacl),
            None,
            Some(&mut descriptor),
        )
        .ok()
        .context("Failed to read IPC server security descriptor")?;
    }
    let _descriptor = LocalAllocation(descriptor.0);
    if owner.0.is_null() || dacl.is_null() {
        bail!("IPC server has no owner or restricted DACL");
    }
    let owner_string = sid_string(owner)?;
    let system = owner_string == SYSTEM_SID;
    if !system && (require_system || owner_string != platform::current_process_user_sid_string()?) {
        bail!("IPC server is not owned by the expected identity");
    }
    // SYSTEM ownership alone is insufficient: a legacy DACL allows rogue extra instances.
    // Together these checks authenticate installed pipes without opening SYSTEM process tokens.
    ensure_restricted_dacl(dacl, owner)?;
    Ok(system)
}

fn ensure_restricted_dacl(dacl: *const ACL, owner: PSID) -> ResultType<()> {
    for index in 0..unsafe { (*dacl).AceCount } {
        let mut ace = std::ptr::null_mut();
        unsafe { GetAce(dacl, index.into(), &mut ace) }
            .context("Failed to read IPC server access rule")?;
        let header = unsafe { &*(ace as *const ACE_HEADER) };
        if header.AceType != ACCESS_ALLOWED_ACE_TYPE_U8
            || usize::from(header.AceSize) < std::mem::size_of::<ACCESS_ALLOWED_ACE>()
        {
            bail!("Unsupported IPC server access rule");
        }
        let ace = unsafe { &*(ace as *const ACCESS_ALLOWED_ACE) };
        let sid = PSID(std::ptr::addr_of!(ace.SidStart) as *mut c_void);
        let trusted = unsafe {
            EqualSid(sid, owner).is_ok() || IsWellKnownSid(sid, WinLocalSystemSid).as_bool()
        };
        if !trusted && ace.Mask & !CLIENT_ACCESS != 0 {
            bail!("IPC server grants untrusted users more than client access");
        }
    }
    Ok(())
}

fn sid_string(sid: PSID) -> ResultType<String> {
    let mut string = PWSTR::null();
    unsafe { ConvertSidToStringSidW(sid, &mut string) }?;
    let _string = LocalAllocation(string.0.cast());
    Ok(unsafe { string.to_string() }?)
}

#[cfg(test)]
#[path = "windows_tests.rs"]
mod tests;
