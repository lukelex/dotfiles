//! Visible-only system readings and on-demand i3 IPC.
use crate::bus::Bus;
use dbus::{blocking::stdintf::org_freedesktop_dbus::Properties, channel::BusType};
use serde_json::{json, Value};
use std::{
  env, fs,
  io::{self, BufRead, Read, Write},
  os::unix::net::UnixStream,
  path::{Path, PathBuf},
  time::Duration,
};

pub fn hypr(name: &str) -> Option<Value> {
  let mut path = PathBuf::from(env::var_os("XDG_RUNTIME_DIR")?);
  path.push("hypr");
  path.push(env::var_os("HYPRLAND_INSTANCE_SIGNATURE")?);
  let mut socket = UnixStream::connect(path.join(".socket.sock")).ok()?;
  let timeout = Some(Duration::from_millis(350));
  socket.set_read_timeout(timeout).ok()?;
  socket.set_write_timeout(timeout).ok()?;
  socket.write_all(format!("j/{name}").as_bytes()).ok()?;
  let mut data = Vec::new();
  socket.take(1024 * 1024).read_to_end(&mut data).ok()?;
  serde_json::from_slice(&data).ok()
}

fn cpu(path: &Path) -> Option<String> {
  let mut line = String::new();
  io::BufReader::new(fs::File::open(path).ok()?)
    .read_line(&mut line)
    .ok()?;
  let mut fields = line.split_whitespace();
  if fields.next()? != "cpu" {
    return None;
  }
  let mut ticks = [0u64; 8];
  for tick in &mut ticks {
    *tick = fields.next()?.parse().ok()?;
  }
  // User and nice already include guest time.
  let total = ticks.into_iter().try_fold(0u64, u64::checked_add)?;
  Some(format!("{total} {}", ticks[3] + ticks[4]))
}

fn memory(path: &Path) -> Option<String> {
  let data = fs::read_to_string(path).ok()?;
  let value = |key: &str| {
    data
      .lines()
      .find_map(|line| line.strip_prefix(key))?
      .split_whitespace()
      .next()?
      .parse::<u64>()
      .ok()
  };
  Some(format!(
    "{} {}",
    value("MemTotal:")?,
    value("MemAvailable:")?
  ))
}

// sysfs reports page-sized files even for a single number. Read the
// attribute directly without a size query or a page allocation per file.
fn attribute(path: PathBuf) -> io::Result<String> {
  let mut value = String::with_capacity(64);
  fs::File::open(path)?.read_to_string(&mut value)?;
  Ok(value)
}

fn temperatures(root: &Path) -> Value {
  let mut chips = json!({});
  let mut paths: Vec<_> = fs::read_dir(root)
    .into_iter()
    .flatten()
    .flatten()
    .map(|e| e.path())
    .collect();
  paths.sort_unstable();
  for path in paths {
    let Ok(name) = attribute(path.join("name")) else {
      continue;
    };
    let name = name.trim().to_ascii_lowercase();
    if ![
      "k10temp",
      "coretemp",
      "zenpower",
      "cpu_thermal",
      "amdgpu",
      "nouveau",
      "nvidia",
    ]
    .iter()
    .any(|n| name.starts_with(n))
    {
      continue;
    }
    let Some(value) = attribute(path.join("temp1_input"))
      .ok()
      .and_then(|v| v.trim().parse::<i64>().ok())
    else {
      continue;
    };
    chips[format!("{}-{}", name, path.file_name().unwrap().to_string_lossy())] =
      json!({"temp1":{"temp1_input":value as f64/1000.}});
  }
  chips
}

pub fn system(root: &Path) -> String {
  let cpu = cpu(&root.join("proc/stat")).unwrap_or_default();
  let mem = memory(&root.join("proc/meminfo")).unwrap_or_default();
  let load = fs::read_to_string(root.join("proc/loadavg")).unwrap_or_default();
  let load = load.split_whitespace().next().unwrap_or_default();
  let mut cards: Vec<_> = fs::read_dir(root.join("sys/class/drm"))
    .into_iter()
    .flatten()
    .flatten()
    // Connector entries (card1-DP-1 etc.) are not GPU devices.
    .filter(|e| {
      e.file_name()
        .as_encoded_bytes()
        .strip_prefix(b"card")
        .is_some_and(|id| !id.is_empty() && id.iter().all(u8::is_ascii_digit))
    })
    .map(|e| e.path())
    .collect();
  cards.sort_unstable();
  let gpu = cards
    .iter()
    .find_map(|p| attribute(p.join("device/gpu_busy_percent")).ok());
  let gpu = gpu.as_deref().map(str::trim).unwrap_or("absent");
  json!({"status":format!("{cpu}\n{mem}\n{load}\n{gpu}"),"sensors":temperatures(&root.join("sys/class/hwmon"))}).to_string()
}

const SYSTEMD: &str = "org.freedesktop.systemd1";
const MANAGER: &str = "org.freedesktop.systemd1.Manager";
const TIMEOUT: Duration = Duration::from_secs(2);

pub fn systemd() -> io::Result<Bus> {
  let bus=Bus::connect(BusType::Session,&[
    "type='signal',sender='org.freedesktop.systemd1',path='/org/freedesktop/systemd1/unit/gammastep_2eservice',member='PropertiesChanged',arg0='org.freedesktop.systemd1.Unit'",
  ])?;
  let _: () = bus
    .0
    .with_proxy(SYSTEMD, "/org/freedesktop/systemd1", TIMEOUT)
    .method_call(MANAGER, "Subscribe", ())
    .map_err(io::Error::other)?;
  Ok(bus)
}

pub fn night(bus: &Bus) -> io::Result<String> {
  let (path,): (dbus::Path<'static>,) = bus
    .0
    .with_proxy(SYSTEMD, "/org/freedesktop/systemd1", TIMEOUT)
    .method_call(MANAGER, "LoadUnit", ("gammastep.service",))
    .map_err(io::Error::other)?;
  let unit = bus.0.with_proxy(SYSTEMD, path, TIMEOUT);
  let get = |key| -> Result<String, _> { unit.get("org.freedesktop.systemd1.Unit", key) };
  Ok(format!(
    "LoadState={}\nActiveState={}",
    get("LoadState").map_err(io::Error::other)?,
    get("ActiveState").map_err(io::Error::other)?
  ))
}

pub fn inhibitors(bus: &Bus) -> io::Result<String> {
  type Entry = (String, String, String, String, u32, u32);
  let (list,): (Vec<Entry>,) = bus
    .0
    .with_proxy("org.freedesktop.login1", "/org/freedesktop/login1", TIMEOUT)
    .method_call("org.freedesktop.login1.Manager", "ListInhibitors", ())
    .map_err(io::Error::other)?;
  Ok(
    json!(list
      .into_iter()
      .map(|row| json!({"what":row.0}))
      .collect::<Vec<_>>())
    .to_string(),
  )
}

// Never send window names, titles or the full workspace tree to the shell.
#[derive(serde::Deserialize, Default)]
#[serde(default)]
struct Container {
  focused: bool,
  id: Option<u64>,
  layout: Option<String>,
  #[serde(rename = "type")]
  kind: String,
  nodes: Vec<Container>,
}

fn focus(node: &Container, parent: Option<&Container>) -> Option<Value> {
  if node.focused {
    let container = if node.kind == "workspace" {
      node
    } else {
      parent?
    };
    return Some(json!({"id":node.id?.to_string(),"layout":container.layout.as_deref()?}));
  }
  node.nodes.iter().find_map(|n| focus(n, Some(node)))
}

pub fn i3_request(kind: u32, payload: &str) -> io::Result<UnixStream> {
  let path = match env::var_os("I3SOCK").filter(|s| !s.is_empty()) {
    Some(path) => path,
    None => {
      let result = qs_backend::query::run(
        std::process::Command::new("i3").arg("--get-socketpath"),
        2,
        None,
      )?;
      if !result.status.success() {
        return Err(io::Error::other("No i3 socket"));
      }
      String::from_utf8_lossy(&result.stdout).trim().into()
    }
  };
  let mut socket = UnixStream::connect(path)?;
  socket.set_read_timeout(Some(TIMEOUT))?;
  socket.set_write_timeout(Some(TIMEOUT))?;
  let mut header = [0u8; 14];
  header[..6].copy_from_slice(b"i3-ipc");
  header[6..10].copy_from_slice(&(payload.len() as u32).to_ne_bytes());
  header[10..].copy_from_slice(&kind.to_ne_bytes());
  socket.write_all(&header)?;
  socket.write_all(payload.as_bytes())?;
  Ok(socket)
}

pub fn i3_reply(socket: &mut UnixStream, kind: u32) -> io::Result<Value> {
  i3_decode(socket, kind)
}

pub fn i3_decode<T: serde::de::DeserializeOwned>(
  socket: &mut UnixStream,
  kind: u32,
) -> io::Result<T> {
  let mut header = [0u8; 14];
  socket.read_exact(&mut header)?;
  let size = u32::from_ne_bytes(header[6..10].try_into().unwrap()) as usize;
  if &header[..6] != b"i3-ipc" || header[10..] != kind.to_ne_bytes() || size > 16 * 1024 * 1024 {
    return Err(io::Error::other("Invalid i3 reply"));
  }
  let mut bytes = vec![0; size];
  socket.read_exact(&mut bytes)?;
  Ok(serde_json::from_slice(&bytes)?)
}

pub fn i3(mode: bool) -> io::Result<String> {
  let kind = if mode { 12 } else { 4 };
  let mut socket = i3_request(kind, "")?;
  Ok(
    if mode {
      json!({"name":i3_reply(&mut socket, kind)?["name"]})
    } else {
      focus(&i3_decode(&mut socket, kind)?, None).unwrap_or_else(|| json!({"id":"","layout":""}))
    }
    .to_string(),
  )
}

#[cfg(test)]
mod tests {
  use super::*;
  #[test]
  fn partial_stats_preserve_alignment() {
    let tmp = tempfile::tempdir().unwrap();
    let root = tmp.path();
    for p in [
      "proc",
      "sys/class/drm/card1/device",
      "sys/class/drm/card0-DP-1/device",
      "sys/class/hwmon/hwmon0",
    ] {
      fs::create_dir_all(root.join(p)).unwrap();
    }
    let write = |p: &str, v: &str| fs::write(root.join(p), v).unwrap();
    write("proc/stat", "cpu 5000000000 2 3 4 5 6 7 8 99 100\ncpu0 1 2");
    write("proc/meminfo", "MemTotal: 1024 kB\nMemAvailable: 0 kB\n");
    write("proc/loadavg", "0.42 0.25 0.12");
    write("sys/class/drm/card0-DP-1/device/gpu_busy_percent", "88\n");
    write("sys/class/hwmon/hwmon0/name", "coretemp\n");
    write("sys/class/hwmon/hwmon0/temp1_input", "67375\n");
    let sample = || serde_json::from_str::<Value>(&system(root)).unwrap();
    assert_eq!(sample()["status"], "5000000035 9\n1024 0\n0.42\nabsent");
    assert_eq!(
      sample()["sensors"]["coretemp-hwmon0"]["temp1"]["temp1_input"],
      67.375
    );
    write("proc/stat", "cpu 1 2 3 4 bad 6 7 8");
    write("proc/meminfo", "");
    write("sys/class/drm/card1/device/gpu_busy_percent", "0\n");
    assert_eq!(sample()["status"], "\n\n0.42\n0");
  }
}
