//! Decorative Hyprlock commands. Never start a capture or require Quickshell.
use crate::settings::{home, load};
use qs_backend::query;
use serde_json::Value;
use std::{
  env, fs,
  io::{self, Read},
  path::{Path, PathBuf},
  process::Command,
  time::Duration,
};

// The native fallback has one monitor selector per block. An empty selector
// renders on every output, so treat it as external.
fn concealed(block: &str, policy: &Value) -> bool {
  let monitor = block
    .lines()
    .find_map(|line| line.trim().strip_prefix("monitor = "))
    .unwrap_or("");
  let built_in = ["eDP", "LVDS", "DSI"].iter().any(|prefix| {
    monitor
      .strip_prefix(prefix)
      .is_some_and(|tail| tail.bytes().all(|b| b.is_ascii_digit() || b == b'-'))
  });
  policy != "all displays"
    && !(built_in && policy.as_str().unwrap_or("built-in only") == "built-in only")
}

fn personal(block: &str) -> bool {
  [
    "lock-greeting",
    "lock-quote",
    "lock-media-art",
    "lock-notifications",
    "$USER",
  ]
  .iter()
  .any(|key| block.contains(key))
    || block
      .split_once("linux/scripts/lock-status\"")
      .is_some_and(|(_, rest)| {
        matches!(
          rest.split_whitespace().next(),
          Some("network" | "security" | "weather" | "media")
        )
      })
}

#[test]
fn native_personal_details_require_an_explicit_safe_monitor() {
  let policy = Value::from("built-in only");
  for output in ["", "HDMI-A-1", "DP-1", "eDP-external"] {
    assert!(concealed(&format!("  monitor = {output}"), &policy));
  }
  assert!(!concealed("  monitor = eDP-1", &policy));
  assert!(concealed("  monitor = eDP-1", &Value::from("never")));
  assert!(!concealed("  monitor = DP-1", &Value::from("all displays")));
  assert!(personal("text = $USER"));
  assert!(personal(
    "\"$HOME/dotfiles/linux/scripts/lock-status\" network"
  ));
  assert!(!personal(
    "\"$HOME/dotfiles/linux/scripts/lock-status\" privacy"
  ));
}

fn visible(block: &str, p: &Value) -> bool {
  for (marker, key) in [
    ("lock-greeting", "showGreeting"),
    ("lock-quote", "showQuote"),
    ("lock-battery-ring", "showBattery"),
    ("lock-media-art", "showMediaArtwork"),
  ] {
    if block.contains(marker) {
      return p[key] != false && (key != "showMediaArtwork" || p["showMedia"] != false);
    }
  }
  if let Some((_, rest)) = block.split_once("linux/scripts/lock-status\"") {
    let key = match rest.split_whitespace().next().unwrap_or_default() {
      "battery" => "showBattery",
      "network" => "showNetwork",
      "vpn" => "showVpn",
      "audio" => "showAudio",
      "dnd" => "showDnd",
      "privacy" => "showPrivacy",
      "security" => "showSecurity",
      "weather" => "showWeather",
      "media" => "showMedia",
      _ => return true,
    };
    return p[key] != false;
  }
  true
}

fn rewrite(line: &str) -> String {
  let command =
    "\"$HOME/dotfiles/linux/config/quickshell/backend/target/release/qs-backend\" session-lock";
  // Keep locale-specific GNU date formatting. Only the clock needs seconds.
  if line.trim() == "text = cmd[update:1000] date '+%A, %-d %B'" {
    return line.replace("update:1000", "update:60000");
  }
  if line.contains("hyprctl devices -j") && line.contains("cmd[update:1000]") {
    let key = if line.contains(".active_keymap") {
      "layout"
    } else if line.contains(".capsLock") {
      "locks"
    } else {
      return line.into();
    };
    return format!("  text = cmd[update:1000] {command} {key}");
  }
  if let Some((prefix, suffix)) = line.split_once("\"$HOME/dotfiles/linux/scripts/lock-") {
    if let Some((widget, tail)) = suffix.split_once('"') {
      match widget {
        "status" => return format!("{prefix}{command}{tail}"),
        "notifications" | "greeting" | "quote" | "battery-ring" | "media-art" => {
          return format!("{prefix}{command} {widget}{tail}")
        }
        _ => {}
      }
    }
  }
  line.into()
}

pub(super) fn render(native: bool) -> io::Result<()> {
  let mut template = String::new();
  io::stdin().read_to_string(&mut template)?;
  if native {
    template = super::theme::prepare(template)?;
  }
  let data = load().unwrap_or_else(|_| {
    eprintln!("Lock-screen preferences unavailable; using defaults");
    Value::Null
  });
  let p = &data["lockScreen"];
  let mut lines = template.lines().peekable();
  let mut text = String::new();
  while let Some(line) = lines.next() {
    if !matches!(line, "label {" | "image {" | "background {") {
      text.push_str(line);
      text.push('\n');
      continue;
    }
    let mut block = vec![line];
    while let Some(next) = lines.next_if(|s| {
      s.trim_start().starts_with("text = cmd[")
        || !s.contains('{') && (!s.contains('}') || *s == "}")
    }) {
      block.push(next);
      if next == "}" {
        break;
      }
    }
    if block.last() != Some(&"}") {
      text.push_str(&block.join("\n"));
      text.push('\n');
      continue;
    }
    let contents = block.join("\n");
    if line != "background {"
      && (!visible(&contents, p)
        || (native && personal(&contents) && concealed(&contents, &p["personalDetails"])))
    {
      text.push('\n');
      continue;
    }
    for item in block {
      if line == "background {" {
        if let Some((key, value)) = item.split_once(" = ") {
          let modified = match key.trim() {
            "blur_size" => Some(p["wallpaperBlur"].as_i64().unwrap_or(7).to_string()),
            "blur_passes" => Some(p["wallpaperBlurPasses"].as_i64().unwrap_or(3).to_string()),
            "brightness" => value.parse::<f64>().ok().map(|v| {
              format!(
                "{:.4}",
                v * p["wallpaperBrightness"].as_f64().unwrap_or(78.) / 78.
              )
            }),
            _ => None,
          };
          if let Some(v) = modified {
            text.push_str(&format!("{key} = {v}\n"));
            continue;
          }
        }
      }
      if native {
        text.push_str(&rewrite(item));
      } else {
        text.push_str(item);
      }
      text.push('\n');
    }
  }
  print!("{text}");
  Ok(())
}

pub(super) fn read(args: &[&str]) -> Option<String> {
  let out = query::run(Command::new(args[0]).args(&args[1..]), 2, None).ok()?;
  out
    .status
    .success()
    .then(|| String::from_utf8_lossy(&out.stdout).trim().to_owned())
}
pub(super) fn state() -> io::Result<PathBuf> {
  Ok(
    env::var_os("XDG_STATE_HOME")
      .map(PathBuf::from)
      .unwrap_or(home()?.join(".local/state"))
      .join("dotfiles"),
  )
}
fn battery_info() -> Option<String> {
  if let Some(info) = battery_properties() {
    return info;
  }
  read(&["upower", "-i", DISPLAY_DEVICE])
}

// Use the aggregate reading shown by Quickshell's UPower.displayDevice.
const DISPLAY_DEVICE: &str = "/org/freedesktop/UPower/devices/DisplayDevice";

fn battery_properties() -> Option<Option<String>> {
  use dbus::{
    arg::prop_cast,
    blocking::{stdintf::org_freedesktop_dbus::Properties, Connection},
  };
  const POWER: &str = "org.freedesktop.UPower";
  let bus = Connection::new_system().ok()?;
  let proxy = bus.with_proxy(POWER, DISPLAY_DEVICE, Duration::from_millis(500));
  let props = proxy.get_all("org.freedesktop.UPower.Device").ok()?;
  if prop_cast::<bool>(&props, "IsPresent") == Some(&false) {
    return Some(None);
  }
  let pct = *prop_cast::<f64>(&props, "Percentage")?;
  if !(0.0..=100.0).contains(&pct)
    || prop_cast::<u32>(&props, "Type") != Some(&2)
    || prop_cast::<bool>(&props, "IsPresent") != Some(&true)
    || prop_cast::<u32>(&props, "BatteryLevel").is_some_and(|v| *v > 1)
  {
    return None;
  }
  let state = match prop_cast::<u32>(&props, "State")? {
    1 | 5 => "charging",
    2 => "discharging",
    4 => "fully-charged",
    _ => "other",
  };
  let mut text = format!("state: {state}\npercentage: {}%", pct.round());
  for (key, label) in [("TimeToEmpty", "empty"), ("TimeToFull", "full")] {
    let seconds = *prop_cast::<i64>(&props, key)?;
    if seconds > 0 {
      let time = match seconds {
        1..=59 => format!("{seconds} seconds"),
        60..=3599 => format!("{:.1} minutes", seconds as f64 / 60.),
        3600..=86399 => format!("{:.1} hours", seconds as f64 / 3600.),
        _ => format!("{:.1} days", seconds as f64 / 86400.),
      };
      text.push_str(&format!("\ntime to {label}: {time}"));
    }
  }
  Some(Some(text))
}
fn battery() -> Option<String> {
  Some(battery_label(&battery_info()?))
}

fn battery_label(text: &str) -> String {
  let get = |name: &str| {
    text
      .lines()
      .find_map(|s| s.trim().strip_prefix(name).map(str::trim))
  };
  let pct = get("percentage:").unwrap_or("Battery");
  let time = get("time to empty:").or_else(|| get("time to full:"));
  match get("state:") {
    Some("charging" | "pending-charge") => format!(
      "󰂄 {pct}{}",
      time.map(|s| format!(" · full in {s}")).unwrap_or_default()
    ),
    Some("discharging") => format!(
      "󰁹 {pct}{}",
      time.map(|s| format!(" · {s} left")).unwrap_or_default()
    ),
    Some("fully-charged") => format!("󰁹 {} · full", get("percentage:").unwrap_or("100%")),
    _ => format!("󰁹 {pct}"),
  }
}

#[test]
fn pending_charge_uses_the_charging_icon_even_at_low_levels() {
  for state in ["charging", "pending-charge"] {
    assert_eq!(
      battery_label(&format!("state: {state}\npercentage: 12%")),
      "󰂄 12%"
    );
  }
  assert_eq!(
    battery_label("state: discharging\npercentage: 12%"),
    "󰁹 12%"
  );
}
pub(super) fn microphone() -> bool {
  read(&["wpctl", "inspect", "@DEFAULT_AUDIO_SOURCE@"])
    .is_some_and(|s| s.contains("node.state = \"running\""))
}
pub(super) fn camera() -> bool {
  // Hyprlock historically includes metadata nodes and camera control tools,
  // unlike the bar. Retain fuser's device matching whenever zero is uncertain.
  let devices: std::collections::BTreeMap<_, _> = fs::read_dir("/dev")
    .into_iter()
    .flatten()
    .flatten()
    .filter(|f| f.file_name().as_encoded_bytes().starts_with(b"video"))
    .map(|f| (f.path(), String::new()))
    .collect();
  !devices.is_empty()
    && !crate::webcam::uvc_idle(Path::new("/sys/class/video4linux"), &devices)
    && query::run(Command::new("fuser").args(devices.keys()), 2, None)
      .is_ok_and(|o| o.status.success())
}
fn privacy() -> String {
  let mut parts = Vec::new();
  if microphone() {
    parts.push("󰍬 Microphone active");
  }
  if camera() {
    parts.push("󰄀 Camera active");
  }
  parts.join(" ")
}
pub(super) fn hypr(name: &str) -> Option<Value> {
  qs_backend::hypr::json(name, 2).ok()
}
fn network() -> Option<String> {
  use dbus::blocking::{stdintf::org_freedesktop_dbus::Properties, Connection};
  let bus = Connection::new_system().ok()?;
  let nm = "org.freedesktop.NetworkManager";
  let timeout = Duration::from_millis(500);
  let paths: Vec<dbus::Path<'static>> = bus
    .with_proxy(nm, "/org/freedesktop/NetworkManager", timeout)
    .get(nm, "ActiveConnections")
    .ok()?;
  let Some(path) = paths.first() else {
    return Some("󰤭 Offline".into());
  };
  let fields = bus
    .with_proxy(nm, path.clone(), timeout)
    .get_all("org.freedesktop.NetworkManager.Connection.Active")
    .ok()?;
  let kind = fields.get("Type")?.0.as_str()?;
  let icon = match kind {
    "802-11-wireless" => "󰤨",
    "802-3-ethernet" => "󰈀",
    _ => "󰛳",
  };
  Some(format!("{icon} {}", fields.get("Id")?.0.as_str()?))
}
pub(super) fn local_time() -> Option<libc::tm> {
  let mut time = std::mem::MaybeUninit::uninit();
  // SAFETY: localtime_r writes one tm to the supplied buffer on success.
  unsafe {
    let now = libc::time(std::ptr::null_mut());
    if libc::localtime_r(&now, time.as_mut_ptr()).is_null() {
      return None;
    }
    Some(time.assume_init())
  }
}
pub(crate) fn quote() -> Option<String> {
  let quotes = include_str!("../../../../hypr/lock-quotes.txt");
  let day = local_time()?.tm_yday as usize + 1;
  quotes
    .lines()
    .nth(day.checked_rem(quotes.lines().count())?)
    .map(str::to_owned)
}
fn local_label(name: &str) -> Option<String> {
  if name == "quote" {
    return quote();
  }
  let time = local_time()?;
  let greeting = match time.tm_hour {
    5..=11 => "morning",
    12..=17 => "afternoon",
    18..=21 => "evening",
    _ => "night",
  };
  let user = env::var("USER")
    .ok()
    .filter(|s| !s.is_empty())
    .unwrap_or_else(|| "there".into());
  Some(format!("Good {greeting}, {user}"))
}
// Leave player selection to playerctl when multiple players are present.
// Read both fields from one snapshot and never activate a stopped player.
fn media_property(art: bool) -> Option<String> {
  use dbus::{
    arg::{prop_cast, PropMap},
    blocking::{BlockingSender, Connection},
  };
  let bus = Connection::new_session().ok()?;
  let timeout = Duration::from_millis(350);
  let (names,): (Vec<String>,) = bus
    .with_proxy("org.freedesktop.DBus", "/org/freedesktop/DBus", timeout)
    .method_call("org.freedesktop.DBus", "ListNames", ())
    .ok()?;
  let mut players = names
    .iter()
    .filter(|name| name.starts_with("org.mpris.MediaPlayer2."));
  let player = players.next()?;
  if players.next().is_some() {
    return None;
  }
  let mut request = dbus::Message::new_method_call(
    player.as_str(),
    "/org/mpris/MediaPlayer2",
    "org.freedesktop.DBus.Properties",
    "GetAll",
  )
  .ok()?
  .append1("org.mpris.MediaPlayer2.Player");
  request.set_auto_start(false);
  let props: PropMap = bus
    .send_with_reply_and_block(request, timeout)
    .ok()?
    .read1()
    .ok()?;
  if !*prop_cast::<bool>(&props, "CanPlay")? {
    return None;
  }
  let metadata = prop_cast::<PropMap>(&props, "Metadata")?;
  if art {
    return Some(
      prop_cast::<String>(metadata, "mpris:artUrl")?
        .trim()
        .to_owned(),
    );
  }
  let status = prop_cast::<String>(&props, "PlaybackStatus")?;
  let title = prop_cast::<String>(metadata, "xesam:title")?;
  let artist = match metadata.get("xesam:artist") {
    None => String::new(),
    Some(_) => prop_cast::<Vec<String>>(metadata, "xesam:artist")?.join(", "),
  };
  Some(
    format!("{status}\u{1f}{title}\u{1f}{artist}")
      .trim()
      .to_owned(),
  )
}

fn status_text(name: &str) -> Option<String> {
  Some(match name {
    "greeting" | "quote" => return local_label(name),
    "battery" => return battery(),
    "privacy" => privacy(),
    "network" => {
      if let Some(label) = network() {
        return Some(label);
      }
      let raw = read(&[
        "nmcli",
        "-t",
        "-f",
        "NAME,TYPE",
        "connection",
        "show",
        "--active",
      ])?;
      if raw.is_empty() {
        return Some("󰤭 Offline".into());
      }
      let (network, kind) = raw.lines().next()?.rsplit_once(':')?;
      let icon = match kind {
        "wifi" => "󰤨",
        "ethernet" => "󰈀",
        _ => "󰛳",
      };
      format!("{icon} {network}")
    }
    "vpn" | "active-vpn" => if read(&["nordvpn", "status"])?
      .lines()
      .any(|s| s.starts_with("Status: Connected"))
    {
      "󰦝 VPN connected"
    } else if name == "active-vpn" {
      return None;
    } else {
      "󰦞 VPN off"
    }
    .into(),
    "audio" => {
      let v = read(&["wpctl", "get-volume", "@DEFAULT_AUDIO_SINK@"])?;
      if v.contains("[MUTED]") {
        "󰝟 Muted".into()
      } else {
        format!(
          "󰕾 {}%",
          (v.split_whitespace().nth(1)?.parse::<f64>().ok()? * 100.) as i32
        )
      }
    }
    "dnd" => fs::read_to_string(state().ok()?.join("notifications.conf"))
      .ok()?
      .lines()
      .any(|s| s == "doNotDisturb=true")
      .then_some("󰂛 Do Not Disturb · notifications muted")?
      .into(),
    "security" => {
      let raw = read(&["faillock", "--user", &env::var("USER").ok()?])?;
      let mut records = raw.lines().filter(|s| {
        s.split_whitespace()
          .next()
          .is_some_and(|d| chrono::NaiveDate::parse_from_str(d, "%Y-%m-%d").is_ok())
      });
      let last = records
        .next()?
        .split_whitespace()
        .take(2)
        .collect::<Vec<_>>()
        .join(" ");
      let n = 1 + records.count();
      format!(
        "󰌁 {n} failed unlock{} · last {last}",
        if n == 1 { "" } else { "s" }
      )
    }
    "weather" => {
      let dir = env::var_os("XDG_CACHE_HOME")
        .map(PathBuf::from)
        .unwrap_or(home().ok()?.join(".cache"))
        .join("weather");
      let current: Value =
        serde_json::from_slice(&fs::read(dir.join("current.json")).ok()?).ok()?;
      let units: Value =
        serde_json::from_slice(&fs::read(dir.join("preferences")).unwrap_or_default())
          .unwrap_or_default();
      let unit = if units[2] == "imperial" { "F" } else { "C" };
      format!(
        "󰖐 {:.0}°{unit} · {}",
        current["main"]["temp"].as_f64()?,
        current["weather"][0]["description"].as_str()?
      )
    }
    "media" | "playing" => {
      let raw = media_property(false).or_else(|| {
        read(&[
          "playerctl",
          "metadata",
          "--format",
          "{{status}}\u{1f}{{title}}\u{1f}{{artist}}",
        ])
      })?;
      let mut fields = raw.splitn(3, '\u{1f}');
      let state = fields.next()?;
      if name == "playing" && state != "Playing" {
        return None;
      }
      let icon = if state == "Paused" { "󰏤" } else { "󰎆" };
      let title = fields.next()?.trim();
      if title.is_empty() {
        return None;
      }
      let artist = fields
        .next()
        .filter(|s| !s.is_empty())
        .map(|s| format!(" · {s}"))
        .unwrap_or_default();
      format!("{icon} {title}{artist}")
    }
    "layout" | "locks" => {
      let devices = hypr("devices")?;
      let keyboard = devices["keyboards"]
        .as_array()?
        .iter()
        .find(|k| k["main"] == true)?;
      if name == "layout" {
        keyboard["active_keymap"].as_str()?.to_owned()
      } else {
        [("capsLock", "Caps Lock"), ("numLock", "Num Lock")]
          .into_iter()
          .filter_map(|(k, s)| (keyboard[k] == true).then_some(s))
          .collect::<Vec<_>>()
          .join(" · ")
      }
    }
    _ => return None,
  })
}
pub(super) fn playback(action: &str) -> io::Result<()> {
  if load()?["lockScreen"]["allowMediaKeys"] == true {
    query::run(Command::new("/usr/bin/playerctl").arg(action), 2, None)?;
  }
  Ok(())
}

// Keep the renderer independent of desktop services and never pass it
// notification bodies, markup, or arbitrary image URLs.
pub(super) fn snapshot(alerts_only: bool) -> io::Result<()> {
  let prefs = load()?;
  let mut result = serde_json::json!({});
  let private = prefs["lockScreen"]["personalDetails"] == "never";
  for key in [
    "showClock",
    "clockSize",
    "clockPosition",
    "statusPosition",
    "showDate",
    "showInstructions",
    "showFingerprintHint",
  ] {
    result[key] = prefs["lockScreen"][key].clone();
  }
  for (name, key) in [
    ("greeting", "showGreeting"),
    ("quote", "showQuote"),
    ("weather", "showWeather"),
    ("battery", "showBattery"),
    ("network", "showNetwork"),
    ("vpn", "showVpn"),
    ("audio", "showAudio"),
    ("security", "showSecurity"),
    ("dnd", "showDnd"),
    ("media", "showMedia"),
  ] {
    if (alerts_only && name != "dnd")
      || prefs["lockScreen"][key] != true
      || (private
        && matches!(
          name,
          "greeting" | "quote" | "weather" | "network" | "security" | "media"
        ))
    {
      continue;
    }
    let reading = match name {
      "media" => "playing",
      "vpn" => "active-vpn",
      _ => name,
    };
    if let Some(text) = status_text(reading) {
      let text = if name == "security" {
        text.replace("failed unlock", "failed login")
      } else {
        text
      };
      let label: String = text.chars().filter(|c| !c.is_control()).take(160).collect();
      result[name] = Value::String(label);
    }
  }
  let policy = prefs["notifications"]["lockScreenPrivacy"]
    .as_str()
    .unwrap_or("hide");
  let count = prefs["lockScreen"]["showNotificationCount"] == true;
  let previews = !private && prefs["lockScreen"]["showNotificationPreviews"] == true;
  if (count || previews) && matches!(policy, "show" | "redact") {
    if let Ok(conf) = fs::read_to_string(state()?.join("notifications.conf")) {
      if count {
        if let Some(label) = super::notifications::summary(&conf, policy) {
          result["notifications"] = Value::String(label);
        }
      }
      if previews {
        result["previews"] = serde_json::json!(super::notifications::previews(&conf, policy));
      }
    }
  }
  if !alerts_only && result["media"].is_string() {
    result["mediaKeys"] = prefs["lockScreen"]["allowMediaKeys"].clone();
    if prefs["lockScreen"]["showMediaArtwork"] == true {
      let dir = env::var_os("XDG_CACHE_HOME")
        .map(PathBuf::from)
        .unwrap_or(home()?.join(".cache"))
        .join("dotfiles");
      if let Ok(path) = fs::create_dir_all(&dir).and_then(|_| art(&dir, true)) {
        if let Ok(modified) = path.metadata().and_then(|m| m.modified()) {
          result["art"] = serde_json::json!(path);
          result["artRevision"] = Value::String(format!("{modified:?}"));
        }
      }
    }
  }
  println!("{result}");
  Ok(())
}

pub(super) fn status(name: &str) -> io::Result<()> {
  if matches!(name, "battery-ring" | "media-art") {
    let dir = env::var_os("XDG_CACHE_HOME")
      .map(PathBuf::from)
      .unwrap_or(home()?.join(".cache"))
      .join("dotfiles");
    fs::create_dir_all(&dir)?;
    let path = if name == "battery-ring" {
      ring(&dir)?
    } else {
      art(&dir, false)?
    };
    println!("{}", path.display());
    return Ok(());
  }
  if !matches!(
    name,
    "battery"
      | "quote"
      | "greeting"
      | "privacy"
      | "network"
      | "vpn"
      | "audio"
      | "dnd"
      | "media"
      | "security"
      | "weather"
      | "layout"
      | "locks"
  ) {
    return Err(io::Error::other("Unknown lock widget"));
  }
  if let Some(text) = status_text(name) {
    println!("{text}");
  }
  Ok(())
}

fn ring(dir: &Path) -> io::Result<PathBuf> {
  let path = dir.join("lock-battery-ring.svg");
  let info = battery_info().unwrap_or_default();
  let value = |key: &str| {
    info
      .lines()
      .find_map(|s| s.trim().strip_prefix(key).map(str::trim))
  };
  let svg = if let Some(pct) =
    value("percentage:").and_then(|s| s.trim_end_matches('%').parse::<u32>().ok())
  {
    let pct = pct.min(100);
    let (color, label) = if matches!(value("state:"), Some("charging" | "pending-charge")) {
      ("#8CAED8", "charging")
    } else if pct < 20 {
      ("#F0C674", "battery")
    } else {
      ("#8CAED8", "battery")
    };
    let dash = pct as f64 * 326.73 / 100.;
    format!(
      r##"<svg xmlns="http://www.w3.org/2000/svg" width="144" height="144" viewBox="0 0 144 144">
  <circle cx="72" cy="72" r="52" fill="#2B303A" fill-opacity=".88" stroke="#33404D" stroke-width="8"/>
  <circle cx="72" cy="72" r="52" fill="none" stroke="{color}" stroke-width="8" stroke-linecap="round" stroke-dasharray="{dash:.2} 326.73" transform="rotate(-90 72 72)"/>
  <text x="72" y="78" text-anchor="middle" fill="#F8F9FB" font-family="Hack Nerd Font Mono, monospace" font-size="24">{pct}%</text>
  <text x="72" y="98" text-anchor="middle" fill="#B7BEC9" font-family="Hack Nerd Font Mono, monospace" font-size="11">{label}</text>
</svg>
"##
    )
  } else {
    r#"<svg xmlns="http://www.w3.org/2000/svg" width="1" height="1"/>"#.into()
  };
  if !fs::read_to_string(&path).is_ok_and(|s| s == svg) {
    qs_backend::atomic(&path, &svg)?;
  }
  Ok(path)
}
fn art(dir: &Path, require_current: bool) -> io::Result<PathBuf> {
  use std::os::unix::fs::MetadataExt;
  let path = dir.join("lock-media-art.png");
  let stamp = dir.join("lock-media-art.source");
  let source = media_property(true)
    .or_else(|| read(&["playerctl", "metadata", "mpris:artUrl"]))
    .and_then(|s| crate::settings::local_file(&s).ok())
    .filter(|p| p.is_file());
  let mut cmd = Command::new("magick");
  let key = if let Some(source) = source {
    let m = source.metadata()?;
    let key = format!(
      "{}:{}:{}:{}:{}",
      m.dev(),
      m.ino(),
      m.len(),
      m.mtime(),
      m.mtime_nsec()
    );
    if path.is_file() && fs::read_to_string(&stamp).is_ok_and(|s| s == key) {
      return Ok(path);
    }
    cmd.arg(format!("{}[0]", source.display())).args([
      "-resize", "144x144^", "-gravity", "center", "-extent", "144x144",
    ]);
    key
  } else {
    if require_current {
      return Err(io::ErrorKind::NotFound.into());
    }
    if path.is_file() {
      return Ok(path);
    }
    cmd.args(["-size", "1x1", "xc:none"]);
    String::new()
  };
  let tmp = tempfile::NamedTempFile::new_in(dir)?;
  cmd.arg(format!("PNG32:{}", tmp.path().display()));
  if !query::run(&mut cmd, 3, None)?.status.success() || tmp.as_file().metadata()?.len() == 0 {
    return Err(io::Error::other("Could not render media artwork"));
  }
  tmp.persist(&path).map_err(|e| e.error)?;
  qs_backend::atomic(&stamp, &key)?;
  Ok(path)
}
