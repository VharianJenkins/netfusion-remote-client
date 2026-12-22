use std::sync::{Arc, RwLock};

use crate::client::*;
use crate::port_forward_mux::{Claim, Tunnel, CHANNEL_WINDOW};
use hbb_common::{
    allow_err, bail,
    config::READ_TIMEOUT,
    futures::StreamExt,
    log,
    protobuf::Message as _,
    rendezvous_proto::ConnType,
    tcp, timeout,
    tokio::{self, net::TcpStream, sync::mpsc},
    tokio_util::codec::{BytesCodec, Framed},
    ResultType, Stream,
};
use base::message_proto::*;

fn run_rdp(port: u16, name: &str) {
    std::process::Command::new("cmdkey")
        .arg("/delete:localhost")
        .output()
        .ok();
    let username = std::env::var("rdp_username").unwrap_or_default();
    let password = std::env::var("rdp_password").unwrap_or_default();
    if !username.is_empty() || !password.is_empty() {
        let mut args = vec!["/generic:localhost".to_owned()];
        if !username.is_empty() {
            args.push(format!("/user:{}", username));
        }
        if !password.is_empty() {
            args.push(format!("/pass:{}", password));
        }
        std::process::Command::new("cmdkey")
            .args(&args)
            .output()
            .ok();
    }
    // Keep using /v instead of a generated .rdp file: mstsc then preserves the
    // user's Default.rdp settings and avoids unsigned-file warnings or policies.
    match std::process::Command::new("mstsc")
        .arg(format!("/v:localhost:{}", port))
        .spawn()
    {
        Ok(child) => {
            #[cfg(windows)]
            crate::platform::set_rdp_window_title(child, name.to_owned());
            #[cfg(not(windows))]
            let _ = (child, name);
        }
        Err(err) => log::warn!("Failed to launch mstsc: {}", err),
    }
}

// Show the peer identity with its hostname, using the ID when no alias exists.
fn rdp_display_name(lc: &Arc<RwLock<LoginConfigHandler>>, id: &str) -> String {
    let lc = lc.read().unwrap();
    let alias = lc
        .options
        .get("alias")
        .map(|s| s.trim())
        .unwrap_or_default();
    let hostname = lc.info.hostname.trim();
    let identity = if !alias.is_empty() { alias } else { id };
    if hostname.is_empty() || hostname == identity {
        identity.to_owned()
    } else {
        format!("{} ({})", identity, hostname)
    }
}

pub async fn listen(
    id: String,
    password: String,
    port: i32,
    interface: impl Interface,
    ui_receiver: mpsc::UnboundedReceiver<Data>,
    key: &str,
    token: &str,
    lc: Arc<RwLock<LoginConfigHandler>>,
    remote_host: String,
    remote_port: i32,
) -> ResultType<()> {
    // Vor allem anderen, sonst ginge bei RDP schon das Fenster von Windows auf
    if refuse_foreign_address(&interface) {
        return Ok(());
    }
    let listener = tcp::new_listener(format!("127.0.0.1:{}", port), true).await?;
    let addr = listener.local_addr()?;
    log::info!("listening on port {:?}", addr);
    let is_rdp = port == 0;
    if is_rdp {
        run_rdp(addr.port(), &rdp_display_name(&lc, &id));
    }
    let mut ui_receiver = ui_receiver;
    // One tunnel per mapping; the listener drops it on its way out, and that
    // ends the tunnel.
    let tunnel = Tunnel::new();
    loop {
        tokio::select! {
            Ok((forward, addr)) = listener.accept() => {
                log::info!("new connection from {:?}", addr);
                // NetFusion Remote: Portweiterleitung nur mit Mux
                match tunnel.claim() {
                    Claim::Muxed(handle) => {
                        if let Err(e) = handle.open(&remote_host, remote_port, forward, Vec::new()) {
                            log::debug!("cannot open channel for {:?}: {}", addr, e);
                        }
                    }
                    Claim::Claimed => {
                        if establish_tunnel(&tunnel, &id, &password, &mut ui_receiver, &interface, forward, addr, key, token, is_rdp, &remote_host, remote_port).await {
                            break;
                        }
                    }
                }
            }
            d = ui_receiver.recv() => {
                match d {
                    Some(Data::Close) => {
                        break;
                    }
                    Some(Data::NewRDP) => {
                        println!("receive run_rdp from ui_receiver");
                        run_rdp(addr.port(), &rdp_display_name(&lc, &id));
                    }
                    _ => {}
                }
            }
        }
    }
    Ok(())
}

/// A mapping's login is built from the window's shared handler:
/// `create_login_msg` reads `port_forward` and `port_forward_multiplex`,
/// `handle_login_from_ui` reads `hash`. Mappings log in concurrently, so each
/// fills them and sends under the window's turn lock, or one login carried
/// another mapping's target or answered another's challenge.
async fn login_with_hash(
    interface: &impl Interface,
    password: &str,
    hash: Hash,
    remote_host: &str,
    remote_port: i32,
    mux: bool,
    trust: &mut crate::trusted_devices::client::Session,
    stream: &mut Stream,
) -> bool {
    let lc = interface.get_lch();
    let turn = lc.read().unwrap().port_forward_login_turn.clone();
    let _turn = turn.lock().await;
    lc.write().unwrap().port_forward = (remote_host.to_owned(), remote_port);
    lc.write().unwrap().port_forward_multiplex = mux;
    interface.handle_hash(password, hash, trust, stream).await
}

type UiLogin = (String, String, String, bool);

/// This connection's `Hash`. The window's password prompt is broadcast to
/// every mapping and can reach this one first, so a password typed while
/// the `Hash` was on its way is kept and answers it now, rather than being
/// dropped in the hope that the mapping which prompted has already stored
/// it in the shared handler.
async fn hash_arrived(
    interface: &impl Interface,
    password: &str,
    hash: Hash,
    pending_login: Option<UiLogin>,
    remote_host: &str,
    remote_port: i32,
    mux: bool,
    trust: &mut crate::trusted_devices::client::Session,
    stream: &mut Stream,
) -> bool {
    match pending_login {
        Some(login) => {
            login_from_ui(interface, &hash, login, remote_host, remote_port, mux, trust, stream).await;
            true
        }
        None => login_with_hash(interface, password, hash, remote_host, remote_port, mux, trust, stream).await,
    }
}

/// The window's password prompt is broadcast to every mapping; this one
/// answers it with its own challenge.
async fn login_from_ui(
    interface: &impl Interface,
    hash: &Hash,
    login: UiLogin,
    remote_host: &str,
    remote_port: i32,
    mux: bool,
    trust: &mut crate::trusted_devices::client::Session,
    stream: &mut Stream,
) {
    let lc = interface.get_lch();
    let turn = lc.read().unwrap().port_forward_login_turn.clone();
    let _turn = turn.lock().await;
    {
        let mut lc = lc.write().unwrap();
        lc.port_forward = (remote_host.to_owned(), remote_port);
        lc.port_forward_multiplex = mux;
        lc.set_hash(hash.clone());
    }
    let (os_username, os_password, password, remember) = login;
    interface
        .handle_login_from_ui(os_username, os_password, password, remember, trust, stream)
        .await;
}

/// The first accept of a mapping. It logs in asking for the tunnel every
/// later accept joins. NetFusion Remote: A peer without the feature is
/// refused, the next accept tries again. Returns `true` when the listener
/// should stop.
async fn establish_tunnel(
    tunnel: &Tunnel,
    id: &str,
    password: &str,
    ui_receiver: &mut mpsc::UnboundedReceiver<Data>,
    interface: &impl Interface,
    forward: TcpStream,
    addr: std::net::SocketAddr,
    key: &str,
    token: &str,
    is_rdp: bool,
    remote_host: &str,
    remote_port: i32,
) -> bool {
    let mut forward = Framed::new(forward, BytesCodec::new());
    let mut close_port_forward = false;
    match connect_and_login_mux(id, password, ui_receiver, interface.clone(), &mut forward, key, token, is_rdp, &mut close_port_forward, remote_host, remote_port).await {
        Ok(Some(outcome)) => {
            let handle = tunnel.set_muxed(outcome.stream, outcome.kcp, interface.clone());
            if !outcome.local_eof {
                let (socket, prebuf) = take_socket(forward, outcome.prebuf);
                if let Err(e) = handle.open(remote_host, remote_port, socket, prebuf) {
                    log::debug!("cannot open channel for {:?}: {}", addr, e);
                }
            }
        }
        _ if close_port_forward => {
            tunnel.set_failed();
            return true;
        }
        Err(err) => {
            tunnel.set_failed();
            interface.on_establish_connection_error(err.to_string());
        }
        _ => tunnel.set_failed(),
    }
    false
}

/// Connects and logs in for the tunnel: the pre-read stops at one window
/// rather than growing without bound, and a local EOF does not end the
/// login, since the tunnel may still be wanted.
async fn connect_and_login_mux(
    id: &str,
    password: &str,
    ui_receiver: &mut mpsc::UnboundedReceiver<Data>,
    interface: impl Interface,
    forward: &mut Framed<TcpStream, BytesCodec>,
    key: &str,
    token: &str,
    is_rdp: bool,
    close_port_forward: &mut bool,
    remote_host: &str,
    remote_port: i32,
) -> ResultType<Option<LoginOutcome>> {
    let conn_type = if is_rdp {
        ConnType::RDP
    } else {
        ConnType::PORT_FORWARD
    };
    let ((stream, direct, pk, kcp, _stream_type), (feedback, rendezvous_server)) =
        Client::start(id, key, token, conn_type, interface.clone()).await?;
    let trust = crate::trusted_devices::client::Session::new(
        &interface.get_lch().read().unwrap(), stream.is_secured(), pk.as_deref())?;
    interface.update_direct(Some(direct));
    // Die Weiterleitung bleibt offen, der nächste Zugriff versucht es neu.
    if refuse_unencrypted(&interface, stream.is_secured()) {
        return Ok(None);
    }
    let _keep_it = hc_connection(feedback, rendezvous_server, token).await;
    login_mux(stream, kcp, trust, password, ui_receiver, interface, forward, close_port_forward, remote_host, remote_port).await
}

async fn login_mux(
    mut stream: Stream,
    kcp: Option<crate::kcp_stream::KcpStream>,
    mut trust: crate::trusted_devices::client::Session,
    password: &str,
    ui_receiver: &mut mpsc::UnboundedReceiver<Data>,
    interface: impl Interface,
    forward: &mut Framed<TcpStream, BytesCodec>,
    close_port_forward: &mut bool,
    remote_host: &str,
    remote_port: i32,
) -> ResultType<Option<LoginOutcome>> {
    let mut buffer = Vec::new();
    let mut local_eof = false;
    let mut received = false;
    let mut challenge = None;
    let mut pending_login = None;

    loop {
        tokio::select! {
            res = timeout(READ_TIMEOUT, stream.next()) => match res {
                Err(_) => {
                    bail!("Timeout");
                }
                Ok(Some(Ok(bytes))) => {
                    if !received {
                        received = true;
                        interface.update_received(true);
                    }
                    let msg_in = Message::parse_from_bytes(&bytes)?;
                    match msg_in.union {
                        Some(message::Union::Hash(hash)) => {
                            challenge = Some(hash.clone());
                            if !hash_arrived(&interface, password, hash, pending_login.take(), remote_host, remote_port, true, &mut trust, &mut stream).await {
                                return Ok(None);
                            }
                        }
                        Some(message::Union::LoginResponse(lr)) => match trust.respond(lr, &interface).await.union {
                            Some(login_response::Union::Error(err)) => {
                                if !interface.handle_login_error(&err) {
                                    return Ok(None);
                                }
                            }
                            Some(login_response::Union::PeerInfo(pi)) => {
                                if !peer_supports_mux(&pi) {
                                    interface.on_error("nf_port_forward_update_tip");
                                    return Ok(None);
                                }
                                interface.handle_peer_info(pi);
                                break;
                            }
                            _ => {}
                        }
                        Some(message::Union::TestDelay(t)) => {
                            interface.handle_test_delay(t, &mut stream).await;
                        }
                        _ => {}
                    }
                }
                Ok(Some(Err(err))) => {
                    bail!("Connection closed: {}", err);
                }
                _ => {
                    bail!("Reset by the peer");
                }
            },
            d = ui_receiver.recv() => {
                match d {
                    Some(Data::Login(login)) => match &challenge {
                        Some(hash) => login_from_ui(&interface, hash, login, remote_host, remote_port, true, &mut trust, &mut stream).await,
                        None => pending_login = Some(login),
                    },
                    // The Close is the listener's, which never sees it once the login has
                    // taken it: end the login and have the listener stop.
                    Some(Data::Close) => {
                        *close_port_forward = true;
                        return Ok(None);
                    }
                    Some(Data::Message(msg)) => {
                        let msg = trust.outgoing(msg);
                        allow_err!(stream.send(&msg).await);
                    }
                    _ => {}
                }
            },
            // Stop pulling once the pre-read buffer is a window deep; the
            // rest waits in the kernel until the channel opens. A local EOF
            // no longer aborts the login: the tunnel may still be wanted.
            res = forward.next(), if !local_eof && buffer.len() < CHANNEL_WINDOW as usize => {
                if let Some(Ok(bytes)) = res {
                    buffer.extend(bytes);
                } else {
                    local_eof = true;
                }
            },
        }
    }
    Ok(Some(LoginOutcome {
        stream,
        kcp,
        prebuf: buffer,
        local_eof,
    }))
}

struct LoginOutcome {
    stream: Stream,
    // Drives a KCP stream's UDP I/O; dropping it kills the stream.
    kcp: Option<crate::kcp_stream::KcpStream>,
    prebuf: Vec<u8>,
    local_eof: bool,
}

fn peer_supports_mux(pi: &PeerInfo) -> bool {
    pi.features.as_ref().map(|f| f.port_forward_mux).unwrap_or(false)
}

/// `into_inner()` would drop bytes the codec pulled but never yielded.
fn take_socket(forward: Framed<TcpStream, BytesCodec>, mut prebuf: Vec<u8>) -> (TcpStream, Vec<u8>) {
    let parts = forward.into_parts();
    prebuf.extend_from_slice(&parts.read_buf);
    (parts.io, prebuf)
}

/// The port-forward window's last step, called right before its io_loop
/// returns (`ui_session_interface.rs`).
///
/// Why wait 100ms: that io_loop runs on a current_thread runtime that is
/// dropped the moment it returns, and every task still on it (the mappings,
/// their tunnels) is dropped with it, never polled again. A KCP tunnel tells
/// its peer it is closing from its own task,
/// `port_forward_mux::send_kcp_close_reason`: a send bounded by 30ms, then a
/// 30ms flush, because KCP only queues the message and its FIN dies with the
/// KCP handle. Without this wait that never runs, and the peer holds the
/// connection until its own timeout. 100ms is those 60ms plus room for the
/// listeners to act on the Close; it is a bound, not a measurement, and
/// missing it is no worse than not waiting. Which mappings ran over KCP is
/// not known there, so every port-forward window waits; waiting on the tasks
/// themselves instead would mean keeping all their handles.
pub async fn wait_for_tunnel_close_reasons() {
    tokio::time::sleep(std::time::Duration::from_millis(100)).await;
}

#[cfg(test)]
mod login_tests {
    use super::*;
    use async_trait::async_trait;
    use hbb_common::{
        tcp::FramedStream,
        tokio::time::{sleep, Duration},
    };
    use sha2::{Digest, Sha256};

    /// A window's interface over its shared handler. `handle_hash` can pause
    /// before building the login, where the real one looks passwords up.
    #[derive(Clone)]
    struct Ui {
        lc: Arc<RwLock<LoginConfigHandler>>,
        pause: Duration,
        shown: Arc<RwLock<Vec<[String; 3]>>>,
        id: String,
    }

    #[async_trait]
    impl Interface for Ui {
        fn send(&self, _data: Data) {}
        fn msgbox(&self, msgtype: &str, title: &str, text: &str, _link: &str) {
            let shown = [msgtype, title, text].map(str::to_owned);
            self.shown.write().unwrap().push(shown);
        }
        fn handle_login_error(&self, _err: &str) -> bool {
            false
        }
        fn handle_peer_info(&self, _pi: PeerInfo) {}
        fn set_multiple_windows_session(&self, _sessions: Vec<WindowsSession>) {}
        async fn handle_hash(&self, pass: &str, hash: Hash, trust: &mut crate::trusted_devices::client::Session, peer: &mut Stream) -> bool {
            sleep(self.pause).await;
            crate::client::handle_hash(self.lc.clone(), pass, hash, self, trust, peer).await
        }
        async fn handle_login_from_ui(
            &self,
            os_username: String,
            os_password: String,
            password: String,
            remember: bool,
            trust: &mut crate::trusted_devices::client::Session,
            peer: &mut Stream,
        ) {
            crate::client::handle_login_from_ui(
                self.lc.clone(),
                os_username,
                os_password,
                password,
                remember,
                trust,
                peer,
            )
            .await.unwrap();
        }
        async fn handle_test_delay(&self, _t: TestDelay, _peer: &mut Stream) {}
        fn get_id(&self) -> String {
            self.id.clone()
        }
        fn get_lch(&self) -> Arc<RwLock<LoginConfigHandler>> {
            self.lc.clone()
        }
    }

    fn window() -> Ui {
        let mut lc = LoginConfigHandler::default();
        lc.conn_type = ConnType::PORT_FORWARD;
        Ui {
            lc: Arc::new(RwLock::new(lc)),
            pause: Duration::ZERO,
            shown: Default::default(),
            id: String::new(),
        }
    }

    /// (our end, the peer's end) of one connection.
    async fn loopback() -> (Stream, Stream) {
        let l = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = l.local_addr().unwrap();
        let client = tokio::net::TcpStream::connect(addr).await.unwrap();
        let (server, _) = l.accept().await.unwrap();
        (
            Stream::Tcp(FramedStream::from(client, addr)),
            Stream::Tcp(FramedStream::from(server, addr)),
        )
    }

    async fn login_at(peer: &mut Stream) -> LoginRequest {
        let bytes = peer.next().await.unwrap().unwrap();
        Message::parse_from_bytes(&bytes)
            .unwrap()
            .login_request()
            .clone()
    }

    fn target(lr: &LoginRequest) -> (String, i32) {
        (lr.port_forward().host.clone(), lr.port_forward().port)
    }

    fn hash(challenge: &str) -> Hash {
        Hash {
            salt: "salt".to_owned(),
            challenge: challenge.to_owned(),
            ..Default::default()
        }
    }

    /// What the peer expects for password `pw` under `hash(challenge)`.
    fn digest(challenge: &str) -> Vec<u8> {
        let mut h = Sha256::new();
        h.update("pw");
        h.update("salt");
        let salted = h.finalize();
        let mut h2 = Sha256::new();
        h2.update(&salted[..]);
        h2.update(challenge);
        h2.finalize()[..].to_vec()
    }

    // NetFusion Remote: Ohne ausgehandelten Schlüssel gibt es eine Meldung und keine Nachfrage. Sie
    // löst kein automatisches Wiederverbinden aus.
    #[test]
    fn ohne_schluessel_nur_eine_meldung() {
        let mut ui = window();
        assert!(!refuse_unencrypted(&ui, true));
        assert!(ui.shown.read().unwrap().is_empty());
        for (id, tip) in [
            ("123456789", "nf_key_renewal_tip"),
            ("192.0.2.1", "nf_direct_access_tip"),
        ] {
            ui.id = id.to_owned();
            assert!(refuse_unencrypted(&ui, false), "{id}");
            let shown = std::mem::take(&mut *ui.shown.write().unwrap());
            assert_eq!(shown, [["error", "Error", tip].map(str::to_owned)]);
            let [msgtype, title, text] = &shown[0];
            assert!(!check_if_retry(msgtype, title, text, true));
            for lang in ["de", "en"] {
                assert_ne!(crate::lang::translate_locale(tip.to_owned(), lang), tip);
            }
        }
    }

    // NetFusion Remote: Die Portweiterleitung meldet sich ohne ausgehandelten Schlüssel nicht an.
    // listen lehnt Adressen vorher ab, hier geht es um die Prüfung danach.
    #[tokio::test]
    async fn portweiterleitung_nur_mit_ausgehandeltem_schluessel() {
        let mut ui = window();
        let device = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let id = device.local_addr().unwrap().to_string();
        ui.id = id.clone();
        let (mut forward, _app) = local_forward().await;
        let (_sender, mut receiver) = mpsc::unbounded_channel::<Data>();
        let mut close = false;
        let login = connect_and_login_mux(
            &id, "pw", &mut receiver, ui.clone(), &mut forward, "", "", false, &mut close, "a", 1,
        );
        let refused = timeout(3000, login).await;
        assert!(matches!(refused, Ok(Ok(None))));
        assert!(!close, "der nächste Zugriff versucht es neu");
        assert_eq!(ui.shown.read().unwrap().len(), 1);
    }

    /// Der angenommene lokale Zugriff und das Programm dahinter
    async fn local_forward() -> (Framed<TcpStream, BytesCodec>, TcpStream) {
        let local = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let app = TcpStream::connect(local.local_addr().unwrap()).await.unwrap();
        let (accepted, _) = local.accept().await.unwrap();
        (Framed::new(accepted, BytesCodec::new()), app)
    }

    fn free_port() -> u16 {
        let l = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
        l.local_addr().unwrap().port()
    }

    /// Der Handler, wie ihn Fenster, Link und Kommandozeile für diese Eingabe anlegen
    fn opened_with(input: &str) -> Ui {
        let mut ui = window();
        let id = input.to_owned();
        let kind = ConnType::PORT_FORWARD;
        ui.lc.write().unwrap().initialize(id, kind, None, false, None, None, None, "");
        ui.id = ui.lc.read().unwrap().get_id().to_owned();
        ui
    }

    // NetFusion Remote: Verbunden wird nur mit der Nummer des Geräts und über den eigenen Server.
    #[test]
    fn nur_die_nummer_wird_angenommen() {
        for (input, tip) in [
            ("123456789@192.0.2.1", "nf_other_server_tip"),
            ("123456789@example.org?key=abc", "nf_other_server_tip"),
            ("123456789/r@example.org", "nf_other_server_tip"),
            ("123456789@public", "nf_other_server_tip"),
            ("123456789@", "nf_other_server_tip"),
            ("192.0.2.1", "nf_direct_access_tip"),
            ("192.0.2.1/r", "nf_direct_access_tip"),
            ("example.org:21118", "nf_direct_access_tip"),
        ] {
            let ui = opened_with(input);
            assert!(refuse_foreign_address(&ui), "{input}");
            let shown = ui.shown.read().unwrap().clone();
            assert_eq!(shown, [["error", "Error", tip].map(str::to_owned)], "{input}");
            assert!(!check_if_retry("error", "Error", tip, true));
            for lang in ["de", "en"] {
                assert_ne!(crate::lang::translate_locale(tip.to_owned(), lang), tip);
            }
        }
        for (input, relay) in [("123456789", false), ("123456789/r", true)] {
            let ui = opened_with(input);
            assert!(!refuse_foreign_address(&ui), "{input}");
            assert!(ui.shown.read().unwrap().is_empty());
            let lc = ui.lc.read().unwrap();
            assert_eq!(lc.get_id(), "123456789");
            assert!(lc.force_relay || !relay);
        }
    }

    // NetFusion Remote: Bei einer fremden Adresse endet die Weiterleitung sofort mit der passenden
    // Meldung, noch bevor ein lokaler Port offen ist. Port 0 steht für RDP.
    #[tokio::test]
    async fn portweiterleitung_verbindet_sich_nicht_mit_fremder_adresse() {
        let device = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let open = device.local_addr().unwrap();
        let start = |ui: &Ui, port: i32, receiver| {
            listen(
                ui.id.clone(), "pw".to_owned(), port, ui.clone(), receiver, "", "",
                ui.lc.clone(), "a".to_owned(), 1,
            )
        };
        for (input, tip) in [
            (format!("127.0.0.1:{}", free_port()), "nf_direct_access_tip"),
            (open.to_string(), "nf_direct_access_tip"),
            (format!("123456789@{open}"), "nf_other_server_tip"),
        ] {
            for port in [free_port(), 0] {
                let ui = opened_with(&input);
                let (_sender, receiver) = mpsc::unbounded_channel::<Data>();
                let ended = timeout(3000, start(&ui, port.into(), receiver)).await;
                assert!(matches!(ended, Ok(Ok(()))), "{input}");
                let shown = ui.shown.read().unwrap().clone();
                assert_eq!(shown, [["error", "Error", tip].map(str::to_owned)]);
            }
        }
        assert!(timeout(500, device.accept()).await.is_err(), "es gab einen Verbindungsversuch");
        // Mit der Nummer wartet die Weiterleitung wie gewohnt auf Zugriffe
        let ui = opened_with("123456789");
        let (_sender, receiver) = mpsc::unbounded_channel::<Data>();
        let running = timeout(500, start(&ui, free_port().into(), receiver)).await;
        assert!(running.is_err());
        assert!(ui.shown.read().unwrap().is_empty());
    }

    // NetFusion Remote: Kann das Gerät kein Mux, endet die Weiterleitung nach der Anmeldung mit einer
    // Meldung. Vom lokalen Programm geht nichts zum Gerät.
    #[tokio::test]
    async fn techniker_leitet_nur_mit_mux_weiter() {
        for mux in [false, true] {
            let ui = window();
            let (stream, mut device) = loopback().await;
            let (mut forward, mut app) = local_forward().await;
            tokio::io::AsyncWriteExt::write_all(&mut app, b"nutzdaten").await.unwrap();
            let mut pi = PeerInfo::new();
            pi.features = Some(Features {
                port_forward_mux: mux,
                ..Default::default()
            })
            .into();
            let mut lr = LoginResponse::new();
            lr.set_peer_info(pi);
            let mut answer = Message::new();
            answer.set_login_response(lr);
            device.send(&answer).await.unwrap();
            let (_sender, mut receiver) = mpsc::unbounded_channel::<Data>();
            let mut close = false;
            let login = login_mux(
                stream, None, Default::default(), "pw", &mut receiver, ui.clone(), &mut forward,
                &mut close, "a", 1,
            );
            let outcome = timeout(3000, login).await.unwrap().unwrap();
            assert_eq!(outcome.is_some(), mux);
            let shown = ui.shown.read().unwrap().clone();
            if mux {
                assert!(shown.is_empty());
                continue;
            }
            let tip = "nf_port_forward_update_tip";
            assert_eq!(shown, [["error", "Error", tip].map(str::to_owned)]);
            assert!(!check_if_retry("error", "Error", tip, true));
            for lang in ["de", "en"] {
                assert_ne!(crate::lang::translate_locale(tip.to_owned(), lang), tip);
            }
            // Die Verbindung ist zu, ohne dass Nutzdaten kamen
            assert!(!matches!(timeout(1000, device.next()).await, Ok(Some(Ok(_)))));
        }
    }

    #[test]
    fn mappings_logging_in_at_once_each_carry_their_own_target() {
        let rt = tokio::runtime::Builder::new_current_thread()
            .enable_all()
            .build()
            .unwrap();
        rt.block_on(async {
            let mut ui = window();
            ui.pause = Duration::from_millis(50);
            let (mut a, mut a_peer) = loopback().await;
            let (mut b, mut b_peer) = loopback().await;
            let (mut a_trust, mut b_trust) = Default::default();
            tokio::join!(
                login_with_hash(&ui, "pw", hash("a"), "a", 1, false, &mut a_trust, &mut a),
                login_with_hash(&ui, "pw", hash("b"), "b", 2, false, &mut b_trust, &mut b),
            );
            assert_eq!(target(&login_at(&mut a_peer).await), ("a".to_owned(), 1));
            assert_eq!(target(&login_at(&mut b_peer).await), ("b".to_owned(), 2));
        });
    }

    #[test]
    fn a_mapping_answers_the_prompt_with_its_own_challenge() {
        let rt = tokio::runtime::Builder::new_current_thread()
            .enable_all()
            .build()
            .unwrap();
        rt.block_on(async {
            let ui = window();
            let (mut a, mut a_peer) = loopback().await;
            let (mut b, mut b_peer) = loopback().await;
            // A's hash arrived last, so it is the one the handler holds.
            assert!(login_with_hash(&ui, "pw", hash("a"), "a", 1, false, &mut Default::default(), &mut a).await);
            login_at(&mut a_peer).await;
            let typed = (String::new(), String::new(), "pw".to_owned(), false);
            login_from_ui(&ui, &hash("b"), typed, "b", 2, false, &mut Default::default(), &mut b).await;
            let lr = login_at(&mut b_peer).await;
            assert_eq!(lr.password, digest("b"));
            assert_eq!(target(&lr), ("b".to_owned(), 2));
        });
    }

    #[test]
    fn a_probing_login_asks_for_the_tunnel() {
        let rt = tokio::runtime::Builder::new_current_thread()
            .enable_all()
            .build()
            .unwrap();
        rt.block_on(async {
            let ui = window();
            let (mut a, mut a_peer) = loopback().await;
            assert!(login_with_hash(&ui, "pw", hash("a"), "a", 1, true, &mut Default::default(), &mut a).await);
            assert!(login_at(&mut a_peer).await.port_forward().multiplex);
        });
    }
}
