use rustix::event::{poll, PollFd, PollFlags};
use std::{
  io,
  time::{Duration, Instant},
};

struct Change {
  added: bool,
  name: String,
  icon: &'static str,
  tag: String,
}

fn change<'a>(action: &str, path: &str, property: impl Fn(&str) -> &'a str) -> Option<Change> {
  let added = match action {
    "add" => true,
    "remove" => false,
    _ => return None,
  };
  let leaf = path.rsplit('/').next()?;
  if leaf
    .strip_prefix("usb")
    .is_some_and(|s| !s.is_empty() && s.bytes().all(|b| b.is_ascii_digit()))
  {
    return None;
  }
  let interfaces = property("ID_USB_INTERFACES");
  let class = |prefix: &str| {
    interfaces
      .split(':')
      .any(|v| v.len() == 6 && v.starts_with(prefix))
  };
  let generic = ("", if added { "usb" } else { "unplug" });
  let (kind, icon) = match (class("030101"), class("030102")) {
    (true, true) => generic,
    (true, false) => ("Keyboard: ", "keyboard"),
    (false, true) => ("Mouse: ", "mouse"),
    _ if class("08") => ("Storage device: ", "hard-drive"),
    _ if class("0e") => ("Camera: ", "camera"),
    _ if class("07") => ("Printer: ", "printer"),
    _ if class("01") => ("Audio device: ", "speaker"),
    _ if class("09") => ("USB hub: ", "usb"),
    // The 8BitDo Ultimate reports only generic HID, shared by many peripherals.
    _ if (property("ID_VENDOR_ID"), property("ID_MODEL_ID")) == ("2dc8", "3013")
      || ["ID_MODEL", "ID_MODEL_FROM_DATABASE"]
        .iter()
        .any(|key| property(key).to_ascii_lowercase().contains("gamepad")) =>
    {
      ("Gamepad: ", "gamepad-2")
    }
    _ => generic,
  };
  let field = |key| {
    let value = property(&format!("{key}_FROM_DATABASE"));
    if value.is_empty() {
      property(key)
    } else {
      value
    }
  };
  let vendor = field("ID_VENDOR");
  let model = field("ID_MODEL");
  let model = if model.is_empty() {
    "USB device"
  } else {
    model
  };
  let name = format!(
    "{kind}{vendor}{}{model}",
    if vendor.is_empty() { "" } else { " " }
  )
  .replace('_', " ");
  Some(Change {
    added,
    name,
    icon,
    tag: format!("usb-{}", path.replace(|c: char| !c.is_alphanumeric(), "-")),
  })
}

struct Batch {
  first: Instant,
  last: Instant,
  added: usize,
  removed: usize,
  shown: Vec<Change>,
}
impl Batch {
  fn new(now: Instant) -> Self {
    Self {
      first: now,
      last: now,
      added: 0,
      removed: 0,
      shown: vec![],
    }
  }
  fn push(&mut self, item: Change, now: Instant) {
    self.last = now;
    if item.added {
      self.added += 1
    } else {
      self.removed += 1
    }
    if self.shown.len() < 5 {
      self.shown.push(item)
    }
  }
  fn due(&self) -> Instant {
    (self.first + Duration::from_secs(3)).min(self.last + Duration::from_secs(1))
  }
  fn message(&self) -> (String, String, &str, &str) {
    let (a, r) = (self.added, self.removed);
    let state = |c: &Change| if c.added { "connected" } else { "disconnected" };
    if a + r == 1 {
      let c = &self.shown[0];
      return (
        format!("USB device {}", state(c)),
        c.name.clone(),
        c.icon,
        &c.tag,
      );
    }
    let title = match (a, r) {
      (0, _) => format!("{r} USB devices disconnected"),
      (_, 0) => format!("{a} USB devices connected"),
      _ => format!("USB: {a} connected, {r} disconnected"),
    };
    let mut lines = self
      .shown
      .iter()
      .map(|c| format!("{} ({})", c.name, state(c)))
      .collect::<Vec<_>>();
    if a + r > 5 {
      lines.push(format!("… and {} more", a + r - 5))
    }
    (
      title,
      lines.join("\n"),
      if a == 0 { "unplug" } else { "usb" },
      "usb-batch",
    )
  }
}

pub fn watch() -> io::Result<()> {
  let socket = udev::MonitorBuilder::new()?
    .match_subsystem_devtype("usb", "usb_device")?
    .listen()?;
  let mut batch: Option<Batch> = None;
  loop {
    let timeout = if let Some(b) = &batch {
      let left = b.due().saturating_duration_since(Instant::now());
      if left.is_zero() {
        let (title, body, icon, tag) = b.message();
        let mut notice = qs_backend::notify::Notice::new("USB connections", &title);
        notice.body = &body;
        notice.expiry = 5000;
        notice.hint("urgency", 0u8);
        let _ = super::notify(notice, icon, tag);
        batch = None;
        continue;
      }
      Some(left.try_into().unwrap())
    } else {
      None
    };
    let mut fds = [PollFd::new(&socket, PollFlags::IN)];
    if poll(&mut fds, timeout.as_ref())? == 0 {
      continue;
    }
    if !fds[0].revents().contains(PollFlags::IN) {
      return Err(io::Error::other("USB monitor disconnected"));
    }
    if let Some(event) = socket.iter().next() {
      let prop = |key: &str| {
        event
          .property_value(key)
          .and_then(|s| s.to_str())
          .unwrap_or("")
      };
      if let Some(item) = change(prop("ACTION"), prop("DEVPATH"), prop) {
        let now = Instant::now();
        batch.get_or_insert_with(|| Batch::new(now)).push(item, now);
      }
    }
  }
}

#[test]
fn gamepad_icons() {
  for action in ["add", "remove"] {
    let icon = |vendor, model| {
      change(action, "/usb3/3-6", |key| match key {
        "ID_USB_INTERFACES" => ":030000:",
        "ID_VENDOR_ID" => vendor,
        "ID_MODEL_ID" => "3013",
        "ID_MODEL" => model,
        _ => "",
      })
      .unwrap()
      .icon
    };
    assert_eq!(
      icon("2dc8", "8BitDo_Ultimate_wireless_Controller_for_PC"),
      "gamepad-2"
    );
    assert_eq!(icon("", "USB_GamePad"), "gamepad-2");
    assert_eq!(
      icon("", "Fan_Controller"),
      if action == "add" { "usb" } else { "unplug" }
    );
  }
}

#[test]
fn classifications_and_deadlines() {
  let event = |action, path, classes: &'static str| {
    change(action, path, |key| match key {
      "ID_MODEL_FROM_DATABASE" => "Test_board",
      "ID_MODEL" => "ignored",
      "ID_USB_INTERFACES" => classes,
      _ => "",
    })
  };
  assert!(event("add", "/usb12", "").is_none());
  assert!(event("change", "/usb1/1-1", "").is_none());
  let now = Instant::now();
  let mut b = Batch::new(now);
  b.push(event("add", "/usb1/1-1", ":030101:").unwrap(), now);
  assert_eq!(
    b.message(),
    (
      "USB device connected".into(),
      "Keyboard: Test board".into(),
      "keyboard",
      "usb--usb1-1-1"
    )
  );
  assert_eq!(b.due(), now + Duration::from_secs(1));
  for i in 1..7 {
    b.push(
      event("remove", "/usb1/1-1", ":030101:030102:").unwrap(),
      now + Duration::from_millis(i * 400),
    );
  }
  assert_eq!(b.due(), now + Duration::from_secs(3));
  let (title, body, _, _) = b.message();
  assert_eq!(title, "USB: 1 connected, 6 disconnected");
  assert!(body.ends_with("\nTest board (disconnected)\n… and 2 more"));
}
