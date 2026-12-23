//! USB inventory and identity-checked storage actions.
use qs_backend::query;
use serde_json::{json, Value};
use std::{io, path::Path, process::Command};
mod automount;
mod inventory;
mod udisks;
mod watch;
pub use watch::stream;

fn run(args: &[&str], seconds: u64) -> io::Result<String> {
  let output = query::run(Command::new(args[0]).args(&args[1..]), seconds, None)?;
  if !output.status.success() {
    // findmnt reports an empty fstab as a silent no-match.
    if args.starts_with(&["findmnt", "--fstab"])
      && output.status.code() == Some(1)
      && output.stdout.is_empty()
      && output.stderr.is_empty()
    {
      return Ok(r#"{"filesystems":[]}"#.into());
    }
    let detail = String::from_utf8_lossy(&output.stderr);
    return Err(io::Error::other(format!(
      "{} failed ({}): {}",
      args[0],
      output.status,
      detail.trim()
    )));
  }
  String::from_utf8(output.stdout).map_err(io::Error::other)
}

fn query(args: &[&str], key: &str) -> io::Result<Vec<Value>> {
  let mut data: Value = serde_json::from_str(&run(args, 15)?)?;
  match data.get_mut(key).map(Value::take).unwrap_or_default() {
    Value::Array(rows) => Ok(rows),
    _ => Err(io::Error::other(format!("Missing {key}"))),
  }
}
fn text<'a>(row: &'a Value, field: &str) -> Option<&'a str> {
  row[field].as_str().filter(|s| !s.is_empty())
}
fn eligible(entry: &Value) -> bool {
  let Some(target) = text(entry, "target") else {
    return false;
  };
  target != "/"
    && !["/boot", "/efi", "/home", "/usr", "/var", "/etc", "/opt"]
      .iter()
      .any(|root| Path::new(target).starts_with(root))
    && !matches!(
      entry["fstype"].as_str(),
      Some(
        "swap"
          | "none"
          | "proc"
          | "sysfs"
          | "tmpfs"
          | "devtmpfs"
          | "cgroup"
          | "cgroup2"
          | "overlay"
      )
    )
}
fn mounts(with_identity: bool) -> io::Result<Vec<Value>> {
  let find = |mode: &str| {
    query(
      &[
        "findmnt",
        mode,
        "--json",
        "--output",
        if with_identity && mode == "--list" {
          "SOURCE,TARGET,FSTYPE,ID"
        } else {
          "SOURCE,TARGET,FSTYPE"
        },
      ],
      "filesystems",
    )
  };
  if native_enabled() {
    if let Some(rows) = inventory::mounts(with_identity) {
      return Ok(rows);
    }
  }
  let mut entries = find("--fstab")?;
  entries.retain(eligible);
  if entries.is_empty() {
    return Ok(entries);
  }
  let live = find("--list")?;
  Ok(select_mounts(entries, &live, with_identity))
}

fn select_mounts(entries: Vec<Value>, live: &[Value], with_identity: bool) -> Vec<Value> {
  let mut mounts = Vec::new();
  for entry in entries {
    let Some(active) = live
      .iter()
      .rev()
      .find(|row| row["target"] == entry["target"] && row["fstype"] != "autofs")
    else {
      continue;
    };
    let mut mount = json!({
      "target": entry["target"],
      "source": text(active, "source").or_else(|| text(&entry, "source")).unwrap_or("Unknown source"),
      "filesystem": text(active, "fstype").or_else(|| text(&entry, "fstype")).unwrap_or_default()
    });
    if with_identity {
      if let Some(id) = active["id"].as_u64() {
        mount["mountId"] = json!(id.to_string());
      }
    }
    mounts.push(mount);
  }
  mounts
}
fn native_enabled() -> bool {
  std::env::var_os("QS_STORAGE_UTIL_LINUX").is_none()
}

fn devices(with_identity: bool) -> io::Result<Vec<Value>> {
  if native_enabled() {
    if let Some(disks) = inventory::disks() {
      return Ok(select_devices(disks, with_identity));
    }
  }
  let disks = query(
    &[
      "lsblk",
      "--json",
      "--bytes",
      "--output",
      if with_identity {
        "NAME,PATH,TYPE,TRAN,RM,HOTPLUG,LABEL,FSTYPE,SIZE,MOUNTPOINTS,DISK-SEQ"
      } else {
        "NAME,PATH,TYPE,TRAN,RM,HOTPLUG,LABEL,FSTYPE,SIZE,MOUNTPOINTS"
      },
    ],
    "blockdevices",
  )?;
  Ok(select_devices(disks, with_identity))
}

fn select_devices(disks: Vec<Value>, with_identity: bool) -> Vec<Value> {
  let mut devices = Vec::new();
  for disk in disks
    .iter()
    .filter(|d| d["type"] == "disk" && d["tran"] == "usb")
  {
    let mut volumes = Vec::new();
    for part in disk["children"].as_array().into_iter().flatten() {
      if !matches!(part["type"].as_str(), Some("part" | "crypt" | "lvm")) {
        continue;
      }
      let path = text(part, "path").unwrap_or_default();
      let label = text(part, "label").unwrap_or_else(|| {
        path
          .rsplit('/')
          .next()
          .filter(|s| !s.is_empty())
          .unwrap_or("volume")
      });
      let mounts: Vec<_> = part["mountpoints"]
        .as_array()
        .into_iter()
        .flatten()
        .filter_map(Value::as_str)
        .filter(|s| !s.is_empty())
        .collect();
      let mut volume = json!({
        "path": path, "name": label, "mounts": mounts,
        "filesystem": text(part, "fstype").unwrap_or("Unknown format"),
        "size": part["size"].as_u64().unwrap_or_default()
      });
      // A newly attached drive can reuse /dev/sdX. Keep the kernel's disk
      // generation as a string so QML never rounds a 64-bit identifier.
      if with_identity {
        if let Some(seq) = disk["disk-seq"].as_u64() {
          volume["diskSequence"] = json!(seq.to_string());
        }
      }
      volumes.push(volume);
    }
    devices.push(json!({
      "id": text(disk, "path").or_else(|| text(disk, "name")),
      "name": text(disk, "label").or_else(|| text(disk, "name")).unwrap_or("USB drive"),
      "size": disk["size"].as_u64().unwrap_or_default(), "volumes": volumes
    }));
  }
  devices
}
fn preference() -> io::Result<bool> {
  crate::settings::load()?["storage"]["usbAutomount"]
    .as_bool()
    .ok_or_else(|| io::Error::other("Missing automount preference"))
}
fn snapshot(automount: bool, with_identity: bool) -> io::Result<Value> {
  Ok(
    json!({"devices":devices(with_identity)?,"fstabMounts":mounts(with_identity)?,"automount":automount}),
  )
}

pub fn execute(args: &[String]) -> io::Result<()> {
  let args: Vec<_> = args.iter().map(String::as_str).collect();
  match args.as_slice() {
    ["watch"] => return stream(&io::stdout(), crate::server::Output::default()),
    ["snapshot"] => println!("{}", snapshot(preference()?, false)?),
    args => {
      let message = action(args)?;
      if !message.is_empty() {
        println!("{message}");
      }
    }
  }
  Ok(())
}

fn action(args: &[&str]) -> io::Result<String> {
  match args {
    ["startup"] | ["automount", "on" | "off"] => {
      automount::apply(args.get(1).map(|v| *v == "on"))?;
      Ok(String::new())
    }
    [action @ ("mount" | "unmount"), path, identity @ ..] if identity.len() <= 1 => {
      let target = udisks::lookup(path)?;
      let present = devices(!identity.is_empty())?.iter().any(|disk| {
        disk["volumes"].as_array().unwrap().iter().any(|p| {
          p["path"] == *path
            && identity
              .first()
              .map_or(true, |seq| p["diskSequence"] == *seq)
        })
      });
      if path.is_empty() || !present {
        return Err(io::Error::other("USB volume is no longer available."));
      }
      if let Some(target) = target {
        return target.apply(action, path);
      }
      Ok(
        run(&["udisksctl", action, "--block-device", path], 45)?
          .trim()
          .to_owned(),
      )
    }
    ["unmount-fstab", target, identity @ ..] if identity.len() <= 1 => {
      if !mounts(!identity.is_empty())?
        .iter()
        .any(|m| m["target"] == *target && identity.first().map_or(true, |id| m["mountId"] == *id))
      {
        return Err(io::Error::other("Mount is no longer available."));
      }
      let response = run(&["umount", "--", target], 45)?;
      Ok(if response.trim().is_empty() {
        format!("Unmounted {target}")
      } else {
        response.trim().to_owned()
      })
    }
    _ => Err(io::Error::other("Invalid USB storage action")),
  }
}

fn request(req: &Value, last_id: &mut u64) -> Value {
  let id = req["id"].as_u64().unwrap_or_default();
  let response = if id <= *last_id {
    Err(io::Error::other("Stale storage request."))
  } else {
    *last_id = id;
    let path = req["path"].as_str().unwrap_or_default();
    match (req["action"].as_str(), text(req, "identity")) {
      (Some(op @ ("mount" | "unmount" | "unmount-fstab")), Some(identity)) => {
        action(&[op, path, identity])
      }
      // Keep the daemon's lifetime independent of the subscription. The
      // short-lived parent exits after startup instead of leaving a zombie
      // for the long-running server to reap when udiskie eventually exits.
      (Some("automount"), _) if matches!(path, "on" | "off") => {
        run(&["/proc/self/exe", "usb-storage", "automount", path], 90)
      }
      _ => Err(io::Error::other(
        "Invalid storage action or missing device identity.",
      )),
    }
  };
  let (message, error) = match response {
    Ok(m) => (m, String::new()),
    Err(e) => (String::new(), e.to_string()),
  };
  json!({"event":"result","id":id,"path":req["path"],"message":message,"error":error})
}
