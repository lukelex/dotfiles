//! One Overview/Storage snapshot per subscription. No background sampling.
use crate::{server::Output, telemetry};
use serde_json::{json, Value};
use std::{collections::HashSet, env, fs, io, os::unix::net::UnixStream, path::Path};

pub fn stream(mut input: UnixStream, out: Output) -> io::Result<()> {
  out.data(snapshot())?;
  // Let the channel acknowledge the snapshot by closing the subscription.
  io::copy(&mut input, &mut io::sink())?;
  Ok(())
}

fn text(path: &str) -> String {
  fs::read_to_string(path)
    .unwrap_or_default()
    .trim()
    .to_owned()
}

fn join(parts: &[&str]) -> String {
  parts
    .iter()
    .copied()
    .filter(|s| !s.is_empty())
    .collect::<Vec<_>>()
    .join(" · ")
}

fn row(icon: &str, label: &str, value: &str) -> Value {
  let value = if value.is_empty() {
    "Unavailable"
  } else {
    value
  };
  json!({ "icon": icon, "label": label, "value": value, "usage": -1 })
}

fn bytes(n: u64) -> String {
  if n < 1024 {
    return format!("{n} B");
  }
  let mut size = n as f64;
  for unit in ["KiB", "MiB", "GiB", "TiB"] {
    size /= 1024.;
    if size < 1024. || unit == "TiB" {
      return format!("{:.1} {unit}", (size * 10.).round() / 10.);
    }
  }
  unreachable!()
}

// Both meminfo and statvfs report remaining capacity.
fn metric(icon: &str, label: &str, capacity: Option<(u64, u64)>) -> Value {
  let Some((total, free)) = capacity.filter(|(total, free)| free <= total) else {
    return row(icon, label, "");
  };
  if total == 0 {
    return row(icon, label, "None");
  }
  let used = total - free;
  let usage = used as f64 / total as f64;
  let mut entry = row(
    icon,
    label,
    &format!(
      "{} / {} · {}%",
      bytes(used),
      bytes(total),
      (usage * 100.).round()
    ),
  );
  entry["usage"] = json!(usage);
  entry
}

fn memory(data: &str, total: &str, free: &str) -> Option<(u64, u64)> {
  let read = |key: &str| {
    data
      .lines()
      .find_map(|line| line.strip_prefix(key))?
      .strip_suffix(" kB")?
      .trim()
      .parse::<u64>()
      .ok()?
      .checked_mul(1024)
  };
  Some((read(total)?, read(free)?))
}

fn processor(data: &str) -> String {
  let mut cores = HashSet::new();
  let mut threads = 0;
  let mut complete = true;
  let mut name = "";
  for block in data.split("\n\n") {
    let field = |key: &str| {
      block
        .lines()
        .filter_map(|l| l.split_once(':'))
        .find(|(k, _)| k.trim() == key)
        .map(|(_, v)| v.trim())
    };
    if field("processor").is_none() {
      continue;
    }
    threads += 1;
    if name.is_empty() {
      name = field("model name").unwrap_or_default();
    }
    if let Some(pair) = field("physical id").zip(field("core id")) {
      cores.insert(pair);
    } else {
      complete = false;
    }
  }
  if !complete || threads == 0 {
    return name.to_owned();
  }
  format!(
    "{}{}{} cores · {threads} threads",
    name,
    if name.is_empty() { "" } else { "\n" },
    cores.len()
  )
}

fn graphics() -> io::Result<Vec<Value>> {
  let mut devices = udev::Enumerator::new()?;
  devices.match_subsystem("pci")?;
  devices.match_attribute("class", "0x03*")?;
  let mut rows = Vec::new();
  for device in devices.scan_devices()? {
    let prop = |key: &str| {
      device
        .property_value(key)
        .and_then(|s| s.to_str())
        .unwrap_or_default()
    };
    let name = match prop("ID_MODEL_FROM_DATABASE") {
      "" => prop("PCI_ID"),
      name => name,
    };
    let driver = device.driver().and_then(|s| s.to_str()).unwrap_or_default();
    let kind = match driver {
      "i915" | "xe" if device.sysname() == "0000:00:02.0" => "Integrated",
      "nvidia" | "nouveau" => "Discrete",
      _ => "",
    };
    rows.push(row("monitor", "Graphics", &join(&[name, kind, driver])));
  }
  Ok(rows)
}

pub(crate) fn capacity(mount: &str) -> Option<(u64, u64)> {
  let stat = rustix::fs::statvfs(mount).ok()?;
  if stat.f_frsize == 0 {
    return None;
  }
  Some((
    stat.f_blocks.checked_mul(stat.f_frsize)?,
    stat.f_bfree.checked_mul(stat.f_frsize)?,
  ))
}

fn disks(data: &str, measure: impl Fn(&str) -> Option<(u64, u64)>) -> Vec<Value> {
  let mut rows = indexmap::IndexMap::<String, Value>::new();
  for line in data.lines() {
    let mut fields = line.split_whitespace();
    let (Some(source), Some(path), Some(kind)) = (fields.next(), fields.next(), fields.next())
    else {
      continue;
    };
    // Avoid pseudo filesystems, loop images and blocking network mounts.
    if !source.starts_with("/dev/") || source.starts_with("/dev/loop") || !path.starts_with('/') {
      continue;
    }
    let path = path
      .replace("\\040", " ")
      .replace("\\011", "\t")
      .replace("\\012", "\n")
      .replace("\\134", "\\");
    let key = if kind == "btrfs" {
      format!("btrfs:{source}")
    } else {
      path.clone()
    };
    if let Some(entry) = rows.get_mut(&key) {
      let mounts = entry["mounts"].as_array_mut().unwrap();
      if !mounts.iter().any(|m| m == &path) {
        mounts.push(json!(path));
        entry["label"] = json!(format!("{}, {path}", entry["label"].as_str().unwrap()));
      }
      continue;
    }
    let size = measure(&path);
    let mut entry = metric("hard-drive", &path, size);
    if let Some((_, free)) = size.filter(|(total, free)| *total > 0 && free <= total) {
      entry["free"] = json!(bytes(free));
    }
    entry["mounts"] = json!([path]);
    entry["value"] = json!(join(&[entry["value"].as_str().unwrap(), kind]));
    rows.insert(key, entry);
  }
  rows.into_values().collect()
}

fn uptime(data: &str) -> Option<String> {
  let minutes = data
    .split_whitespace()
    .next()?
    .split('.')
    .next()?
    .parse::<u64>()
    .ok()?
    / 60;
  let days = if minutes >= 1440 {
    format!("{}d ", minutes / 1440)
  } else {
    String::new()
  };
  Some(format!("{days}{}h {}m", minutes / 60 % 24, minutes % 60))
}

fn desktop() -> (String, String) {
  let var = |key| env::var(key).unwrap_or_default();
  let protocol = match var("XDG_SESSION_TYPE").as_str() {
    "wayland" => "Wayland",
    "x11" => "X11",
    _ if !var("WAYLAND_DISPLAY").is_empty() => "Wayland",
    _ if !var("DISPLAY").is_empty() => "X11",
    _ => "",
  };
  let desktop = var("XDG_CURRENT_DESKTOP");
  let (wm, version) = if !var("HYPRLAND_INSTANCE_SIGNATURE").is_empty() {
    ("Hyprland", telemetry::hypr("version"))
  } else if !var("I3SOCK").is_empty() {
    (
      "i3",
      telemetry::i3_request(7, "")
        .and_then(|mut socket| telemetry::i3_reply(&mut socket, 7))
        .ok(),
    )
  } else {
    ("", None)
  };
  let version = version
    .as_ref()
    .and_then(|v| {
      v["version"]
        .as_str()
        .or_else(|| v["human_readable"].as_str())
    })
    .unwrap_or_default();
  let de = if desktop.eq_ignore_ascii_case(wm) {
    ""
  } else {
    &desktop
  };
  (join(&[de, wm, version]), protocol.to_owned())
}

fn packages(dir: &Path) -> io::Result<usize> {
  fs::read_dir(dir)?.try_fold(0, |count, entry| {
    Ok(count + usize::from(entry?.file_type()?.is_dir()))
  })
}

fn snapshot() -> Value {
  let dmi = |key| text(&format!("/sys/class/dmi/id/{key}"));
  let model = ["product_version", "product_family", "product_name"]
    .into_iter()
    .map(dmi)
    .find(|v| {
      !matches!(
        v.as_str(),
        "" | "None" | "Default string" | "To be filled by O.E.M." | "System Version"
      )
    })
    .unwrap_or_default();
  let mem = text("/proc/meminfo");
  let mut hardware = vec![row("cpu", "Processor", &processor(&text("/proc/cpuinfo")))];
  hardware.extend(graphics().unwrap_or_default());
  hardware.push(metric(
    "memory-stick",
    "Memory",
    memory(&mem, "MemTotal:", "MemAvailable:"),
  ));
  hardware.push(metric(
    "memory-stick",
    "Swap",
    memory(&mem, "SwapTotal:", "SwapFree:"),
  ));
  let mut groups = vec![json!({"title":"Hardware","icon":"cpu","rows":hardware})];
  let storage = disks(&text("/proc/self/mounts"), capacity);
  if !storage.is_empty() {
    groups.push(json!({"title":"Storage","icon":"hard-drive","rows":storage}));
  }
  let (desktop, protocol) = desktop();
  let uid = rustix::process::getuid().as_raw().to_string();
  let passwd = text("/etc/passwd");
  let shell = passwd
    .lines()
    .find(|l| l.split(':').nth(2) == Some(&uid))
    .and_then(|l| l.split(':').nth(6))
    .unwrap_or_default();
  let kernel = join(&[
    &text("/proc/sys/kernel/ostype"),
    &text("/proc/sys/kernel/osrelease"),
    env::consts::ARCH,
  ]);
  let count = packages(Path::new("/var/lib/pacman/local"))
    .map(|n| n.to_string())
    .unwrap_or_default();
  let session = [
    row(
      "clock",
      "Uptime",
      &uptime(&text("/proc/uptime")).unwrap_or_default(),
    ),
    row("cpu", "Kernel", &kernel),
    row("monitor", "Desktop", &desktop),
    row("monitor", "Session", &protocol),
    row("box", "Login shell", shell),
    row("box", "Packages", &count),
  ];
  groups.push(json!({"title":"Desktop & session","icon":"box","rows":session}));
  let hostname = text("/proc/sys/kernel/hostname");
  let os = gio::glib::os_info("PRETTY_NAME")
    .or_else(|| gio::glib::os_info("NAME"))
    .unwrap_or_default();
  json!({
    "hostname": if hostname.is_empty() { "This computer" } else { &hostname },
    "model": join(&[&dmi("sys_vendor"), &model]),
    "os": os.as_str(),
    "groups": groups
  })
}

#[cfg(test)]
mod tests {
  use super::*;

  #[test]
  fn missing_or_invalid_capacity_is_not_zero() {
    for data in [
      "",
      "SwapTotal: 0 kB",
      "SwapTotal: 0 kB\nSwapFree: 1 kB",
      "SwapTotal: 4 B\nSwapFree: 1 B",
    ] {
      let entry = metric(
        "memory-stick",
        "Swap",
        memory(data, "SwapTotal:", "SwapFree:"),
      );
      assert_eq!(entry["usage"], -1);
      assert_eq!(entry["value"], "Unavailable");
    }
    assert_eq!(metric("", "", Some((0, 0)))["value"], "None");
    let data = "MemTotal:  8 kB\nMemAvailable: 2 kB";
    assert_eq!(
      metric("", "", memory(data, "MemTotal:", "MemAvailable:"))["value"],
      "6.0 KiB / 8.0 KiB · 75%"
    );
  }

  #[test]
  fn shared_mounts_and_unavailable_storage() {
    let rows = disks(
      "/dev/a / btrfs rw\n/dev/a /home btrfs rw\n/dev/b /my\\040disk ext4 rw\ntmpfs /run tmpfs rw",
      |path| match path {
        "/" => Some((100, 50)),
        "/my disk" => Some((100, 101)),
        _ => panic!("unexpected measurement"),
      },
    );
    assert_eq!(rows.len(), 2);
    assert_eq!(rows[0]["mounts"], json!(["/", "/home"]));
    assert_eq!(rows[0]["label"], "/, /home");
    assert_eq!(rows[0]["value"], "50 B / 100 B · 50% · btrfs");
    assert_eq!(rows[0]["free"], "50 B");
    assert_eq!(rows[1]["value"], "Unavailable · ext4");
    assert!(rows[1].get("free").is_none());
  }

  #[test]
  fn topology_counts_sockets_and_threads() {
    let data = "processor: 0\nmodel name: Test\nphysical id: 0\ncore id: 0";
    assert_eq!(
      processor(&format!(
        "{data}\n\n{data}\n\nprocessor: 2\nphysical id: 1\ncore id: 0"
      )),
      "Test\n2 cores · 3 threads"
    );
    assert_eq!(processor("processor: 0\nmodel name: Test"), "Test");
    assert_eq!(uptime("90061.23 123").as_deref(), Some("1d 1h 1m"));
    assert_eq!(uptime(""), None);
  }
}
