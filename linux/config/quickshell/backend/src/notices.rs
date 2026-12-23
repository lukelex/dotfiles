//! Route desktop actions back to the originating QML service. Native delivery
//! IDs are meaningful only for the current notification server owner.
use crate::{bus::Bus, server::Output, settings::home};
use dbus::{channel::BusType, MessageType};
use rustix::event::{poll, PollFd, PollFlags};
use serde::Deserialize;
use std::{
  collections::HashMap,
  io::{self, BufRead, BufReader},
  os::unix::net::UnixStream,
  time::{Duration, Instant},
};

const SERVICE: &str = "org.freedesktop.Notifications";
const PATH: &str = "/org/freedesktop/Notifications";
const TIMEOUT: Duration = Duration::from_secs(3);

#[derive(Deserialize, Clone, Copy)]
#[serde(rename_all = "lowercase")]
enum Kind {
  Alarm,
  Clipboard,
  Answer,
  Error,
  Cancel,
  Bluetooth,
  Keyboard,
  Suggestion,
  Failure,
}

#[derive(Deserialize)]
struct Notice {
  id: u64,
  kind: Kind,
  title: String,
  body: String,
  #[serde(default)]
  target: String,
}

struct Pending {
  id: u64,
  kind: Kind,
  expires: Option<Instant>,
}

impl Pending {
  fn action<'a>(&self, action: &'a str) -> &'a str {
    match (self.kind, action) {
      (Kind::Suggestion, "switch" | "stay")
      | (Kind::Failure, "settings")
      | (Kind::Answer | Kind::Error, "open") => action,
      _ => "",
    }
  }

  fn finish(self, out: Output, action: &str) -> io::Result<()> {
    let action = self.action(action);
    out.data(serde_json::json!({"id": self.id, "action": action}))
  }
}

#[test]
fn only_open_can_reveal_an_ai_result() {
  for kind in [Kind::Answer, Kind::Error] {
    let pending = Pending {
      id: 7,
      kind,
      expires: None,
    };
    assert_eq!(pending.action("open"), "open");
    for action in ["failed", "switch", "settings", "default", ""] {
      assert_eq!(pending.action(action), "");
    }
  }
}

fn deliver(bus: &Bus, owner: &str, mut notice: Notice) -> io::Result<u32> {
  let label;
  let (app, icon, expiry, actions) = match notice.kind {
    Kind::Alarm => ("Application picker", "", -1, vec![]),
    Kind::Clipboard => ("Clipboard history", "", -1, vec![]),
    Kind::Answer | Kind::Error => {
      notice.title = if matches!(notice.kind, Kind::Answer) {
        "AI answer ready"
      } else {
        "AI request failed"
      }
      .into();
      notice.body.clear();
      ("Application picker", "", -1, vec!["open", "View result"])
    }
    Kind::Cancel => return Err(io::ErrorKind::InvalidInput.into()),
    Kind::Bluetooth => ("Bluetooth", "battery-low", -1, vec![]),
    Kind::Keyboard => ("KMonad", "", -1, vec![]),
    Kind::Suggestion => {
      label = format!("Switch to {}", notice.target);
      (
        "Wi-Fi",
        "wifi-low",
        0,
        vec!["switch", &label, "stay", "Keep current Wi-Fi"],
      )
    }
    Kind::Failure => (
      "Wi-Fi",
      "wifi-low",
      15000,
      vec!["settings", "Open Wi-Fi settings"],
    ),
  };
  let icon = if icon.is_empty() {
    String::new()
  } else {
    home()?
      .join(format!("dotfiles/linux/config/lucide/svg/{icon}.svg"))
      .to_string_lossy()
      .into_owned()
  };
  let mut delivery = qs_backend::notify::Notice::new(app, &notice.title);
  delivery.body = &notice.body;
  delivery.icon = icon;
  delivery.actions = &actions;
  delivery.expiry = expiry;
  if matches!(notice.kind, Kind::Bluetooth) {
    delivery.hint("urgency", 2u8);
  }
  bus
    .0
    .channel()
    .send_with_reply_and_block(delivery.request(owner)?, TIMEOUT)
    .map_err(io::Error::other)?
    .read1::<u32>()
    .map_err(io::Error::other)
}

pub fn stream(input: UnixStream, out: Output) -> io::Result<()> {
  let bus = Bus::connect(BusType::Session, &[
    "type='signal',sender='org.freedesktop.Notifications',interface='org.freedesktop.Notifications',path='/org/freedesktop/Notifications'",
    "type='signal',sender='org.freedesktop.DBus',interface='org.freedesktop.DBus',member='NameOwnerChanged',arg0='org.freedesktop.Notifications'",
  ])?;
  let (owner,): (String,) = bus
    .0
    .with_proxy("org.freedesktop.DBus", "/org/freedesktop/DBus", TIMEOUT)
    .method_call("org.freedesktop.DBus", "GetNameOwner", (SERVICE,))
    .map_err(io::Error::other)?;
  let mut reader = BufReader::new(input);
  let mut waiting = HashMap::<u32, Pending>::new();
  let channel = bus.0.channel();
  loop {
    // A signal can arrive inside Notify's blocking reply wait.
    while let Some(message) = channel.pop_message() {
      if message.msg_type() != MessageType::Signal {
        continue;
      }
      if message.sender().as_deref() == Some("org.freedesktop.DBus")
        && message.member().as_deref() == Some("NameOwnerChanged")
        && message.get2::<&str, &str>() == (Some(SERVICE), Some(owner.as_str()))
      {
        return Ok(());
      }
      if message.sender().as_deref() != Some(owner.as_str())
        || message.interface().as_deref() != Some(SERVICE)
        || message.path().as_deref() != Some(PATH)
      {
        continue;
      }
      let Some(id) = message.get1::<u32>() else {
        continue;
      };
      let action = match message.member().as_deref() {
        Some("ActionInvoked") => message.get2::<u32, &str>().1.unwrap_or(""),
        Some("NotificationClosed") => "",
        _ => continue,
      };
      if let Some(request) = waiting.remove(&id) {
        request.finish(out, action)?;
      }
    }
    let now = Instant::now();
    if let Some((&key, _)) = waiting
      .iter()
      .find(|(_, item)| item.expires.is_some_and(|end| end <= now))
    {
      waiting.remove(&key).unwrap().finish(out, "")?;
      continue;
    }
    if reader.buffer().is_empty() {
      let timeout = waiting
        .values()
        .filter_map(|item| item.expires)
        .min()
        .map(|end| end.saturating_duration_since(now).try_into().unwrap());
      let mut fds = [
        PollFd::new(reader.get_ref(), PollFlags::IN),
        PollFd::new(&bus, PollFlags::IN),
      ];
      poll(&mut fds, timeout.as_ref())?;
      if !fds[1].revents().is_empty() {
        channel
          .read_write(Some(Duration::ZERO))
          .map_err(|_| io::Error::other("Notification bus disconnected"))?;
        continue;
      }
      if fds[0].revents().is_empty() {
        continue;
      }
    }
    let mut line = String::new();
    if reader.read_line(&mut line)? == 0 {
      return Ok(());
    }
    let notice: Notice = serde_json::from_str(&line)?;
    let (id, kind) = (notice.id, notice.kind);
    if matches!(kind, Kind::Cancel) {
      waiting.retain(|_, pending| pending.id != id);
      continue;
    }
    let start = Instant::now();
    let result = deliver(&bus, &owner, notice);
    let expires = match kind {
      Kind::Suggestion => None,
      Kind::Failure => Some(start + Duration::from_secs(60)),
      Kind::Answer | Kind::Error => Some(start + Duration::from_secs(600)),
      _ => continue,
    };
    let request = Pending { id, kind, expires };
    match result {
      Ok(key) if key != 0 => {
        if let Some(previous) = waiting.insert(key, request) {
          previous.finish(out, "")?
        }
      }
      _ if matches!(kind, Kind::Answer | Kind::Error) => {
        out.data(serde_json::json!({"id": id, "action": "failed"}))?
      }
      _ => request.finish(out, "")?,
    }
  }
}
