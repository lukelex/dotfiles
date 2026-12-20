//! Prepare the optional Hyprlock backdrop, palette and enrolled-reader block.
//! The launcher bounds the whole pipeline and owns the minimal fallback.
use super::widgets::{local_time, state};
use crate::settings::home;
use qs_backend::query;
use serde_json::Value;
use std::{
  env, fs, io,
  process::Command,
  time::{Duration, Instant},
};

const FINGERPRINT: &str = "auth {
  fingerprint {
    enabled = true
    ready_message = Touch fingerprint sensor to unlock
    present_message = Scanning fingerprint...
    retry_delay = 250
  }
}
";

pub(super) fn prepare(mut template: String) -> io::Result<String> {
  let end = Instant::now() + Duration::from_millis(1400);
  let read = |cmd: &mut Command| {
    let output = query::run_until(cmd, end, None).ok()?;
    output
      .status
      .success()
      .then(|| String::from_utf8_lossy(&output.stdout).into_owned())
  };
  let monitors = read(Command::new("hyprctl").args(["monitors", "-j"]))
    .and_then(|s| serde_json::from_str::<Vec<Value>>(&s).ok())
    .unwrap_or_default();
  let primary = monitors
    .iter()
    .find(|m| m["focused"] == true)
    .unwrap_or(&Value::Null);
  let name = primary["name"]
    .as_str()
    .filter(|s| {
      s.bytes()
        .all(|b| b.is_ascii_alphanumeric() || b"_.:-".contains(&b))
    })
    .unwrap_or("");
  let portrait =
    primary["height"].as_u64().unwrap_or(1080) > primary["width"].as_u64().unwrap_or(1920);
  let wallpaper = home()?.join("wallpaper.png");
  let bright = wallpaper.is_file()
    && read(Command::new("magick").arg(wallpaper).args([
      "-resize",
      "1x1",
      "-colorspace",
      "Gray",
      "-format",
      "%[fx:mean]",
      "info:",
    ]))
    .and_then(|s| s.trim().parse::<f64>().ok())
    .is_some_and(|mean| mean > 0.65);
  let enrolled = env::var_os("USER")
    .and_then(|user| read(Command::new("fprintd-list").arg(user)))
    .is_some_and(|s| {
      (s.contains("Device at") || s.contains("Using device"))
        && s.lines().any(|line| {
          line
            .trim_start()
            .strip_prefix('-')
            .and_then(|s| s.trim_start().strip_prefix('#'))
            .is_some_and(|s| s.starts_with(|c: char| c.is_ascii_digit()))
        })
    });
  let light = fs::read_to_string(state()?.join("color-scheme")).is_ok_and(|s| s.trim() == "light");
  let tint = match (light, local_time().map(|t| t.tm_hour)) {
    (false, Some(0..=5)) => "rgba(20, 29, 43, 0.84)",
    (false, Some(18..=23)) => "rgba(52, 39, 43, 0.82)",
    (true, Some(0..=5)) => "rgba(220, 229, 242, 0.84)",
    (true, Some(18..=23)) => "rgba(242, 229, 232, 0.82)",
    (true, _) => "rgba(232, 235, 239, 0.78)",
    _ => "rgba(43, 48, 58, 0.78)",
  };
  template = template.replace("rgba(43, 48, 58, 0.78)", tint);
  if light {
    for (from, to) in [
      ("rgba(248, 249, 251,", "rgba(32, 36, 42,"),
      ("rgba(183, 190, 201,", "rgba(89, 97, 109,"),
      ("rgba(43, 48, 58,", "rgba(232, 235, 239,"),
      ("rgba(51, 64, 77,", "rgba(215, 220, 227,"),
      ("rgb(62, 89, 120)", "rgb(201, 225, 247)"),
      ("rgb(140, 174, 216)", "rgb(92, 148, 200)"),
    ] {
      template = template.replace(from, to);
    }
  }
  Ok(
    template
      .replace(
        "# @FINGERPRINT_AUTH@\n",
        if enrolled { FINGERPRINT } else { "" },
      )
      .replace("@PRIMARY_MONITOR@", name)
      .replace("@SIDE_MARGIN@", if portrait { "24" } else { "36" })
      .replace("@NOTIFICATION_SIZE@", if portrait { "440" } else { "600" })
      .replace(
        "@NOTIFICATION_OFFSET@",
        if portrait { "-16" } else { "-32" },
      )
      .replace("@LOCK_BRIGHTNESS@", if bright { "0.58" } else { "0.78" }),
  )
}
