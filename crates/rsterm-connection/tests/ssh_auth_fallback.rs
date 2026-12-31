use std::sync::Arc;
use std::sync::atomic::{AtomicUsize, Ordering};
use std::time::{Duration, Instant};

use rsterm_connection::ssh::connect_ssh_session;
use rsterm_connection::ssh_auth::{
    ResolvedSshAuth, SshAuthMethod, SshAuthState, authenticate_handle,
};
use rsterm_connection::ssh_keys;
use rsterm_connection::{ConnIn, ConnectionState, SshConnectParams};
use russh::keys::Algorithm;
use russh::server::{Auth, Handler, Msg, Server as _, Session};

struct TestClient;

impl russh::client::Handler for TestClient {
    type Error = russh::Error;

    async fn check_server_key(
        &mut self,
        _server_public_key: &russh::keys::PublicKeyOrCertificate,
    ) -> Result<bool, Self::Error> {
        Ok(true)
    }
}

#[derive(Clone, Copy)]
enum ServerMode {
    PasswordOnly,
    AnyPublicKey,
}

struct TestServer {
    mode: ServerMode,
}

impl russh::server::Server for TestServer {
    type Handler = TestHandler;

    fn new_client(&mut self, _: Option<std::net::SocketAddr>) -> Self::Handler {
        TestHandler { mode: self.mode }
    }
}

struct TestHandler {
    mode: ServerMode,
}

impl Handler for TestHandler {
    type Error = russh::Error;

    async fn auth_password(&mut self, user: &str, password: &str) -> Result<Auth, Self::Error> {
        if user == "test" && password == "secret" {
            Ok(Auth::Accept)
        } else {
            tokio::time::sleep(Duration::from_millis(50)).await;
            Ok(Auth::reject())
        }
    }

    async fn auth_publickey(
        &mut self,
        _user: &str,
        _key: russh::server::VerifiedPublicKey<'_>,
    ) -> Result<Auth, Self::Error> {
        match self.mode {
            ServerMode::PasswordOnly => Ok(Auth::reject()),
            ServerMode::AnyPublicKey => Ok(Auth::Accept),
        }
    }

    async fn channel_open_session(
        &mut self,
        _channel: russh::Channel<Msg>,
        _reply: russh::server::ChannelOpenHandle,
        _session: &mut Session,
    ) -> Result<(), Self::Error> {
        Ok(())
    }
}

async fn spawn_server(mode: ServerMode) -> (std::net::SocketAddr, tokio::task::JoinHandle<()>) {
    let mut server_config = russh::server::Config::default();
    server_config.auth_rejection_time = Duration::from_millis(1);
    server_config.auth_rejection_time_initial = Some(Duration::from_millis(0));
    server_config.keys =
        vec![russh::keys::PrivateKey::random(&mut rand::rng(), Algorithm::Ed25519).unwrap()];
    let config = Arc::new(server_config);
    let listener = tokio::net::TcpListener::bind(("127.0.0.1", 0))
        .await
        .unwrap();
    let addr = listener.local_addr().unwrap();
    let mut server = TestServer { mode };
    let task = tokio::spawn(async move {
        let _ = server.run_on_socket(config, &listener).await;
    });
    (addr, task)
}

async fn connect_client(addr: std::net::SocketAddr) -> russh::client::Handle<TestClient> {
    let mut client_config = russh::client::Config::default();
    client_config.inactivity_timeout = Some(Duration::from_secs(5));
    let config = Arc::new(client_config);
    russh::client::connect(config, addr, TestClient)
        .await
        .unwrap()
}

#[tokio::test]
async fn falls_back_to_password_when_configured_key_is_rejected() {
    let (addr, server) = spawn_server(ServerMode::PasswordOnly).await;
    let mut handle = connect_client(addr).await;
    let key = ssh_keys::generate_key_pair("ed25519", "fallback", None).unwrap();
    let auth = ResolvedSshAuth {
        username: "test".into(),
        password: Some("secret".into()),
        private_key_pem: Some(key.private_key),
        key_passphrase: None,
        allow_default_keys: false,
        allow_env_passwords: false,
    };
    let state = SshAuthState::new(auth.has_private_key());
    let outcome = authenticate_handle(&mut handle, &auth).await.unwrap();
    assert_eq!(outcome.method, SshAuthMethod::Password);
    assert!(outcome.key_attempted);
    assert!(!outcome.key_accepted);
    state.complete_ok(outcome);
    assert!(state.password_fallback());
    let _ = handle
        .disconnect(russh::Disconnect::ByApplication, "", "en")
        .await;
    server.abort();
}

#[tokio::test]
async fn prefers_key_when_configuration_has_key_and_password() {
    let (addr, server) = spawn_server(ServerMode::AnyPublicKey).await;
    let mut handle = connect_client(addr).await;
    let key = ssh_keys::generate_key_pair("ed25519", "preferred", None).unwrap();
    let auth = ResolvedSshAuth {
        username: "test".into(),
        password: Some("secret".into()),
        private_key_pem: Some(key.private_key),
        key_passphrase: None,
        allow_default_keys: false,
        allow_env_passwords: false,
    };
    let state = SshAuthState::new(auth.has_private_key());
    let outcome = authenticate_handle(&mut handle, &auth).await.unwrap();
    assert_eq!(outcome.method, SshAuthMethod::PublicKey);
    assert!(outcome.key_attempted);
    assert!(outcome.key_accepted);
    state.complete_ok(outcome);
    assert!(!state.password_fallback());
    let _ = handle
        .disconnect(russh::Disconnect::ByApplication, "", "en")
        .await;
    server.abort();
}

#[tokio::test]
async fn wrong_key_passphrase_still_falls_back_to_password() {
    let (addr, server) = spawn_server(ServerMode::PasswordOnly).await;
    let mut handle = connect_client(addr).await;
    let key = ssh_keys::generate_key_pair("ed25519", "encrypted", Some("right")).unwrap();
    let auth = ResolvedSshAuth {
        username: "test".into(),
        password: Some("secret".into()),
        private_key_pem: Some(key.private_key),
        key_passphrase: Some("wrong".into()),
        allow_default_keys: false,
        allow_env_passwords: false,
    };
    let state = SshAuthState::new(auth.has_private_key());
    let outcome = authenticate_handle(&mut handle, &auth).await.unwrap();
    assert_eq!(outcome.method, SshAuthMethod::Password);
    assert!(outcome.key_attempted);
    assert!(!outcome.key_accepted);
    state.complete_ok(outcome);
    assert!(state.password_fallback());
    let _ = handle
        .disconnect(russh::Disconnect::ByApplication, "", "en")
        .await;
    server.abort();
}

#[tokio::test]
async fn wrong_password_emits_error_state_and_wakes_runtime() {
    let (addr, server) = spawn_server(ServerMode::PasswordOnly).await;
    let params = SshConnectParams {
        session_tag: "wrong-password".into(),
        host: "127.0.0.1".into(),
        port: addr.port(),
        env_vars: Default::default(),
        jump_hosts: Vec::new(),
        forwards: Vec::new(),
    };
    let auth = ResolvedSshAuth {
        username: "test".into(),
        password: Some("wrong-secret".into()),
        private_key_pem: None,
        key_passphrase: None,
        allow_default_keys: false,
        allow_env_passwords: false,
    };
    let mut handle = connect_ssh_session(&params, auth, 24, 80)
        .expect("spawn SSH session")
        .handle;
    let wakes = Arc::new(AtomicUsize::new(0));
    let wakes_thread = Arc::clone(&wakes);
    handle.repaint.set_wake(move || {
        wakes_thread.fetch_add(1, Ordering::SeqCst);
    });

    let deadline = Instant::now() + Duration::from_secs(3);
    let mut error = None;
    while Instant::now() < deadline {
        for event in handle.drain() {
            if let ConnIn::StateChanged(ConnectionState::Error(message)) = event {
                error = Some(message);
            }
        }
        if error.is_some() {
            break;
        }
        tokio::time::sleep(Duration::from_millis(10)).await;
    }
    assert!(
        error.is_some(),
        "wrong password must report ConnectionState::Error"
    );
    assert!(
        matches!(handle.state, ConnectionState::Error(_)),
        "handle state should leave Connecting after failure"
    );
    assert!(
        wakes.load(Ordering::SeqCst) > 0,
        "connection failure must wake the runtime tick loop"
    );
    drop(handle);
    server.abort();
}
