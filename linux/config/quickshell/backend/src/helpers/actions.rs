use super::{checked, home, query};
use dbus::{
  arg::{prop_cast, PropMap},
  blocking::{stdintf::org_freedesktop_dbus::Properties, Connection},
};
use std::{
  env, fs,
  io::{self, Write},
  os::unix::process::CommandExt,
  path::{Path, PathBuf},
  process::{self, Command},
  time::Duration,
};

fn invalid() -> io::Error {
  io::Error::other("Invalid desktop action")
}
fn executable(path: &Path) -> bool {
  path.is_file() && rustix::fs::access(path, rustix::fs::Access::EXEC_OK).is_ok()
}
pub(super) fn installed(name: &str) -> bool {
  env::split_paths(&env::var_os("PATH").unwrap_or_default()).any(|d| executable(&d.join(name)))
}

pub fn kmonad() -> io::Result<()> {
  let manager = home()?.join(".local/bin/kmonad-device-manager");
  let missing = i32::from(!installed("kmonad")) + 2 * i32::from(!executable(&manager));
  if missing != 0 {
    process::exit(80 + missing)
  }
  Err(Command::new(manager).args(["snapshot", "--json"]).exec())
}

pub fn music(op: &str) -> io::Result<()> {
  use dbus::blocking::BlockingSender;
  let method = match op {
    "toggle" => "PlayPause",
    "previous" => "Previous",
    "next" => "Next",
    "pause" => "Pause",
    "play" => "Play",
    _ => return Err(invalid()),
  };
  let mut msg = dbus::Message::new_method_call(
    "org.mpris.MediaPlayer2.playerctld",
    "/org/mpris/MediaPlayer2",
    "org.mpris.MediaPlayer2.Player",
    method,
  )
  .unwrap();
  msg.set_auto_start(false);
  let bus = Connection::new_session().map_err(io::Error::other)?;
  match bus.send_with_reply_and_block(msg, Duration::from_secs(2)) {
    Ok(_) => Ok(()),
    Err(e)
      if matches!(
        e.name(),
        Some(
          "org.freedesktop.DBus.Error.ServiceUnknown" | "org.freedesktop.DBus.Error.NameHasNoOwner"
        )
      ) =>
    {
      Err(
        Command::new("playerctl")
          .arg(if op == "toggle" { "play-pause" } else { op })
          .exec(),
      )
    }
    Err(e) => Err(io::Error::other(e)),
  }
}

pub fn vpn(args: &[&str]) -> io::Result<()> {
  let seconds = match args {
    ["installed"] => process::exit(i32::from(!installed("nordvpn"))),
    ["countries"] | ["status"] => 10,
    ["connect"] | ["disconnect"] => 45,
    ["connect", where_to]
      if where_to.starts_with(|c: char| c.is_ascii_alphabetic())
        && where_to
          .bytes()
          .all(|c| c.is_ascii_alphabetic() || b" _-".contains(&c)) =>
    {
      45
    }
    _ => return Err(invalid()),
  };
  let out = match query::run(
    Command::new("nordvpn").env("LC_ALL", "C").args(args),
    seconds,
    None,
  ) {
    Err(e) if e.kind() == io::ErrorKind::TimedOut => process::exit(124),
    other => other?,
  };
  io::stdout().write_all(&out.stdout)?;
  io::stderr().write_all(&out.stderr)?;
  process::exit(out.status.code().unwrap_or(1))
}

pub fn effects(on: bool) -> io::Result<()> {
  use dbus::blocking::BlockingSender;
  let bus = Connection::new_session().map_err(io::Error::other)?;
  let mut msg = dbus::Message::new_method_call(
    "in.co.funinkina.Daemon",
    "/in/co/funinkina/Daemon",
    "in.co.funinkina.Effects1",
    "SetBypass",
  )
  .unwrap()
  .append1(on);
  msg.set_auto_start(false);
  bus
    .send_with_reply_and_block(msg, Duration::from_secs(5))
    .map_err(io::Error::other)?;
  Ok(())
}

pub fn keep_awake(op: &str, seconds: &str) -> io::Result<()> {
  let enabled = op == "on";
  if !matches!(op, "on" | "off") || seconds.parse::<u32>().is_err() {
    return Err(invalid());
  }
  let _ = checked(
    Command::new("xautolock").arg(if enabled { "-disable" } else { "-enable" }),
    1,
  );
  if enabled {
    checked(Command::new("xset").args(["s", "off", "-dpms"]), 1)?;
  } else {
    let _ = checked(Command::new("xset").args(["s", "on", "+dpms"]), 1);
    checked(Command::new("xset").args(["dpms", seconds, "0", "0"]), 1)?;
  }
  Ok(())
}

fn children(dir: &Path) -> Vec<PathBuf> {
  let mut paths = fs::read_dir(dir)
    .into_iter()
    .flatten()
    .flatten()
    .map(|e| e.path())
    .collect::<Vec<_>>();
  paths.sort_unstable();
  paths
}
pub fn icon(name: &str) -> io::Result<()> {
  if name.is_empty() || name.contains('/') || name.chars().any(char::is_control) {
    return Err(invalid());
  }
  let lookup = |dir: PathBuf| {
    ["png", "svg", "xpm"]
      .map(|ext| dir.join(format!("{name}.{ext}")))
      .into_iter()
      .find(|p| p.is_file())
  };
  for root in [
    home()?.join(".local/share/icons"),
    "/usr/share/icons".into(),
  ] {
    let hicolor = root.join("hicolor");
    for theme in
      std::iter::once(hicolor.clone()).chain(children(&root).into_iter().filter(|p| *p != hicolor))
    {
      for size in children(&theme) {
        if let Some(path) = lookup(size.join("apps")) {
          println!("{}", path.display());
          return Ok(());
        }
      }
    }
  }
  let path = lookup("/usr/share/pixmaps".into()).ok_or_else(|| io::Error::other("Missing icon"))?;
  println!("{}", path.display());
  Ok(())
}

fn addresses(adapter: &str) -> Result<Vec<String>, dbus::Error> {
  const NM: &str = "org.freedesktop.NetworkManager";
  let bus = Connection::new_system()?;
  let proxy = |path: dbus::Path<'static>| bus.with_proxy(NM, path, Duration::from_millis(700));
  let (path,): (dbus::Path<'static>,) = proxy("/org/freedesktop/NetworkManager".into())
    .method_call(NM, "GetDeviceByIpIface", (adapter,))?;
  let device = proxy(path);
  let mut rows = vec![];
  for family in [4, 6] {
    let key = format!("Ip{family}Config");
    let path: dbus::Path<'static> = device.get("org.freedesktop.NetworkManager.Device", &key)?;
    if &*path == "/" {
      continue;
    }
    let cfg = proxy(path);
    let interface = format!("{NM}.IP{family}Config");
    let addresses: Vec<PropMap> = cfg.get(&interface, "AddressData")?;
    let gateway: String = cfg.get(&interface, "Gateway")?;
    for addr in &addresses {
      if let (Some(ip), Some(prefix)) = (
        prop_cast::<String>(addr, "address"),
        prop_cast::<u32>(addr, "prefix"),
      ) {
        rows.push(format!("IPv{family} address: {ip}/{prefix}"));
      }
    }
    if !gateway.is_empty() {
      rows.push(format!("IPv{family} gateway: {gateway}"));
    }
    if family == 4 {
      let dns: Vec<PropMap> = cfg.get(&interface, "NameserverData")?;
      for addr in &dns {
        if let Some(ip) = prop_cast::<String>(addr, "address") {
          rows.push(format!("IPv4 DNS: {ip}"));
        }
      }
    } else {
      // IP6Config exposes Nameservers as raw addresses, unlike IP4Config.
      let dns: Vec<Vec<u8>> = cfg.get(&interface, "Nameservers")?;
      for addr in dns {
        if let Ok(bytes) = <[u8; 16]>::try_from(addr) {
          rows.push(format!("IPv6 DNS: {}", std::net::Ipv6Addr::from(bytes)));
        }
      }
    }
  }
  Ok(rows)
}

pub fn wifi(adapter: &str) -> io::Result<()> {
  if adapter.is_empty() || adapter.starts_with('-') || adapter.contains('/') {
    return Err(invalid());
  }
  let mut rows = addresses(adapter).unwrap_or_else(|_| {
    let data = checked(
      Command::new("nmcli").env("LC_ALL", "C").args([
        "-t",
        "-e",
        "no",
        "-f",
        "IP4.ADDRESS,IP4.GATEWAY,IP4.DNS,IP6.ADDRESS,IP6.GATEWAY,IP6.DNS",
        "device",
        "show",
        adapter,
      ]),
      4,
    )
    .unwrap_or_default();
    data
      .lines()
      .filter_map(|s| {
        let (key, value) = s.split_once(':')?;
        if matches!(value, "" | "--") {
          return None;
        }
        let (family, key) = key.strip_prefix("IP")?.split_once('.')?;
        let kind = match key.split('[').next()? {
          "ADDRESS" => "address",
          "GATEWAY" => "gateway",
          "DNS" => "DNS",
          _ => return None,
        };
        Some(format!("IPv{family} {kind}: {value}"))
      })
      .collect()
  });
  let link = checked(Command::new("iw").args(["dev", adapter, "link"]), 4).unwrap_or_default();
  for line in link.lines().map(str::trim) {
    let words = line.split_whitespace().collect::<Vec<_>>();
    match words.as_slice() {
      ["freq:", n, ..] => rows.push(format!("Frequency: {n} MHz")),
      [dir @ ("rx" | "tx"), "bitrate:", n, unit, ..] => rows.push(format!(
        "{} link rate: {n} {unit}",
        if *dir == "rx" { "Receive" } else { "Transmit" }
      )),
      _ => (),
    }
  }
  println!("{}", serde_json::json!(rows));
  Ok(())
}
