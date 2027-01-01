use std::io::{Read, Write};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, mpsc};
use std::time::Duration;

use crate::SerialConnectParams;
use crate::{
    ConnOut, ConnectionHandle, ConnectionState, RepaintNotifier, conn_event_channel,
    emit_conn_data, emit_conn_state,
};

pub fn connect_serial(params: &SerialConnectParams) -> Result<ConnectionHandle, String> {
    let port_name = params.port.clone();
    let baud = params.baud;

    let (to_conn_tx, to_conn_rx) = mpsc::channel::<ConnOut>();
    let (from_conn_tx, from_conn_rx) = conn_event_channel();

    let port = serialport::new(&port_name, baud)
        .timeout(Duration::from_millis(10))
        .open()
        .map_err(|e| format!("Cannot open serial port {port_name}: {e}"))?;

    let (mut reader, mut writer) = (
        port.try_clone().map_err(|e| e.to_string())?,
        port.try_clone().map_err(|e| e.to_string())?,
    );

    let repaint = RepaintNotifier::default();
    emit_conn_state(&from_conn_tx, &repaint, ConnectionState::Connected);

    let alive = Arc::new(AtomicBool::new(true));
    let reader_alive = alive.clone();
    let writer_alive = alive.clone();

    let reader_from_tx = from_conn_tx.clone();
    let reader_repaint = repaint.clone();
    let reader_thread = std::thread::spawn(move || {
        let mut buf = [0u8; 32 * 1024];
        while reader_alive.load(Ordering::Relaxed) {
            match reader.read(&mut buf) {
                Ok(0) => {
                    std::thread::sleep(Duration::from_millis(10));
                }
                Ok(n) => {
                    emit_conn_data(&reader_from_tx, &reader_repaint, buf[..n].to_vec());
                }
                Err(ref e) if e.kind() == std::io::ErrorKind::TimedOut => {
                    std::thread::sleep(Duration::from_millis(5));
                }
                Err(e) => {
                    reader_alive.store(false, Ordering::Relaxed);
                    emit_conn_state(
                        &reader_from_tx,
                        &reader_repaint,
                        ConnectionState::Error(e.to_string()),
                    );
                    return;
                }
            }
        }
    });

    let writer_repaint = repaint.clone();
    let writer_thread = std::thread::spawn(move || {
        let repaint = writer_repaint;
        loop {
            match to_conn_rx.recv() {
                Ok(ConnOut::Data(data)) | Ok(ConnOut::PortData { port: 0, data }) => {
                    let _ = writer.write_all(&data);
                    let _ = writer.flush();
                }
                Ok(ConnOut::PortData { .. }) => {}
                Ok(ConnOut::Resize(_, _)) | Ok(ConnOut::Winch) => {}
                Ok(ConnOut::Close) => {
                    writer_alive.store(false, Ordering::Relaxed);
                    emit_conn_state(&from_conn_tx, &repaint, ConnectionState::Closed);
                    return;
                }
                Err(_) => {
                    writer_alive.store(false, Ordering::Relaxed);
                    return;
                }
            }
        }
    });

    Ok(ConnectionHandle::new(
        to_conn_tx,
        from_conn_rx,
        reader_thread,
        writer_thread,
        repaint,
    ))
}
