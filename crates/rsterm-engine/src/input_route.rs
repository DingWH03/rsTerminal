//! Lock-light terminal input routing, independent from Engine state locks.

use std::sync::mpsc;

use rsterm_connection::ConnOut;

/// A prepared connection sender for terminal bytes/text input.
#[derive(Clone)]
pub struct InputRoute {
    sender: mpsc::Sender<ConnOut>,
    active_port: u8,
}

impl InputRoute {
    pub fn new(sender: mpsc::Sender<ConnOut>, active_port: u8) -> Self {
        Self {
            sender,
            active_port,
        }
    }

    pub fn send(&self, data: Vec<u8>) {
        if self.active_port == 0 {
            let _ = self.sender.send(ConnOut::Data(data));
        } else {
            let _ = self.sender.send(ConnOut::PortData {
                port: self.active_port,
                data,
            });
        }
    }
}
