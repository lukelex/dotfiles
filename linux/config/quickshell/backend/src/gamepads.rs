use evdev::raw_stream::RawDevice;
use rustix::event::{poll, PollFd, PollFlags};
use serde_json::{json, Value};
use std::{
  fs, io,
  os::unix::{fs::OpenOptionsExt, net::UnixStream},
  path::Path,
  time::Duration,
};

fn attribute(path: &Path, key: &str) -> Option<String> {
  fs::read_to_string(path.join(key))
    .ok()
    .map(|s| s.trim().to_owned())
    .filter(|s| !s.is_empty())
}

fn reading(name: &str, parent: &Path, supplies: &Path) -> Value {
  let mut result = json!({"name": name, "percentage": null, "charging": false});
  for entry in fs::read_dir(supplies).into_iter().flatten().flatten() {
    let Ok(path) = entry.path().canonicalize() else {
      continue;
    };
    if !path.starts_with(parent)
      || attribute(&path, "type").as_deref() != Some("Battery")
      || attribute(&path, "present").as_deref() == Some("0")
    {
      continue;
    }
    let level = attribute(&path, "capacity")
      .and_then(|v| v.parse::<u8>().ok())
      .filter(|v| *v <= 100);
    result["percentage"] = json!(level);
    result["charging"] = json!(attribute(&path, "status").as_deref() == Some("Charging"));
    break;
  }
  result
}

fn describe(node: &Path, parent: &Path, supplies: &Path) -> Value {
  let name = attribute(node, "name").unwrap_or_else(|| "Gamepad".into());
  let mut device = reading(&name.replace("8BitDo 8BitDo ", "8BitDo "), parent, supplies);
  device["id"] = json!(node.file_name().and_then(|s| s.to_str()));
  if let (Some(vendor), Some(product)) =
    (attribute(node, "id/vendor"), attribute(node, "id/product"))
  {
    if vendor != "0000" || product != "0000" {
      device["hardwareId"] = json!(format!("{vendor}:{product}"));
    }
  }
  device["connection"] = json!(match attribute(node, "id/bustype").as_deref() {
    Some("0005") => "Bluetooth",
    Some("0003") if device["hardwareId"] == "2dc8:3013" => "2.4 GHz USB receiver",
    Some("0003") => "USB",
    Some("0006") => "Virtual",
    _ => "Unknown connection",
  });
  device
}

fn joysticks() -> io::Result<udev::Enumerator> {
  let mut inputs = udev::Enumerator::new()?;
  inputs.match_subsystem("input")?;
  inputs.match_sysname("event*")?;
  inputs.match_property("ID_INPUT_JOYSTICK", "1")?;
  Ok(inputs)
}

pub fn read() -> io::Result<String> {
  let mut inputs = joysticks()?;
  let mut vendors = std::collections::HashMap::new();
  let mut devices = std::collections::BTreeMap::new();
  for input in inputs.scan_devices()? {
    let Some(node) = input.syspath().parent() else {
      continue;
    };
    if let Some(vendor) = input.property_value("ID_VENDOR").and_then(|s| s.to_str()) {
      vendors.insert(
        node.file_name().unwrap().to_string_lossy().into_owned(),
        vendor.replace('_', " "),
      );
    }
    // Multiple pads can share a USB receiver. Scope each reading to its
    // own HID or driver device, never to the entire receiver or host.
    let hid = input.parent_with_subsystem("hid")?;
    let driver = node.join("device").canonicalize().ok();
    let parent = hid
      .as_ref()
      .map(|h| h.syspath())
      .or(driver.as_deref())
      .unwrap_or(node);
    devices.insert(node.to_owned(), parent.to_owned());
  }
  let mut pads = inventory(&devices, Path::new("/sys/class/power_supply"));
  for pad in &mut pads {
    if let Some(vendor) = pad["id"].as_str().and_then(|id| vendors.get(id)) {
      pad["manufacturer"] = json!(vendor);
    }
  }
  Ok(json!(pads).to_string())
}

fn axis_name(code: u16, alternate: bool) -> String {
  match code {
    0 => "Left stick X",
    1 => "Left stick Y",
    2 if alternate => "Right stick X",
    5 if alternate => "Right stick Y",
    2 | 10 => "Left trigger",
    5 | 9 => "Right trigger",
    3 => "Right stick X",
    4 => "Right stick Y",
    16 => "D-pad X",
    17 => "D-pad Y",
    _ => return format!("Axis {code}"),
  }
  .into()
}

fn snapshot(device: &RawDevice) -> io::Result<Value> {
  let pressed = device.get_key_state()?;
  let buttons: Vec<_> = device
    .supported_keys()
    .into_iter()
    .flat_map(|keys| keys.iter())
    .filter(|key| matches!(key.0, 0x100..=0x13f | 0x220..=0x223 | 0x2c0..=0x2ff))
    .map(|key| {
      let name = match key.0 {
        0x2c0..=0x2ff => format!("Extra {}", key.0 - 0x2c0 + 1),
        0x136 => "L1".into(),
        0x137 => "R1".into(),
        0x138 => "L2".into(),
        0x139 => "R2".into(),
        0x13d => "L3".into(),
        0x13e => "R3".into(),
        _ => format!("{key:?}")
          .strip_prefix("BTN_")
          .map(|s| s.replace('_', " "))
          .unwrap_or_else(|| format!("Button {}", key.0)),
      };
      json!({"name":name, "pressed":pressed.contains(key)})
    })
    .collect();
  let axes: Vec<_> = device.get_absinfo()?.collect();
  let has = |code| axes.iter().any(|(axis, _)| axis.0 == code);
  let alternate = has(9) && has(10) && !has(3) && !has(4);
  let readings: Vec<_> = axes.iter().map(|(axis, info)| {
    json!({"name":axis_name(axis.0, alternate), "min":info.minimum(), "max":info.maximum(), "value":info.value()})
  }).collect();
  Ok(json!({"buttons":buttons, "axes":readings}))
}

// Only the visible settings page subscribes. Open joystick nodes read-only
// without grabbing them; a refresh request never supplies a device path.
pub fn stream(control: UnixStream, send: impl Fn(Value) -> io::Result<()>) -> io::Result<()> {
  let mut pads: Vec<(String, RawDevice, Value)> = Vec::new();
  let mut refresh = true;
  loop {
    if refresh {
      pads.clear();
      for input in joysticks()?.scan_devices()? {
        let Some(node) = input.syspath().parent().and_then(Path::file_name) else {
          continue;
        };
        let Some(path) = input.devnode() else {
          continue;
        };
        let id = node.to_string_lossy().into_owned();
        let opened = fs::OpenOptions::new()
          .read(true)
          .custom_flags(libc::O_NONBLOCK)
          .open(path)
          .and_then(|file| RawDevice::from_fd(file.into()));
        match opened {
          Ok(device) => pads.push((id, device, Value::Null)),
          Err(_) => send(json!({"id":id,"error":"Cannot open this controller for testing."}))?,
        }
      }
      refresh = false;
    }
    for (id, device, previous) in &mut pads {
      let sample =
        snapshot(device).unwrap_or_else(|_| json!({"error":"Input readings unavailable."}));
      if sample != *previous {
        send(json!({"id":id,"sample":sample}))?;
        *previous = sample;
      }
    }
    let mut fds = vec![PollFd::new(&control, PollFlags::IN)];
    fds.extend(
      pads
        .iter()
        .map(|(_, pad, _)| PollFd::new(pad, PollFlags::IN)),
    );
    poll(&mut fds, None)?;
    if !fds[0].revents().is_empty() {
      if rustix::io::read(&control, &mut [0u8; 4096])? == 0 {
        return Ok(());
      }
      refresh = true;
      continue;
    }
    let events: Vec<_> = fds.iter().skip(1).map(|fd| fd.revents()).collect();
    for (i, flags) in events.into_iter().enumerate().rev() {
      if flags.is_empty() {
        continue;
      }
      // Drain queued events; the next snapshot reads current state even after overflow.
      if !flags.contains(PollFlags::IN) || rustix::io::read(&pads[i].1, &mut [0u8; 16384]).is_err()
      {
        let (id, _, _) = pads.remove(i);
        send(json!({"id":id,"error":"Controller disconnected."}))?;
      }
    }
    // Bound updates during motion to ~30 Hz. Idle controllers block above.
    poll(
      &mut [PollFd::new(&control, PollFlags::IN)],
      Some(&Duration::from_millis(32).try_into().unwrap()),
    )?;
  }
}

#[test]
fn maps_common_and_alternate_trigger_layouts() {
  assert_eq!(axis_name(2, false), "Left trigger");
  assert_eq!(axis_name(2, true), "Right stick X");
  assert_eq!(axis_name(10, true), "Left trigger");
  assert_eq!(axis_name(22, false), "Axis 22");
}

fn inventory(
  devices: &std::collections::BTreeMap<std::path::PathBuf, std::path::PathBuf>,
  supplies: &Path,
) -> Vec<Value> {
  devices
    .iter()
    .map(|(node, parent)| {
      // A shared parent cannot identify which pad owns a battery.
      let shared = devices
        .iter()
        .any(|(other, path)| other != node && path == parent);
      describe(node, if shared { node } else { parent }, supplies)
    })
    .collect()
}

#[test]
fn generic_controllers_keep_separate_readings() {
  let temp = tempfile::tempdir().unwrap();
  let root = temp.path().canonicalize().unwrap();
  let usb = root.join("a");
  let bt = root.join("b");
  for (pad, bus) in [(&usb, "0003"), (&bt, "0005")] {
    fs::create_dir_all(pad.join("id")).unwrap();
    fs::write(pad.join("id/bustype"), bus).unwrap();
    fs::write(pad.join("name"), "Generic Controller").unwrap();
  }
  fs::write(bt.join("type"), "Battery").unwrap();
  fs::write(bt.join("capacity"), "67").unwrap();
  let devices = [(usb.clone(), root.clone()), (bt.clone(), root.clone())].into();
  let pads = inventory(&devices, &root);
  assert_eq!(pads.len(), 2);
  assert_eq!(pads[0]["connection"], "USB");
  assert!(pads[0]["percentage"].is_null());
  assert_eq!(pads[1]["connection"], "Bluetooth");
  assert_eq!(pads[1]["percentage"], 67);
  assert_eq!(describe(&root, &root, &usb)["name"], "Gamepad");
}

#[test]
fn battery_is_scoped_to_the_controller() {
  let temp = tempfile::tempdir().unwrap();
  let root = temp.path().canonicalize().unwrap();
  let battery = root.join("pad");
  fs::create_dir(&battery).unwrap();
  fs::write(battery.join("type"), "Battery").unwrap();
  fs::write(battery.join("capacity"), "12").unwrap();
  fs::write(battery.join("status"), "Charging").unwrap();
  assert!(reading("Other", &root.join("other"), &root)["percentage"].is_null());
  let pad = reading("Pad", &battery, &root);
  assert_eq!(pad["percentage"], 12);
  assert_eq!(pad["charging"], true);
  fs::write(battery.join("capacity"), "255").unwrap();
  assert!(reading("Pad", &battery, &root)["percentage"].is_null());
}
