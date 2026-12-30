//! Desktop commands that remain usable across shell restarts.
mod actions;
mod ambient;
mod controls;
mod events;
mod launch;
mod night;
mod picker;
mod reviews;
mod usb;
mod windows;

use crate::settings::home;
use qs_backend::query;
use std::{ffi::OsString, io, os::unix::net::UnixStream, process::Command};

fn notify(mut notice: qs_backend::notify::Notice, icon: &str, tag: &str) -> io::Result<()> {
  notice.icon = home()?
    .join("dotfiles/linux/config/lucide/svg")
    .join(format!("{icon}.svg"))
    .to_string_lossy()
    .into_owned();
  notice.tag(tag);
  notice.send(5).map(|_| ())
}

fn checked(cmd: &mut Command, seconds: u64) -> io::Result<String> {
  checked_until_closed(cmd, seconds, None)
}

fn checked_until_closed(
  cmd: &mut Command,
  seconds: u64,
  stop: Option<&UnixStream>,
) -> io::Result<String> {
  let out = query::run(cmd, seconds, stop)?;
  if !out.status.success() {
    return Err(io::Error::other(format!(
      "{:?}: {}",
      cmd.get_program(),
      String::from_utf8_lossy(&out.stderr).trim()
    )));
  }
  Ok(String::from_utf8_lossy(&out.stdout).trim().to_owned())
}

const ACPI: &str = "/sys/firmware/acpi";

pub fn action(args: &[&str], stop: &UnixStream) -> io::Result<String> {
  match args {
    ["battery", rest @ ..] => crate::battery::action(rest, Some(stop))?,
    ["helper", "performance-profile", "next"] => {
      return controls::profile(std::path::Path::new(ACPI), &["next"])
    }
    ["helper", "open-effects", state @ ("--on" | "--off")] => actions::effects(*state == "--on")?,
    ["helper", "nightmode", "toggle"] => night::control("toggle", Some(stop))?,
    ["helper", "keep-awake", op, seconds] => actions::keep_awake(op, seconds, Some(stop))?,
    ["helper", "focus", kind, class] => windows::focus(kind, class)?,
    _ => return Err(io::Error::other("Invalid desktop action")),
  }
  Ok(String::new())
}

pub fn run(args: &[OsString]) -> io::Result<()> {
  let words = args
    .iter()
    .map(|a| {
      a.to_str()
        .ok_or_else(|| io::Error::other("Invalid argument"))
    })
    .collect::<io::Result<Vec<_>>>()?;
  match words.as_slice() {
    ["notify", app, icon, urgency, expiry, seconds, title, body, actions @ ..]
      if actions.len() % 2 == 0 =>
    {
      let mut notice = qs_backend::notify::Notice::new(app, title);
      notice.icon = icon.to_string();
      notice.body = body;
      notice.actions = actions;
      notice.expiry = expiry.parse().map_err(io::Error::other)?;
      notice.hint(
        "urgency",
        match *urgency {
          "low" => 0u8,
          "normal" => 1,
          "critical" => 2,
          _ => return Err(io::Error::other("Invalid urgency")),
        },
      );
      let seconds: u32 = seconds.parse().map_err(io::Error::other)?;
      if let Some(key) = notice.send(seconds.into())? {
        println!("{key}");
      }
      Ok(())
    }
    ["exit", op] => launch::session(op),
    ["settings", args @ ..] => launch::settings(args),
    ["fuzzel", args @ ..] => launch::fuzzel(args),
    ["share-picker"] => picker::supervise(),
    ["share-picker", "--picker"] => picker::dialog(),
    ["share-picker", "--check"] => picker::check(),
    ["usb-notify"] => usb::watch(),
    ["bluetooth-notify"] => events::bluetooth(),
    ["battery-policy"] => events::battery(),
    ["i3-workspaces"] => events::workspaces(),
    ["audio", args @ ..] => controls::audio(args),
    ["backlight", args @ ..] => controls::panel(args),
    ["keeb-backlight", args @ ..] => {
      controls::keyboard(std::path::Path::new("/sys/class/leds"), args)
    }
    ["monitors", "brightness" | "display", args @ ..] => controls::monitors(args),
    ["performance-profile", args @ ..] => {
      print!("{}", controls::profile(std::path::Path::new(ACPI), args)?);
      Ok(())
    }
    ["autobright", op] => ambient::run(op),
    ["music", op] => actions::music(op),
    ["vpn", args @ ..] => actions::vpn(args),
    ["open-effects", state @ ("--on" | "--off")] => actions::effects(*state == "--on"),
    ["wifi", adapter] => actions::wifi(adapter),
    ["wifi-link", adapter] => crate::wifi::link(adapter),
    ["icon", name] => actions::icon(name),
    ["keep-awake", op, seconds] => actions::keep_awake(op, seconds, None),
    ["kmonad"] => actions::kmonad(),
    ["i3-scratchpad-toggle"] => windows::scratchpad(),
    ["hypr-cycle-layout"] => windows::layout(),
    ["hypr-dpms", state @ ("on" | "off")] => {
      if *state == "on" {
        if let Some(runtime) = std::env::var_os("XDG_RUNTIME_DIR") {
          let path = std::path::PathBuf::from(runtime).join("qs-lock-osd/wayland");
          if path.is_absolute() && path.is_file() {
            let _ = qs_backend::atomic(&path, r#"{"wake":true}"#);
          }
        }
      }
      qs_backend::hypr::command(&format!("dispatch hl.dsp.dpms({})", *state == "on"), 3)
    }
    ["hypr-focus-mode-toggle"] => windows::opposite(),
    ["focus", kind, class] => windows::focus(kind, class),
    ["screenshot", args @ ..] => windows::screenshot(args),
    ["nightmode", "get"] => {
      println!("{}", night::active(None)?);
      Ok(())
    }
    ["nightmode", action] => night::control(action, None),
    ["night-mode-sunset"] => night::offer(),
    ["github-review-notify"] => reviews::check(),
    _ => Err(io::Error::other("Invalid desktop command")),
  }
}
