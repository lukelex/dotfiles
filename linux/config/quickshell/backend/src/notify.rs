//! Freedesktop notifications. Each interactive request owns its signal queue.
use dbus::{
  arg::{PropMap, RefArg, Variant},
  blocking::Connection,
  Message, MessageType,
};
use std::{
  env, io,
  sync::mpsc,
  thread,
  time::{Duration, Instant},
};

const SERVICE: &str = "org.freedesktop.Notifications";
const PATH: &str = "/org/freedesktop/Notifications";

pub struct Notice<'a> {
  app: &'a str,
  summary: &'a str,
  pub body: &'a str,
  pub icon: String,
  pub expiry: i32,
  pub actions: &'a [&'a str],
  hints: PropMap,
}

impl<'a> Notice<'a> {
  pub fn new(app: &'a str, summary: &'a str) -> Self {
    let mut notice = Self {
      app,
      summary,
      body: "",
      icon: String::new(),
      expiry: -1,
      actions: &[],
      hints: PropMap::new(),
    };
    notice.hint("urgency", 1u8);
    notice
  }

  pub fn hint(&mut self, key: &str, value: impl RefArg + 'static) {
    self.hints.insert(key.into(), Variant(Box::new(value)));
  }

  pub fn tag(&mut self, tag: &str) {
    self.hint("wired-tag", tag.to_owned());
  }

  pub fn request(self, destination: &str) -> io::Result<Message> {
    let mut request =
      Message::new_method_call(destination, PATH, SERVICE, "Notify").map_err(io::Error::other)?;
    request.append_all((
      self.app,
      0u32,
      self.icon,
      self.summary,
      self.body,
      self.actions.to_vec(),
      self.hints,
      self.expiry,
    ));
    Ok(request)
  }

  /// Zero allows an indefinite action wait after a bounded delivery.
  pub fn send(self, seconds: u64) -> io::Result<Option<String>> {
    self.send_with_receipt(seconds, || Ok(()))
  }

  pub fn send_with_receipt(
    self,
    seconds: u64,
    delivered: impl FnOnce() -> io::Result<()>,
  ) -> io::Result<Option<String>> {
    let deadline = Instant::now() + Duration::from_secs(if seconds == 0 { 5 } else { seconds });
    let remaining = || {
      deadline
        .checked_duration_since(Instant::now())
        .ok_or(io::ErrorKind::TimedOut)
    };
    // Never autolaunch another session when called outside a desktop.
    let address = env::var("DBUS_SESSION_BUS_ADDRESS").map_err(io::Error::other)?;
    // libdbus has no timeout argument for authentication or Hello. Only
    // connect on the worker so a late handshake cannot send a stale notice.
    let (tx, rx) = mpsc::sync_channel(1);
    thread::Builder::new().spawn(move || {
      let _ = tx.send(Connection::new_address(&address));
    })?;
    let bus = rx
      .recv_timeout(remaining()?)
      .map_err(|_| io::ErrorKind::TimedOut)?
      .map_err(io::Error::other)?;
    if !self.actions.is_empty() {
      // Subscribe before Notify: a fast action can arrive alongside the reply.
      for rule in [
        format!("type='signal',sender='{SERVICE}',interface='{SERVICE}',path='{PATH}'"),
        format!(
          "type='signal',sender='org.freedesktop.DBus',member='NameOwnerChanged',arg0='{SERVICE}'"
        ),
      ] {
        let _: () = bus
          .with_proxy(
            "org.freedesktop.DBus",
            "/org/freedesktop/DBus",
            remaining()?,
          )
          .method_call("org.freedesktop.DBus", "AddMatch", (rule,))
          .map_err(io::Error::other)?;
      }
    }
    let actions = self.actions;
    let request = self.request(SERVICE)?;
    let channel = bus.channel();
    let reply = channel
      .send_with_reply_and_block(request, remaining()?)
      .map_err(io::Error::other)?;
    let id = reply.read1::<u32>().map_err(io::Error::other)?;
    if id == 0 {
      return Err(io::Error::other("Invalid notification ID"));
    }
    delivered()?;
    if actions.is_empty() {
      return Ok(None);
    }
    let owner = reply
      .sender()
      .ok_or_else(|| io::Error::other("Missing notification sender"))?;
    loop {
      let left = if seconds == 0 {
        None
      } else {
        Some(remaining()?)
      };
      let Some(msg) = channel.pop_message() else {
        channel
          .read_write(left)
          .map_err(|_| io::Error::other("Notification bus disconnected"))?;
        continue;
      };
      if msg.msg_type() != MessageType::Signal {
        continue;
      }
      if msg.sender().as_deref() == Some("org.freedesktop.DBus")
        && msg.member().as_deref() == Some("NameOwnerChanged")
        && msg.get2::<&str, &str>() == (Some(SERVICE), Some(&*owner))
      {
        return Ok(None);
      }
      if msg.sender().as_ref() != Some(&owner)
        || msg.path().as_deref() != Some(PATH)
        || msg.interface().as_deref() != Some(SERVICE)
        || msg.get1::<u32>() != Some(id)
      {
        continue;
      }
      match msg.member().as_deref() {
        Some("NotificationClosed") => return Ok(None),
        Some("ActionInvoked") => {
          if let Some(key) = msg.get2::<u32, &str>().1 {
            if actions.iter().step_by(2).any(|&k| k == key) {
              return Ok(Some(key.into()));
            }
          }
        }
        _ => (),
      }
    }
  }
}
