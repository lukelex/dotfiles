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
use std::{ffi::OsString, io, process::Command};

fn notify(app: &str, icon: &str, tag: &str, args: &[&str]) -> io::Result<()> {
  let icon = home()?
    .join("dotfiles/linux/config/lucide/svg")
    .join(format!("{icon}.svg"));
  let mut cmd = Command::new("notify-send");
  cmd
    .args(["-a", app, "-i"])
    .arg(icon)
    .args(["-h", &format!("string:wired-tag:{tag}")])
    .args(args);
  checked(&mut cmd, 5).map(|_| ())
}

fn checked(cmd: &mut Command, seconds: u64) -> io::Result<String> {
  let out = query::run(cmd, seconds, None)?;
  if !out.status.success() {
    return Err(io::Error::other(format!(
      "{:?}: {}",
      cmd.get_program(),
      String::from_utf8_lossy(&out.stderr).trim()
    )));
  }
  Ok(String::from_utf8_lossy(&out.stdout).trim().to_owned())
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
    ["exit", op] => launch::session(op),
    ["settings", args @ ..] => launch::settings(args),
    ["fuzzel", args @ ..] => launch::fuzzel(args),
    ["clipboard", "wayland"] => launch::clipboard(),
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
      controls::profile(std::path::Path::new("/sys/firmware/acpi"), args)
    }
    ["autobright", op] => ambient::run(op),
    ["music", op] => actions::music(op),
    ["vpn", args @ ..] => actions::vpn(args),
    ["open-effects", state @ ("--on" | "--off")] => actions::effects(*state == "--on"),
    ["wifi", adapter] => actions::wifi(adapter),
    ["icon", name] => actions::icon(name),
    ["keep-awake", op, seconds] => actions::keep_awake(op, seconds),
    ["kmonad"] => actions::kmonad(),
    ["i3-scratchpad-toggle"] => windows::scratchpad(),
    ["hypr-cycle-layout"] => windows::layout(),
    ["hypr-focus-mode-toggle"] => windows::opposite(),
    ["focus", kind, class] => windows::focus(kind, class),
    ["screenshot", args @ ..] => windows::screenshot(args),
    ["nightmode", action] => night::control(action),
    ["night-mode-sunset"] => night::offer(),
    ["github-review-notify"] => reviews::check(),
    _ => Err(io::Error::other("Invalid desktop command")),
  }
}
