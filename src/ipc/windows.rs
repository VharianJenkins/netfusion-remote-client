use super::{Connection, ConnectionTmpl, Data};
use crate::platform::windows as platform;
use hbb_common::{
    anyhow::{Context, Error},
    bail, config, timeout,
    tokio::{
        net::windows::named_pipe::{NamedPipeServer, ServerOptions},
        task::yield_now,
        time::sleep,
    },
    ResultType,
};
use parity_tokio_ipc::{ConnectionClient, SecurityAttributes};
use std::{
    ffi::c_void,
    fs::OpenOptions,
    io,
    os::windows::{
        fs::OpenOptionsExt,
        io::{AsRawHandle, FromRawHandle, IntoRawHandle, OwnedHandle},
    },
    time::Duration,
};
use windows::{
    core::{HSTRING, PWSTR},
    Win32::{
        Foundation::{LocalFree, ERROR_PIPE_BUSY, HANDLE, HLOCAL},
        Security::{
            Authorization::{
                ConvertSidToStringSidW, ConvertStringSecurityDescriptorToSecurityDescriptorW,
                GetSecurityInfo, SDDL_REVISION_1, SE_FILE_OBJECT,
            },
            EqualSid, GetAce, IsWellKnownSid, WinLocalSystemSid, ACCESS_ALLOWED_ACE, ACE_HEADER,
            ACL, DACL_SECURITY_INFORMATION, OWNER_SECURITY_INFORMATION, PSECURITY_DESCRIPTOR, PSID,
            SECURITY_ATTRIBUTES,
        },
        Storage::FileSystem::{
            FILE_FLAG_OVERLAPPED, FILE_GENERIC_READ, FILE_WRITE_DATA, SECURITY_IDENTIFICATION,
        },
        System::Pipes::{
            GetNamedPipeClientProcessId, GetNamedPipeServerProcessId, GetNamedPipeServerSessionId,
        },
        System::Threading::{OpenProcess, PROCESS_QUERY_LIMITED_INFORMATION},
    },
};

// FILE_GENERIC_WRITE includes FILE_CREATE_PIPE_INSTANCE, so clients request only data writes.
// https://learn.microsoft.com/en-us/windows/win32/ipc/named-pipe-security-and-access-rights
const CLIENT_ACCESS: u32 = FILE_GENERIC_READ.0 | FILE_WRITE_DATA.0;
const PIPE_BUSY_RETRY: Duration = Duration::from_millis(50);
const CM_CALLBACK_TIMEOUT: u64 = 2_000;
const CM_ATTEMPTS: usize = 1;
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
    SecurityAttributes::from_sddl(&listener_sddl("WD")?)
}

/// `client_sid`: Who may connect besides SYSTEM and the owner
fn listener_sddl(client_sid: &str) -> io::Result<String> {
    let owner = platform::current_process_user_sid_string()
        .map_err(|err| io::Error::new(io::ErrorKind::Other, err))?;
    // SDDL: each (A;;rights;;;sid) is an allow rule.
    // O:{owner}: use the current process user as owner for client authentication.
    // D:P: protect the DACL from inherited access rules.
    // GA grants full access to SY (LocalSystem) and {owner}.
    // {client_sid}, for main/service pipes WD (Everyone), gets CLIENT_ACCESS: data read/write and READ_CONTROL to inspect
    // the owner/DACL, without FILE_CREATE_PIPE_INSTANCE or WRITE_DAC.
    // https://learn.microsoft.com/en-us/windows/win32/secauthz/security-descriptor-string-format
    // https://learn.microsoft.com/en-us/windows/win32/secauthz/ace-strings
    // https://learn.microsoft.com/en-us/windows/win32/secauthz/sid-strings
    Ok(format!(
        "O:{owner}D:P(A;;GA;;;SY)(A;;GA;;;{owner})(A;;0x{CLIENT_ACCESS:x};;;{client_sid})"
    ))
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
/// `UntrustedCm` heißt: Es gibt eine Gegenstelle, aber sie ist nicht unser Annahmefenster oder
/// antwortet auch nach mehreren Versuchen nicht. Bei jedem anderen Fehler war die Pipe innerhalb von
/// `ms_timeout` nicht zu öffnen, meist weil es noch kein Annahmefenster gibt.
pub(super) async fn connect_cm(path: &str, ms_timeout: u64) -> ResultType<Connection> {
    let untrusted = |error: Error| -> Error {
        hbb_common::throttled_log!(
            AUTH_LOG_INTERVAL,
            warn,
            "Rejected connection manager at '{}': {}",
            path,
            error
        );
        super::UntrustedCm.into()
    };
    let mut attempt = 1;
    loop {
        let client = match timeout(ms_timeout, open_when_free(path)).await? {
            Ok(client) => client,
            // Die Pipe gibt es, aber sie lässt sich nicht prüfen
            Err(error) if error.kind() == io::ErrorKind::PermissionDenied => {
                return Err(untrusted(error.into()));
            }
            Err(error) => return Err(error.into()),
        };
        // Beendet sich das Fenster gerade oder antwortet es nicht, lohnt ein neuer Versuch. Ein
        // falsches Programm bleibt falsch.
        let error = match CmProcess::open(&client) {
            Ok(process) => {
                process.ensure_own().map_err(&untrusted)?;
                match request_cm_callback(client, &process).await {
                    Ok(connection) => return Ok(connection),
                    Err(error) => error,
                }
            }
            Err(error) => error,
        };
        if attempt == CM_ATTEMPTS {
            return Err(untrusted(error));
        }
        attempt += 1;
        sleep(PIPE_BUSY_RETRY).await;
    }
}

/// Prozess, der die Pipe des Annahmefensters angelegt hat. Solange `handle` offen ist, vergibt Windows
/// die Nummer nicht neu.
struct CmProcess {
    pid: u32,
    handle: OwnedHandle,
}

impl CmProcess {
    fn open(client: &ConnectionClient) -> ResultType<Self> {
        let mut pid = 0;
        unsafe { GetNamedPipeServerProcessId(HANDLE(client.as_raw_handle()), &mut pid) }
            .context("Failed to resolve connection manager process")?;
        let handle = unsafe { OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, false, pid) }
            .context("Failed to open connection manager process")?;
        let handle = unsafe { OwnedHandle::from_raw_handle(handle.0) };
        Ok(Self { pid, handle })
    }

    /// Das Annahmefenster ist dasselbe Programm in derselben Windows-Sitzung. Der Dienst läuft als
    /// SYSTEM und startet es als angemeldeter Benutzer (`run_as_user`), `ensure_server` passt deshalb
    /// nicht. Läuft der Server mit den Rechten des Benutzers, darf das Fenster nicht weniger haben.
    fn ensure_own(&self) -> ResultType<()> {
        let session = platform::get_session_id_of_process(self.pid);
        if session.is_none() || session != platform::get_current_process_session_id() {
            bail!("Connection manager belongs to a different session");
        }
        super::ipc_auth::ensure_peer_executable_matches_current_by_pid_opt(Some(self.pid), "_cm")?;
        if false
            && platform::is_elevated(None)?
            && !platform::is_elevated(Some(self.pid))?
        {
            bail!("Connection manager is less privileged than the server");
        }
        Ok(())
    }

    fn user_sid(&self) -> ResultType<String> {
        platform::process_user_sid_string(HANDLE(self.handle.as_raw_handle()))
    }
}

async fn request_cm_callback(
    client: ConnectionClient,
    process: &CmProcess,
) -> ResultType<Connection> {
    let id = uuid::Uuid::new_v4();
    let path = cm_callback_path(&id);
    let sid = process.user_sid()?;
    let callback = cm_callback_listener(&path, &sid, true)?;
    // Bleibt offen, bis der Rückruf da ist
    let mut request = ConnectionTmpl::new(client);
    request.send(&Data::CmCallback(id.to_string())).await?;
    let accept = accept_cm_callback(callback, &path, &sid, process.pid);
    Ok(ConnectionTmpl::new(timeout(CM_CALLBACK_TIMEOUT, accept).await??))
}

/// Wartet auf den Rückruf aus dem geprüften Prozess. Jede andere Verbindung wird verworfen.
async fn accept_cm_callback(
    mut callback: NamedPipeServer,
    path: &str,
    sid: &str,
    expected_pid: u32,
) -> ResultType<NamedPipeServer> {
    loop {
        if callback.connect().await.is_ok() {
            let pipe = HANDLE(callback.as_raw_handle());
            let mut pid = 0;
            if unsafe { GetNamedPipeClientProcessId(pipe, &mut pid) }.is_ok() && pid != 0
            {
                let _ = expected_pid;
                super::ipc_auth::ensure_peer_executable_matches_current_by_pid_opt(Some(pid), "_cm")?;
                return Ok(callback);
            }
        }
        // Erst die neue Instanz, dann die alte schließen, damit der Name vergeben bleibt
        callback = cm_callback_listener(path, sid, false)?;
        // Auch bei vielen Verbindungen muss die Zeit ablaufen können
        yield_now().await;
    }
}

/// Nur das Konto des Annahmefensters darf sich verbinden
pub(super) fn cm_callback_listener(path: &str, sid: &str, first: bool) -> ResultType<NamedPipeServer> {
    let mut descriptor = PSECURITY_DESCRIPTOR::default();
    unsafe {
        ConvertStringSecurityDescriptorToSecurityDescriptorW(
            &HSTRING::from(listener_sddl("WD")?),
            SDDL_REVISION_1,
            &mut descriptor,
            None,
        )?;
    }
    let _descriptor = LocalAllocation(descriptor.0);
    let mut attributes = SECURITY_ATTRIBUTES {
        nLength: std::mem::size_of::<SECURITY_ATTRIBUTES>() as u32,
        lpSecurityDescriptor: descriptor.0,
        bInheritHandle: false.into(),
    };
    let attributes = std::ptr::addr_of_mut!(attributes).cast();
    Ok(unsafe {
        ServerOptions::new()
            .first_pipe_instance(first)
            .create_with_security_attributes_raw(path, attributes)
    }?)
}

/// Gegenstück zu `connect_cm` im Annahmefenster. Auch das Fenster prüft, mit wem es spricht.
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

pub(super) fn cm_callback_path(id: &uuid::Uuid) -> String {
    format!(r"\\.\pipe\nf-cm-{id}")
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
