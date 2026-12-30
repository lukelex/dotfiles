//! Release the reader before acknowledging logind's delay inhibitor.
use dbus::{
  arg::OwnedFd,
  blocking::{stdintf::org_freedesktop_dbus::Properties, Connection},
  channel::{BusType, Channel},
  message::MatchRule,
};
use std::time::Duration;

const LOGIN: &str = "org.freedesktop.login1";
const PATH: &str = "/org/freedesktop/login1";
const MANAGER: &str = "org.freedesktop.login1.Manager";
const TIMEOUT: Duration = Duration::from_millis(350);

pub(super) struct Sleep {
  bus: Connection,
  delay: Option<OwnedFd>,
  pending: Option<bool>,
}

fn rule() -> MatchRule<'static> {
  MatchRule::new_signal(MANAGER, "PrepareForSleep")
    .with_sender(LOGIN)
    .with_path(PATH)
}

impl Sleep {
  pub fn subscribe() -> Result<Self, dbus::Error> {
    let mut channel = Channel::get_private(BusType::System)?;
    channel.set_watch_enabled(true);
    let bus = Connection::from(channel);
    bus.add_match_no_cb(&rule().match_str())?;
    let mut sleep = Self {
      bus,
      delay: None,
      pending: None,
    };
    sleep.resume();
    // The locker can start during an existing sleep transaction.
    if sleep
      .bus
      .with_proxy(LOGIN, PATH, TIMEOUT)
      .get::<bool>(MANAGER, "PreparingForSleep")?
    {
      sleep.pending = Some(true);
    }
    Ok(sleep)
  }

  pub fn fd(&self) -> i32 {
    self.bus.channel().watch().fd
  }

  pub fn next(&mut self) -> Result<Option<bool>, ()> {
    if self.pending.is_some() {
      return Ok(self.pending.take());
    }
    let channel = self.bus.channel();
    channel.read_write(Some(Duration::ZERO))?;
    while let Some(message) = channel.pop_message() {
      if rule().matches(&message) {
        return message.read1().map(Some).map_err(|_| ());
      }
    }
    Ok(None)
  }

  pub fn released(&mut self) {
    self.delay = None;
  }

  pub fn resume(&mut self) {
    self.delay = self
      .bus
      .with_proxy(LOGIN, PATH, TIMEOUT)
      .method_call::<(OwnedFd,), _, _, _>(
        MANAGER,
        "Inhibit",
        ("sleep", "auth_qs", "Release fingerprint reader", "delay"),
      )
      .ok()
      .map(|(fd,)| fd);
  }
}
