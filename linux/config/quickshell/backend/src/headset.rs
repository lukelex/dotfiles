use serde_json::{json, Value};
use std::{collections::BTreeSet, fs, path::Path};

fn attribute(path: &Path, name: &str) -> Option<String> {
  Some(fs::read_to_string(path.join(name)).ok()?.trim().to_owned())
}

fn battery(path: &Path) -> Option<Value> {
  let event = attribute(path, "uevent")?;
  let field = |key: &str| event.lines().find_map(|line| line.strip_prefix(key));
  if field("POWER_SUPPLY_TYPE=") != Some("Battery")
    || field("POWER_SUPPLY_SCOPE=") != Some("Device")
    || field("POWER_SUPPLY_PRESENT=") != Some("1")
  {
    return None;
  }
  let status = match field("POWER_SUPPLY_STATUS=")? {
    "Charging" => "BATTERY_CHARGING",
    "Discharging" | "Not charging" | "Full" => "BATTERY_AVAILABLE",
    _ => return None,
  };
  let level = match field("POWER_SUPPLY_CAPACITY=") {
    None if status == "BATTERY_CHARGING" => -1,
    value => value?.parse::<u8>().ok().filter(|n| *n <= 100)? as i32,
  };
  Some(json!({"level": level, "status": status}))
}

// A receiver can expose several hidraw interfaces. Match its battery by USB
// ancestry, never by display name. Fall back for the entire snapshot if any
// USB audio receiver is ambiguous, so mixed setups keep all their readings.
pub fn read(dev: &Path, class: &Path) -> Option<String> {
  let mut receivers = BTreeSet::new();
  for entry in fs::read_dir(dev).ok()? {
    let name = entry.ok()?.file_name();
    if !name.as_encoded_bytes().starts_with(b"hidraw") {
      continue;
    }
    let hid = class
      .join("hidraw")
      .join(name)
      .join("device")
      .canonicalize()
      .ok()?;
    let event = attribute(&hid, "uevent")?;
    let id = event
      .lines()
      .find_map(|line| line.strip_prefix("HID_ID="))?;
    if !id.starts_with("0003:") {
      continue;
    }
    let usb = hid.ancestors().find(|p| p.join("idVendor").is_file())?;
    receivers.insert(usb.to_owned());
  }

  let mut devices = Vec::new();
  for usb in receivers {
    let mut audio = false;
    for child in fs::read_dir(&usb).ok()? {
      let child = child.ok()?;
      if !child.file_type().ok()?.is_dir() {
        continue;
      }
      let path = child.path();
      if path.join("bInterfaceClass").try_exists().ok()?
        && attribute(&path, "bInterfaceClass")? == "01"
      {
        audio = true;
        break;
      }
    }
    if !audio {
      continue;
    }
    let name = attribute(&usb, "product")?;
    let lower = name.to_ascii_lowercase();
    if !lower.contains("headset") && !lower.contains("headphones") {
      return None;
    }
    let mut reading = None;
    for entry in fs::read_dir(class.join("power_supply")).ok()? {
      let path = entry.ok()?.path().canonicalize().ok()?;
      if path.starts_with(&usb) {
        if reading.is_some() {
          return None;
        }
        reading = Some(battery(&path)?);
      }
    }
    devices.push(json!({"device": name, "battery": reading?}));
  }
  Some(json!({"devices": devices}).to_string())
}

#[cfg(test)]
mod tests {
  use super::*;
  use std::os::unix::fs::symlink;

  #[test]
  fn reads_one_battery_per_receiver_and_falls_back_on_partial_data() {
    let tmp = tempfile::tempdir().unwrap();
    let root = tmp.path();
    let dev = root.join("dev");
    let usb = root.join("usb");
    let interface = usb.join("interface");
    let supply = interface.join("hid/battery");
    fs::create_dir_all(&supply).unwrap();
    fs::create_dir(&dev).unwrap();
    fs::create_dir(root.join("power_supply")).unwrap();
    symlink(&supply, root.join("power_supply/test")).unwrap();
    fs::write(usb.join("idVendor"), "1234").unwrap();
    fs::write(usb.join("product"), "USB Headset\n").unwrap();
    fs::write(
      interface.join("hid/uevent"),
      "HID_ID=0003:00001234:00005678",
    )
    .unwrap();
    let sample = || read(&dev, root).map(|s| serde_json::from_str::<Value>(&s).unwrap());
    let empty = Some(json!({"devices":[]}));
    assert_eq!(sample(), empty);
    for name in ["hidraw0", "hidraw1"] {
      fs::write(dev.join(name), "").unwrap();
      let node = root.join("hidraw").join(name);
      fs::create_dir_all(&node).unwrap();
      symlink(interface.join("hid"), node.join("device")).unwrap();
    }
    fs::write(interface.join("bInterfaceClass"), "03").unwrap();
    assert_eq!(sample(), empty);
    fs::write(interface.join("bInterfaceClass"), "01").unwrap();
    assert_eq!(sample(), None);
    let report = |present, status, capacity| {
      fs::write(supply.join("uevent"), format!("POWER_SUPPLY_TYPE=Battery\nPOWER_SUPPLY_SCOPE=Device\nPOWER_SUPPLY_PRESENT={present}\nPOWER_SUPPLY_STATUS={status}\n{capacity}")).unwrap();
      sample()
    };
    assert_eq!(
      report(1, "Discharging", "POWER_SUPPLY_CAPACITY=0"),
      Some(
        json!({"devices":[{"device":"USB Headset","battery":{"status":"BATTERY_AVAILABLE","level":0}}]})
      )
    );
    assert_eq!(
      report(1, "Charging", "").unwrap()["devices"][0]["battery"],
      json!({"status":"BATTERY_CHARGING","level":-1})
    );
    assert_eq!(report(1, "Charging", "POWER_SUPPLY_CAPACITY=101"), None);
    assert_eq!(report(0, "Full", "POWER_SUPPLY_CAPACITY=100"), None);
    assert_eq!(report(1, "Unknown", "POWER_SUPPLY_CAPACITY=40"), None);
    fs::write(dev.join("hidraw2"), "").unwrap();
    assert_eq!(report(1, "Full", "POWER_SUPPLY_CAPACITY=100"), None);
  }
}
