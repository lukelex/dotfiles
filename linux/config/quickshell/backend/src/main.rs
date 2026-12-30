mod audio;
mod battery;
mod bluetooth;
mod brightness;
mod bus;
mod displays;
mod headset;
mod helpers;
mod icons;
mod idle;
mod information;
mod kmonad;
mod lock;
mod notices;
mod preferences;
mod probes;
use qs_backend::randr;
mod server;
#[path = "settings/command.rs"]
mod settings;
mod sounds;
mod speaker;
mod storage;
mod telemetry;
mod timezone;
mod traffic;
mod vpn;
mod wallpaper;
mod weather;
mod webcam;
mod wifi;
mod x11;

use std::{env, io, path::Path};

fn main() -> io::Result<()> {
  let mut argv = env::args_os();
  let program = argv.next().unwrap_or_default();
  // XDPH may supply extra arguments. Never dispatch them as backend commands.
  if matches!(
    Path::new(&program).file_name().and_then(|s| s.to_str()),
    Some("u_hypr-share-picker.py" | "share-picker.py")
  ) {
    let mut args = vec!["share-picker".into()];
    if argv.any(|arg| arg == "--check") {
      args.push("--check".into());
    }
    return helpers::run(&args);
  }
  let args: Vec<_> = argv.collect();
  match args.as_slice() {
    [command, op] if command == "shell-unit" => {
      qs_backend::systemd::shell_unit(op.to_str().unwrap_or_default())
    }
    [command, rest @ ..] if command == "x11-screen" => qs_backend::x11_screen::worker(rest),
    [command] if command == "serve" => server::serve(),
    [command] if command == "network-agent" => qs_backend::network_agent::run(),
    [command, rest @ ..] if command == "helper" => helpers::run(rest),
    [command, rest @ ..] if command == "wallpaper" => wallpaper::run(rest),
    [command, op] if command == "weather" && op == "snapshot" => weather::snapshot(false),
    [command, op, flag] if command == "weather" && op == "snapshot" && flag == "--refresh" => {
      weather::snapshot(true)
    }
    [command, rest @ ..] if command == "battery" => battery::run(rest),
    [command, rest @ ..] if command == "brightness" => brightness::run(rest),
    [command, rest @ ..] if command == "settings" => settings::run(rest),
    [command, device, channel] if command == "speaker-test" => speaker::play(device, channel),
    [command] if command == "session-info" => qs_backend::systemd::session_info(),
    [command] if command == "session-idle" => idle::run(),
    [command, op] if command == "session-idle" && (op == "start" || op == "check") => {
      idle::initialize(op == "start")
    }
    [command, rest @ ..] if command == "timezone" => timezone::run(rest),
    [command, mode] if command == "session-lock" => lock::run(mode),
    [command, mode, image] if command == "session-lock" && mode == "backdrop" => {
      lock::backdrop::render(Path::new(image))
    }
    [command, rest @ ..] if command == "autolocking" => lock::policy::run(rest),
    [command] if command == "displays" => displays::watch(false),
    [command, defer] if command == "displays" && defer == "defer" => displays::watch(true),
    [command, rest @ ..] if command == "monitors" => displays::run(rest).map_err(io::Error::other),
    [command, rest @ ..] if command == "usb-storage" => {
      let args = rest.iter().map(|arg| {
        arg.to_str().map(str::to_owned).ok_or_else(|| io::Error::other("Invalid storage argument"))
      }).collect::<io::Result<Vec<_>>>()?;
      storage::execute(&args)
    }
    [command] if command == "bluetooth" => bluetooth::run(),
    [command] if command == "describe-input" => x11::describe(),
    [command] if command == "keyboard-repeat" => {
      x11::repeat().map_err(|e| io::Error::other(e.to_string()))
    }
    [command] if command == "x11-input" => {
      x11::watch().map_err(|e| io::Error::other(e.to_string()))
    }
    [command] if command == "webcam" => {
      webcam::observe(Path::new("/sys/class/video4linux"), Path::new("/proc"))
    }
    [command, sys, proc] if command == "webcam-fixture" => {
      webcam::observe(Path::new(sys), Path::new(proc))
    }
    [command, sys, proc] if command == "webcam-snapshot" => {
      let devices = webcam::cameras(Path::new(sys))?;
      println!(
        "{}",
        serde_json::to_string(&webcam::consumers(&devices, Path::new(proc))?)?
      );
      Ok(())
    }
    _ => Err(io::Error::other(
      "expected serve, session-idle, session-lock, autolocking, displays [defer], monitors, settings, battery, brightness, wallpaper, weather, speaker-test, timezone, usb-storage, bluetooth, keyboard-repeat, x11-input, describe-input or webcam",
    )),
  }
}
