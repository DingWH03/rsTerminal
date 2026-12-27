#![cfg(unix)]

use std::os::unix::fs::PermissionsExt;
use std::process::{Command, Stdio};
use std::sync::Arc;
use std::time::Duration;

use rsterm_connection::ssh_auth::{
    ResolvedSshAuth, SshAuthMethod, SshAuthState, authenticate_handle,
};
use rsterm_connection::ssh_keys;
use russh::keys::Algorithm;
use russh::server::{Auth, Handler, Msg, Server as _, Session};

struct Client;

impl russh::client::Handler for Client {
    type Error = russh::Error;

    async fn check_server_key(
        &mut self,
        _server_public_key: &russh::keys::PublicKeyOrCertificate,
    ) -> Result<bool, Self::Error> {
        Ok(true)
    }
}

struct Server;

impl russh::server::Server for Server {
    type Handler = HandlerImpl;

    fn new_client(&mut self, _: Option<std::net::SocketAddr>) -> Self::Handler {
        HandlerImpl
    }
}

struct HandlerImpl;

impl Handler for HandlerImpl {
    type Error = russh::Error;

    async fn auth_publickey(
        &mut self,
        _user: &str,
        _key: russh::server::VerifiedPublicKey<'_>,
    ) -> Result<Auth, Self::Error> {
        Ok(Auth::Accept)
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

async fn spawn_server() -> (std::net::SocketAddr, tokio::task::JoinHandle<()>) {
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
    let task = tokio::spawn(async move {
        let _ = Server.run_on_socket(config, &listener).await;
    });
    (addr, task)
}

#[tokio::test]
async fn authenticates_with_keys_stored_in_ssh_agent() {
    if Command::new("ssh-agent")
        .arg("-V")
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .status()
        .is_err()
    {
        return;
    }
    let dir = std::env::temp_dir().join(format!(
        "rsterm-agent-test-{}-{}",
        std::process::id(),
        uuid::Uuid::new_v4().simple()
    ));
    std::fs::create_dir_all(&dir).unwrap();
    let socket = dir.join("agent.sock");
    let mut agent = Command::new("ssh-agent")
        .arg("-D")
        .arg("-a")
        .arg(&socket)
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .spawn()
        .unwrap();
    for _ in 0..100 {
        if socket.exists() {
            break;
        }
        tokio::time::sleep(Duration::from_millis(20)).await;
    }
    assert!(socket.exists(), "ssh-agent socket was not created");

    let key = ssh_keys::generate_key_pair("ed25519", "agent-test", None).unwrap();
    let key_path = dir.join("id_ed25519");
    std::fs::write(&key_path, &key.private_key).unwrap();
    std::fs::set_permissions(&key_path, std::fs::Permissions::from_mode(0o600)).unwrap();
    let added = Command::new("ssh-add")
        .arg(&key_path)
        .env("SSH_AUTH_SOCK", &socket)
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .status()
        .unwrap();
    assert!(added.success(), "ssh-add failed");
    // SAFETY: this test binary has one test and is isolated from other tests.
    unsafe {
        std::env::set_var("SSH_AUTH_SOCK", &socket);
    }

    let (addr, server) = spawn_server().await;
    let mut client_config = russh::client::Config::default();
    client_config.inactivity_timeout = Some(Duration::from_secs(5));
    let config = Arc::new(client_config);
    let mut handle = russh::client::connect(config, addr, Client).await.unwrap();
    let auth = ResolvedSshAuth {
        username: "test".into(),
        password: None,
        private_key_pem: None,
        key_passphrase: None,
        allow_default_keys: false,
        allow_env_passwords: false,
    };
    let state = SshAuthState::new(auth.has_private_key());
    let outcome = authenticate_handle(&mut handle, &auth).await.unwrap();
    assert_eq!(outcome.method, SshAuthMethod::Agent);
    assert!(outcome.key_attempted);
    assert!(outcome.key_accepted);
    state.complete_ok(outcome);
    assert!(!state.password_fallback());

    let _ = handle
        .disconnect(russh::Disconnect::ByApplication, "", "en")
        .await;
    server.abort();
    let _ = agent.kill();
    let _ = agent.wait();
    let _ = std::fs::remove_dir_all(dir);
}
