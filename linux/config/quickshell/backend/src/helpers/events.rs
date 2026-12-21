use crate::{
  bus::Bus,
  telemetry::{i3_decode, i3_reply, i3_request},
};
use dbus::{arg::prop_cast, blocking::stdintf::org_freedesktop_dbus::Properties, channel::BusType};
use rustix::event::{poll, PollFd, PollFlags};
use std::{io, os::unix::process::CommandExt, process::Command, time::Duration};

#[derive(serde::Deserialize)]
struct WorkspaceEvent {
  change: String,
  current: Option<Workspace>,
}

#[derive(serde::Deserialize)]
struct Workspace {
  #[serde(default)]
  name: serde_json::Value,
  #[serde(default)]
  output: serde_json::Value,
}

pub fn workspaces() -> io::Result<()> {
  let mut socket = i3_request(2, r#"["workspace"]"#)?;
  if i3_reply(&mut socket, 2)?["success"] != true {
    return Err(io::Error::other("Workspace subscription failed"));
  }
  socket.set_read_timeout(None)?;
  loop {
    let event: WorkspaceEvent = i3_decode(&mut socket, 1 << 31)?;
    if event.change == "focus" {
      let Some(current) = event.current else {
        continue;
      };
      let title = format!("{} on {}", current.name, current.output);
      println!("{title}");
      let mut notice = qs_backend::notify::Notice::new("System", &title);
      notice.expiry = 650;
      let _ = super::notify(notice, "monitor", "system");
    }
  }
}

const DEVICE: &str = "org.bluez.Device1";
pub fn bluetooth() -> io::Result<()> {
  let bus=Bus::connect(BusType::System,&[
    "type='signal',sender='org.bluez',path_namespace='/org/bluez',interface='org.freedesktop.DBus.Properties',member='PropertiesChanged',arg0='org.bluez.Device1'"
  ])?;
  let channel = bus.0.channel();
  loop {
    while let Some(msg) = channel.pop_message() {
      let Ok((DEVICE, props, _)) = msg.read3::<&str, crate::bluetooth::Changes, Vec<&str>>() else {
        continue;
      };
      let Some(connected) = props
        .filter(|(key, _)| *key == "Connected")
        .find_map(|(_, mut value)| value.0.get::<bool>())
      else {
        continue;
      };
      let Some(path) = msg.path() else { continue };
      let Some((_, address)) = path.rsplit_once("/dev_") else {
        continue;
      };
      let info = bus
        .0
        .with_proxy("org.bluez", &path, Duration::from_secs(2))
        .get_all(DEVICE)
        .unwrap_or_default();
      let get = |key| {
        prop_cast::<String>(&info, key)
          .map(String::as_str)
          .unwrap_or("")
      };
      let name = match get("Alias") {
        "" => "Bluetooth device",
        v => v,
      };
      let (kind, icon) = match get("Icon") {
        "input-mouse" => ("Mouse", "mouse"),
        "input-keyboard" => ("Keyboard", "keyboard"),
        "input-tablet" => ("Tablet", "tablet"),
        "audio-card" | "audio-headset" | "audio-headphones" => ("Audio device", "headphones"),
        "phone" => ("Phone", "smartphone"),
        "computer" => ("Computer", "monitor"),
        _ => (
          "Bluetooth device",
          if connected {
            "bluetooth-connected"
          } else {
            "bluetooth-off"
          },
        ),
      };
      let state = if connected {
        "connected"
      } else {
        "disconnected"
      };
      let title = format!("Bluetooth device {state}");
      let body = format!("{kind}: {name}");
      let mut notice = qs_backend::notify::Notice::new("Bluetooth connections", &title);
      notice.body = &body;
      notice.expiry = 5000;
      notice.hint("urgency", 0u8);
      let _ = super::notify(
        notice,
        icon,
        &format!("bluetooth-{}", address.replace('_', "-")),
      );
    }
    channel
      .read_write(None)
      .map_err(|_| io::Error::other("System bus disconnected"))?;
  }
}

fn critical(bus: &Bus) -> Result<bool, dbus::Error> {
  const POWER: &str = "org.freedesktop.UPower";
  let proxy = |path| bus.0.with_proxy(POWER, path, Duration::from_secs(3));
  let (devices,): (Vec<dbus::Path<'static>>,) =
    proxy("/org/freedesktop/UPower".into()).method_call(POWER, "EnumerateDevices", ())?;
  let Some(path) = devices.into_iter().find(|p| p.contains("BAT")) else {
    return Ok(false);
  };
  let props = proxy(path).get_all("org.freedesktop.UPower.Device")?;
  Ok(
    prop_cast::<u32>(&props, "Type") == Some(&2)
      && prop_cast::<bool>(&props, "PowerSupply") == Some(&true)
      && prop_cast::<bool>(&props, "IsPresent") == Some(&true)
      && prop_cast::<u32>(&props, "State") == Some(&2)
      && prop_cast::<f64>(&props, "Percentage").is_some_and(|v| (0.0..=5.0).contains(v)),
  )
}

pub fn battery() -> io::Result<()> {
  loop {
    let Ok(bus)=Bus::connect(BusType::System,&[
      "type='signal',sender='org.freedesktop.UPower',interface='org.freedesktop.DBus.Properties',member='PropertiesChanged',arg0='org.freedesktop.UPower.Device'",
      "type='signal',sender='org.freedesktop.UPower',interface='org.freedesktop.UPower'",
      "type='signal',sender='org.freedesktop.DBus',member='NameOwnerChanged',arg0='org.freedesktop.UPower'",
    ]) else {std::thread::sleep(Duration::from_secs(30)); continue};
    'sample: loop {
      // Signals only invalidate the snapshot. Never suspend on a stale or
      // partial signal payload, or a percentage belonging to a peripheral.
      let retry = match critical(&bus) {
        Ok(true) => return Err(Command::new("u_exit").arg("suspend").exec()),
        Ok(false) => None,
        Err(_) => Some(Duration::from_secs(30).try_into().unwrap()),
      };
      loop {
        // Only BAT paths can be selected by critical(). Keep all topology
        // and owner changes, and allow any signal to retry a failed query.
        match bus.signals_matching(|msg| {
          retry.is_some()
            || msg.member().as_deref() != Some("PropertiesChanged")
            || msg.path().map_or(true, |p| p.contains("BAT"))
        }) {
          Ok(true) => continue 'sample,
          Ok(false) => (),
          Err(_) => break 'sample,
        }
        if poll(&mut [PollFd::new(&bus, PollFlags::IN)], retry.as_ref())? == 0 {
          continue 'sample;
        }
      }
    }
  }
}
