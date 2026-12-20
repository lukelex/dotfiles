use dbus::{
  blocking::Connection,
  channel::{BusType, Channel},
  MessageType,
};
use std::{
  io,
  os::fd::{AsFd, BorrowedFd},
  time::Duration,
};

pub struct Bus(pub Connection);

impl Bus {
  pub fn connect(kind: BusType, rules: &[&str]) -> io::Result<Self> {
    let mut channel = Channel::get_private(kind).map_err(io::Error::other)?;
    channel.set_watch_enabled(true);
    let connection = Connection::from(channel);
    for rule in rules {
      connection.add_match_no_cb(rule).map_err(io::Error::other)?;
    }
    Ok(Self(connection))
  }

  pub fn signals(&self) -> io::Result<bool> {
    self.signals_matching(|_| true)
  }

  pub fn signals_matching(&self, relevant: impl Fn(&dbus::Message) -> bool) -> io::Result<bool> {
    let channel = self.0.channel();
    channel
      .read_write(Some(Duration::ZERO))
      .map_err(|_| io::Error::other("D-Bus disconnected"))?;
    let mut dirty = false;
    while let Some(msg) = channel.pop_message() {
      dirty |= msg.msg_type() == MessageType::Signal
        && !matches!(msg.member().as_deref(), Some("NameAcquired" | "NameLost"))
        && relevant(&msg);
    }
    Ok(dirty)
  }
}

impl AsFd for Bus {
  fn as_fd(&self) -> BorrowedFd<'_> {
    // The private connection owns this socket for its lifetime.
    unsafe { BorrowedFd::borrow_raw(self.0.channel().watch().fd) }
  }
}
