//! Local (`-L`) and dynamic SOCKS5 (`-D`) port forwarding helpers.

use std::sync::Arc;
use std::time::Duration;

use russh::client::{Handle, Handler};
use tokio::io::{AsyncReadExt, AsyncWriteExt};
use tokio::net::{TcpListener, TcpStream};

use crate::params::PortForwardSpec;

pub fn bind_host_or_default(host: &str) -> &str {
    let trimmed = host.trim();
    if trimmed.is_empty() {
        "127.0.0.1"
    } else {
        trimmed
    }
}

pub async fn start_local_forward<H>(
    handle: Arc<Handle<H>>,
    spec: &PortForwardSpec,
) -> Result<tokio::task::JoinHandle<()>, String>
where
    H: Handler + Send + Sync + 'static,
{
    let addr = format!(
        "{}:{}",
        bind_host_or_default(&spec.bind_host),
        spec.bind_port
    );
    let listener = TcpListener::bind(&addr)
        .await
        .map_err(|e| format!("local forward bind {addr} failed: {e}"))?;
    let target_host = spec.target_host.clone();
    let target_port = spec.target_port;
    Ok(tokio::spawn(async move {
        loop {
            match listener.accept().await {
                Ok((mut local, _)) => {
                    let handle = Arc::clone(&handle);
                    let host = target_host.clone();
                    tokio::spawn(async move {
                        match handle
                            .channel_open_direct_tcpip(
                                host.as_str(),
                                target_port as u32,
                                "127.0.0.1",
                                0,
                            )
                            .await
                        {
                            Ok(channel) => {
                                let mut remote = channel.into_stream();
                                let _ =
                                    tokio::io::copy_bidirectional(&mut local, &mut remote).await;
                            }
                            Err(e) => {
                                log::warn!("local forward to {host}:{target_port} failed: {e}");
                            }
                        }
                    });
                }
                Err(e) => {
                    log::warn!("local forward accept on {addr} failed: {e}");
                    break;
                }
            }
        }
    }))
}

pub async fn start_dynamic_forward<H>(
    handle: Arc<Handle<H>>,
    spec: &PortForwardSpec,
) -> Result<tokio::task::JoinHandle<()>, String>
where
    H: Handler + Send + Sync + 'static,
{
    let addr = format!(
        "{}:{}",
        bind_host_or_default(&spec.bind_host),
        spec.bind_port
    );
    let listener = TcpListener::bind(&addr)
        .await
        .map_err(|e| format!("dynamic forward bind {addr} failed: {e}"))?;
    let bind_host = bind_host_or_default(&spec.bind_host);
    if !matches!(bind_host, "127.0.0.1" | "::1" | "localhost") {
        log::warn!(
            "SOCKS5 dynamic forward is listening on non-loopback address {addr} without authentication"
        );
    }
    Ok(tokio::spawn(async move {
        loop {
            match listener.accept().await {
                Ok((client, _)) => {
                    let handle = Arc::clone(&handle);
                    let log_addr = addr.clone();
                    tokio::spawn(async move {
                        if let Err(e) = serve_socks5(client, handle).await {
                            log::debug!("SOCKS5 connection on {log_addr} ended: {e}");
                        }
                    });
                }
                Err(e) => {
                    log::warn!("dynamic forward accept on {addr} failed: {e}");
                    break;
                }
            }
        }
    }))
}

async fn read_exact_timeout(stream: &mut TcpStream, buf: &mut [u8]) -> Result<(), String> {
    tokio::time::timeout(Duration::from_secs(10), stream.read_exact(buf))
        .await
        .map_err(|_| "SOCKS5 handshake timed out".to_string())?
        .map_err(|e| e.to_string())?;
    Ok(())
}

fn supports_no_auth(methods: &[u8]) -> bool {
    methods.contains(&0)
}

async fn serve_socks5<H>(mut client: TcpStream, handle: Arc<Handle<H>>) -> Result<(), String>
where
    H: Handler + Send + Sync + 'static,
{
    let mut header = [0u8; 2];
    read_exact_timeout(&mut client, &mut header).await?;
    if header[0] != 5 {
        return Err(format!("unsupported SOCKS version {}", header[0]));
    }
    let mut methods = vec![0u8; header[1] as usize];
    if !methods.is_empty() {
        read_exact_timeout(&mut client, &mut methods).await?;
    }
    if !supports_no_auth(&methods) {
        let _ = client.write_all(&[5, 0xff]).await;
        return Err("SOCKS5 client did not offer no-authentication method".into());
    }
    // No authentication required; select username/password-free mode.
    client.write_all(&[5, 0]).await.map_err(|e| e.to_string())?;

    let mut request = [0u8; 4];
    read_exact_timeout(&mut client, &mut request).await?;
    if request[0] != 5 {
        return Err("bad SOCKS5 request version".into());
    }
    if request[1] != 1 {
        let _ = client.write_all(&[5, 7, 0, 1, 0, 0, 0, 0, 0, 0]).await;
        return Err("only SOCKS5 CONNECT is supported".into());
    }
    let host = match request[3] {
        1 => {
            let mut octets = [0u8; 4];
            read_exact_timeout(&mut client, &mut octets).await?;
            std::net::Ipv4Addr::from(octets).to_string()
        }
        3 => {
            let mut len = [0u8; 1];
            read_exact_timeout(&mut client, &mut len).await?;
            let mut name = vec![0u8; len[0] as usize];
            if !name.is_empty() {
                read_exact_timeout(&mut client, &mut name).await?;
            }
            String::from_utf8(name).map_err(|_| "invalid SOCKS5 domain name".to_string())?
        }
        4 => {
            let mut octets = [0u8; 16];
            read_exact_timeout(&mut client, &mut octets).await?;
            std::net::Ipv6Addr::from(octets).to_string()
        }
        other => {
            let _ = client.write_all(&[5, 8, 0, 1, 0, 0, 0, 0, 0, 0]).await;
            return Err(format!("unsupported SOCKS5 address type {other}"));
        }
    };
    let mut port_bytes = [0u8; 2];
    read_exact_timeout(&mut client, &mut port_bytes).await?;
    let port = u16::from_be_bytes(port_bytes);
    if port == 0 {
        let _ = client.write_all(&[5, 1, 0, 1, 0, 0, 0, 0, 0, 0]).await;
        return Err("SOCKS5 target port is zero".into());
    }
    match handle
        .channel_open_direct_tcpip(host.as_str(), port as u32, "127.0.0.1", 0)
        .await
    {
        Ok(channel) => {
            client
                .write_all(&[5, 0, 0, 1, 0, 0, 0, 0, 0, 0])
                .await
                .map_err(|e| e.to_string())?;
            let mut remote = channel.into_stream();
            tokio::io::copy_bidirectional(&mut client, &mut remote)
                .await
                .map_err(|e| e.to_string())?;
            Ok(())
        }
        Err(e) => {
            let _ = client.write_all(&[5, 5, 0, 1, 0, 0, 0, 0, 0, 0]).await;
            Err(format!("SOCKS5 connect to {host}:{port} failed: {e}"))
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn defaults_empty_bind_host_to_loopback() {
        assert_eq!(bind_host_or_default(""), "127.0.0.1");
        assert_eq!(bind_host_or_default("  "), "127.0.0.1");
        assert_eq!(bind_host_or_default("0.0.0.0"), "0.0.0.0");
    }

    #[test]
    fn socks5_requires_client_to_offer_no_auth() {
        assert!(supports_no_auth(&[0]));
        assert!(supports_no_auth(&[2, 0]));
        assert!(!supports_no_auth(&[2]));
        assert!(!supports_no_auth(&[]));
    }
}
