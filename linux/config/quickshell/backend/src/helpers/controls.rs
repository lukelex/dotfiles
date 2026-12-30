use super::{checked, notify};
use crate::{
  brightness::{Calls, Device, Session},
  settings,
};
use rustix::fs::{flock, FlockOperation};
use serde_json::json;
use std::{
  env, fs, io,
  path::{Path, PathBuf},
  process::{Command, Stdio},
};

fn invalid() -> io::Error {
  io::Error::other("Invalid control or value")
}
fn line(value: impl std::fmt::Display) -> io::Result<()> {
  println!("{value}");
  Ok(())
}
fn number(raw: &str) -> io::Result<i64> {
  raw.trim().parse().map_err(|_| invalid())
}
fn lock_reading(epoch: &str, label: &str, icon: &str, value: i64) -> String {
  json!({
    "epoch": epoch, "kind": label, "level": value,
    "muted": matches!(icon, "volume-x" | "mic-off")
  })
  .to_string()
}

#[test]
fn lock_levels_distinguish_zero_from_mute() {
  for (kind, icon, muted) in [
    ("Volume", "volume", false),
    ("Volume", "volume-x", true),
    ("Microphone", "mic-off", true),
    ("Brightness", "sun-dim", false),
  ] {
    let data = lock_reading("42", kind, icon, 0);
    assert_eq!(
      serde_json::from_str::<serde_json::Value>(&data).unwrap(),
      json!({"epoch": "42", "kind": kind, "level": 0, "muted": muted})
    );
  }
}

fn osd(label: &str, icon: &str, value: i64) {
  // XSecureLock key commands inherit the launch epoch. Keep the last
  // reading available across the saver-to-prompt handoff.
  if let Some(dir) = env::var_os("XDG_RUNTIME_DIR") {
    let dir = PathBuf::from(dir).join("qs-lock-osd");
    if dir.is_absolute() {
      if let Ok(epoch) = env::var("QS_LOCK_EPOCH") {
        let _ = qs_backend::atomic(&dir.join("current"), &lock_reading(&epoch, label, icon, value));
      } else if env::var_os("WAYLAND_DISPLAY").is_some() && dir.join("wayland").is_file() {
        let _ = qs_backend::atomic(&dir.join("wayland"), &lock_reading("", label, icon, value));
      }
    }
  }
  let mut notice = qs_backend::notify::Notice::new("System", label);
  notice.hint("value", value as i32);
  let _ = notify(notice, icon, "system");
}
fn detach(cmd: &mut Command) {
  let _ = cmd
    .stdin(Stdio::null())
    .stdout(Stdio::null())
    .stderr(Stdio::null())
    .spawn();
}

// wpctl resolves WirePlumber defaults (including non-PulseAudio nodes).
// Keep relative changes atomic and read both mute and level in one reply.
pub fn audio(args: &[&str]) -> io::Result<()> {
  let [kind, op, rest @ ..] = args else {
    return Err(invalid());
  };
  let mic = match *kind {
    "mic" | "microphone" => true,
    "vol" | "volume" => false,
    _ => return Err(invalid()),
  };
  let target = if mic {
    "@DEFAULT_AUDIO_SOURCE@"
  } else {
    "@DEFAULT_AUDIO_SINK@"
  };
  let wp = |args: &[&str]| checked(Command::new("wpctl").args(args).env("LC_ALL", "C"), 3);
  let read = || {
    let raw = wp(&["get-volume", target])?;
    let level = raw
      .split_whitespace()
      .nth(1)
      .and_then(|s| s.parse::<f64>().ok())
      .filter(|v| v.is_finite() && *v >= 0.)
      .ok_or_else(invalid)?;
    Ok::<_, io::Error>((
      (level * 100.).round_ties_even() as i64,
      raw.contains("MUTED"),
    ))
  };
  match (*op, rest) {
    ("get" | "icon" | "show", []) => (),
    ("default", [id]) if !mic && id.parse::<u32>().is_ok() => {
      return wp(&["set-default", id]).map(drop)
    }
    ("toggle", []) => {
      wp(&["set-mute", target, "toggle"])?;
    }
    ("inc" | "dec", []) => {
      let key = if mic { "microphoneStep" } else { "volumeStep" };
      let step = settings::load()?["audio"][key]
        .as_i64()
        .ok_or_else(invalid)?;
      if *op == "dec" {
        wp(&["set-volume", target, &format!("{step}%-")])?;
      } else if mic {
        wp(&[
          "set-volume",
          target,
          &format!("{}%", read()?.0.saturating_add(step).min(100)),
        ])?;
      } else {
        wp(&["set-volume", "-l", "1.0", target, &format!("{step}%+")])?;
      }
    }
    ("set", [raw]) => {
      let n = raw
        .parse::<f64>()
        .ok()
        .filter(|v| v.is_finite())
        .ok_or_else(invalid)?;
      wp(&["set-volume", target, &format!("{}%", n.clamp(0., 100.))])?;
    }
    _ => return Err(invalid()),
  }
  let (level, muted) = read()?;
  let (glyph, icon) = match (mic, muted, level) {
    (true, true, _) => ('\u{e119}', "mic-off"),
    (true, false, 51..) => ('\u{e724}', "mic-audio-lines"),
    (true, false, _) => ('\u{e118}', "mic-audio-lines"),
    (false, true, _) => ('\u{e1ac}', "volume-x"),
    (false, false, 51..) => ('\u{e1ab}', "volume-2"),
    (false, false, 26..) => ('\u{e1ab}', "volume-1"),
    _ => ('\u{e1aa}', "volume"),
  };
  match *op {
    "get" => println!("{level}"),
    "icon" => println!("{glyph}"),
    _ => osd(
      if mic { "Microphone" } else { "Volume" },
      icon,
      if muted { 0 } else { level },
    ),
  }
  Ok(())
}

fn lock(panel: bool, wait: bool) -> io::Result<fs::File> {
  let dir = match env::var_os("XDG_RUNTIME_DIR").filter(|v| !v.is_empty()) {
    Some(s) => PathBuf::from(s),
    None if panel => PathBuf::from("/tmp"),
    None => settings::home()?.join(".cache"),
  };
  fs::create_dir_all(&dir)?;
  let path = dir.join(if panel {
    "u_backlight.lock"
  } else {
    "u_monitors_set.lock"
  });
  let guard = fs::OpenOptions::new()
    .create(true)
    .append(true)
    .open(path)?;
  flock(
    &guard,
    if wait {
      FlockOperation::LockExclusive
    } else {
      FlockOperation::NonBlockingLockExclusive
    },
  )?;
  Ok(guard)
}
fn light(args: &[&str]) -> io::Result<String> {
  checked(Command::new("light").args(args), 2)
}
pub(super) fn current() -> io::Result<i64> {
  let session = Session::default();
  let calls = session.seconds(2);
  calls.get(&calls.panel()?).map(i64::from)
}
fn band(level: i64) -> usize {
  usize::from(level >= 34) + usize::from(level >= 67)
}
pub(super) fn set_panel(level: i64) -> io::Result<()> {
  let n = level.clamp(0, 100).to_string();
  let guard = lock(true, true)?;
  let session = Session::default();
  let calls = session.seconds(2);
  calls.set(&calls.panel()?, level.clamp(0, 100) as u32)?;
  drop(guard);
  if settings::load()?["display"]["linkBrightness"] == true {
    detach(Command::new("u_keeb-backlight").args(["set", &n, "quiet"]));
    detach(Command::new("u_monitors").args(["brightness", "set", &n, "quiet"]));
  }
  Ok(())
}
fn panel_target(value: i64, step: i64, increase: bool) -> i64 {
  let rounded = (value + step / 2) / step * step;
  (rounded + if increase { step } else { -step }).clamp(0, 100)
}

#[test]
fn panel_rounds_before_stepping() {
  for value in 0..=100 {
    let rounded = ((value as f64 / 5.).round() as i64) * 5;
    assert_eq!(panel_target(value, 5, true), (rounded + 5).min(100));
    assert_eq!(panel_target(value, 5, false), (rounded - 5).max(0));
  }
}

pub fn panel(args: &[&str]) -> io::Result<()> {
  const LED: &str = "sysfs/leds/tpacpi::kbd_backlight";
  match args {
    ["get"] => println!("{}", current()?),
    ["if"] => println!(
      "{}",
      matches!(Calls::seconds(2).panel()?, Device::Panel(id) if !id.is_empty())
        || light(&["-L"]).is_ok_and(|s| s.contains("auto"))
    ),
    ["icon"] => println!("{}", ["", "", ""][band(current()?)]),
    ["dim"] => {
      light(&["-O", "-s", LED])?;
      light(&["-S", "0", "-s", LED])?;
    }
    ["restore"] => {
      light(&["-I"])?;
      light(&["-I", "-s", LED])?;
    }
    ["link-get"] => println!("{}", settings::load()?["display"]["linkBrightness"]),
    ["link-toggle"] => {
      let old = settings::load()?["display"]["linkBrightness"] == true;
      settings::update(
        json!({"display.linkBrightness":!old}),
        Some(json!({"display.linkBrightness":old})),
      )?;
      println!("{}", !old);
    }
    ["set", raw] => set_panel(number(raw)?)?,
    ["show"] | ["inc" | "dec"] | ["inc" | "dec", "quiet"] => {
      let n = if args[0] == "show" {
        current()?
      } else {
        let session = Session::default();
        let step = settings::load()?["display"]["brightnessStep"]
          .as_i64()
          .ok_or_else(invalid)?;
        let guard = match lock(true, false) {
          Err(e) if e.kind() == io::ErrorKind::WouldBlock => return Ok(()),
          r => r?,
        };
        let device = session.seconds(2).panel()?;
        let value = i64::from(session.seconds(2).get(&device)?);
        let next = panel_target(value, step, args[0] == "inc");
        if next == value {
          return Ok(());
        }
        session.seconds(2).set(&device, next as u32)?;
        if args.len() == 1 {
          detach(
            Command::new("play")
              .arg(settings::home()?.join("dotfiles/sounds/audio-volume-change.oga")),
          );
        }
        drop(guard);
        i64::from(session.seconds(2).get(&device)?)
      };
      osd("Brightness", ["sun-dim", "sun-medium", "sun"][band(n)], n);
    }
    _ => return Err(invalid()),
  }
  Ok(())
}

pub fn keyboard(root: &Path, args: &[&str]) -> io::Result<()> {
  let mut dirs = fs::read_dir(root)?
    .flatten()
    .map(|d| d.path())
    .filter(|d| d.file_name().unwrap().to_string_lossy().contains("kbd"))
    .collect::<Vec<_>>();
  dirs.sort_by_key(|d| (d.file_name().unwrap() != "tpacpi::kbd_backlight", d.clone()));
  let dir = dirs
    .into_iter()
    .find(|d| {
      rustix::fs::access(d.join("brightness"), rustix::fs::Access::WRITE_OK).is_ok()
        && d.join("max_brightness").is_file()
    })
    .unwrap_or_else(|| root.join("tpacpi::kbd_backlight"));
  let max = number(&fs::read_to_string(dir.join("max_brightness"))?)?;
  if !(1..=65535).contains(&max) {
    return Err(invalid());
  }
  let file = dir.join("brightness");
  let cur = number(&fs::read_to_string(&file)?)?.clamp(0, max);
  let pct = |n| (n * 100 + max / 2) / max;
  let n = match args {
    ["steps"] => return line(max),
    ["stages"] => return line(json!((1..=max).collect::<Vec<_>>())),
    ["level"] => return line(cur),
    ["type"] => return line(if max <= 15 { "stepped" } else { "continuous" }),
    ["stepped"] => return line(max <= 15),
    ["continuous"] => return line(max > 15),
    ["get"] => return line(pct(cur)),
    ["icon"] => {
      return line(if cur > 0 {
        ""
      } else {
        "%{F#666666}%{F-}"
      })
    }
    ["set", raw] | ["set", raw, "quiet"] => (number(raw)?.clamp(0, 100) * max + 50) / 100,
    ["set-step", raw] | ["set-step", raw, "quiet"] => number(raw)?,
    ["inc"] => cur + 1,
    ["dec"] => cur - 1,
    ["toggle"] => {
      if cur > 0 {
        0
      } else {
        max
      }
    }
    _ => return Err(invalid()),
  }
  .clamp(0, max);
  if cur != n {
    fs::write(file, n.to_string())?;
  }
  if args[0].starts_with("set") {
    println!("{n}")
  }
  if args[0] != "set" && args.len() != 3 {
    let title = format!("{}%  ({n}/{max})", pct(n));
    let mut notice = qs_backend::notify::Notice::new("System", &title);
    notice.icon = "notification-keyboard-brightness".into();
    notice.tag("system");
    notice.hint("urgency", 0u8);
    let _ = notice.send(3);
  }
  Ok(())
}

pub fn monitors(args: &[&str]) -> io::Result<()> {
  if args == ["xrandr"] {
    if let Some(outputs) = crate::randr::query(crate::randr::Read::Screens) {
      for output in outputs {
        let primary = if output.primary { " primary" } else { "" };
        let geometry = output
          .geometry
          .map(|(w, h, x, y)| format!(" {w}x{h}{x:+}{y:+}"))
          .unwrap_or_default();
        println!("{} connected{primary}{geometry}", output.name);
      }
      return Ok(());
    }
    for line in checked(&mut Command::new("xrandr"), 4)?
      .lines()
      .filter(|s| s.split_whitespace().nth(1) == Some("connected"))
    {
      println!("{line}")
    }
    return Ok(());
  }
  let session = Session::default();
  let ids = session.seconds(5).monitors().unwrap_or_default();
  let average = || {
    let values = ids
      .iter()
      .filter_map(|device| session.seconds(3).get(device).ok())
      .collect::<Vec<_>>();
    values
      .iter()
      .map(|n| i64::from(*n))
      .sum::<i64>()
      .checked_div(values.len() as i64)
      .unwrap_or(-1)
  };
  let level = match args {
    ["if"] => return line(!ids.is_empty()),
    ["get"] => return line(average()),
    ["list"] => {
      if ids.is_empty() {
        println!("none")
      }
      for id in ids {
        if let Device::Ddc(bus, _) = id {
          println!("/dev/i2c-{bus}")
        }
      }
      return Ok(());
    }
    ["set", raw] | ["set", raw, "quiet"] => number(raw)?,
    ["reset"] => 0,
    ["inc" | "dec"] => {
      let n = average();
      if n < 0 {
        return Err(io::Error::other("Cannot read brightness"));
      }
      n + if args[0] == "inc" { 5 } else { -5 }
    }
    _ => return Err(invalid()),
  }
  .clamp(0, 100);
  let guard = lock(false, false)?;
  let mut ok = false;
  for id in ids {
    ok |= session.seconds(3).set(&id, level as u32).is_ok();
  }
  drop(guard);
  if !ok {
    return Err(io::Error::other("No display accepted brightness"));
  }
  if args.len() != 3 {
    osd("Brightness", "monitor", level)
  }
  Ok(())
}

pub fn profile(root: &Path, args: &[&str]) -> io::Result<String> {
  let file = root.join("platform_profile");
  let raw = fs::read_to_string(root.join("platform_profile_choices"))
    .unwrap_or_default()
    .replace(['[', ']'], "");
  let choices = raw.split_whitespace().collect::<Vec<_>>();
  let current = fs::read_to_string(&file).unwrap_or_default();
  let current = current.trim();
  let available = !current.is_empty() && choices.len() > 1;
  let next = match args {
    ["if"] => return Ok(format!("{available}\n")),
    ["status"] if !current.is_empty() => return Ok(format!("{available}\n{current}\n")),
    ["get"] if !current.is_empty() => {
      return Ok(current.to_owned());
    }
    ["list"] if !choices.is_empty() => return Ok(format!("{}\n", choices.join("\n"))),
    ["icon"] => {
      return Ok(
        match current {
          "low-power" => "󰌪",
          "cool" => "󰈐",
          "quiet" => "󰖁",
          "balanced" => "󰡬",
          "performance" => "󰓅",
          _ => "󰒓",
        }
        .to_owned(),
      );
    }
    ["set", name] if available && choices.contains(name) => name,
    ["next" | "prev"] if available => {
      let i = choices
        .iter()
        .position(|v| *v == current)
        .ok_or_else(invalid)?;
      let n = choices.len();
      choices[(i + if args[0] == "next" { 1 } else { n - 1 }) % n]
    }
    _ => return Err(io::Error::other("Unavailable firmware profile")),
  };
  fs::write(&file, next)?;
  Ok(fs::read_to_string(file)?.trim().to_owned())
}

#[test]
fn sysfs_steps_and_choices() {
  let tmp = tempfile::tempdir().unwrap();
  let root = tmp.path();
  let led = root.join("test::kbd_backlight");
  fs::create_dir(&led).unwrap();
  fs::write(led.join("max_brightness"), "2").unwrap();
  fs::write(led.join("brightness"), "0").unwrap();
  for (value, want) in [
    ("24", "0"),
    ("25", "1"),
    ("74", "1"),
    ("75", "2"),
    ("120", "2"),
  ] {
    keyboard(root, &["set", value]).unwrap();
    assert_eq!(fs::read_to_string(led.join("brightness")).unwrap(), want);
  }
  let file = root.join("platform_profile");
  fs::write(
    root.join("platform_profile_choices"),
    "quiet [balanced] performance",
  )
  .unwrap();
  fs::write(&file, "performance").unwrap();
  assert_eq!(profile(root, &["next"]).unwrap(), "quiet");
  assert_eq!(fs::read_to_string(&file).unwrap(), "quiet");
  profile(root, &["prev"]).unwrap();
  assert!(profile(root, &["set", "typo"]).is_err());
  assert_eq!(fs::read_to_string(file).unwrap(), "performance");
}
