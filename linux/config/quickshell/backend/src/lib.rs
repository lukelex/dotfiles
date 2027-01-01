pub mod clipboard;
pub mod desktop;
pub mod fingerprints;
pub mod gamepads;
pub mod greeter;
pub mod hypr;
pub mod i3;
pub mod network_agent;
pub mod notify;
pub mod opencode;
pub mod picker;
pub mod portal;
pub mod power_panel;
pub mod power_profiles;
pub mod query;
pub mod randr;
pub mod settings;
pub mod systemd;
pub mod timedated;
pub fn dayridge() -> io::Result<std::process::Command> {
  dayridge_command("dayridge")
}

pub fn wallpaper_command(args: &[std::ffi::OsString]) -> io::Result<std::process::Command> {
  // v0.3.0 claims all `thumbnails` requests, including the desktop photo protocol.
  let mut cmd = match args {
    // Dayridge v0.3.0 exposes the scene rule and rotation mode separately.
    [op, folder, scene, flags @ ..] if op == "applyDaylight" => {
      let scene = scene.to_str().ok_or_else(|| io::Error::other("Invalid scene"))?;
      let rule = serde_json::to_string(&("daylight", scene))?;
      let saved = query::run(
        dayridge()?.arg("rule").arg(folder).arg(rule).arg("--summary"),
        10,
        None,
      )?;
      if !saved.status.success() {
        return Err(io::Error::other(String::from_utf8_lossy(&saved.stderr).trim().to_owned()));
      }
      let mut mode = dayridge()?;
      mode.arg("mode").arg(folder).arg("daylight").args(flags);
      return Ok(mode);
    }
    [op, folder, ..] if op == "thumbnails" && folder != "--json" => {
      dayridge_command("dayridge-photos")?
    }
    _ => dayridge()?,
  };
  cmd.args(args);
  Ok(cmd)
}

fn dayridge_command(binary: &str) -> io::Result<std::process::Command> {
  let mut cmd = std::process::Command::new(settings::home()?.join(".local/bin").join(binary));
  cmd.env("DAYRIDGE_CONFIG", settings::file()?);
  Ok(cmd)
}
pub mod x11_screen;
pub mod xsecurelock;

/// Keep one idle system connection for short, read-only requests. Take it
/// out of the slot before doing I/O: unrelated requests never wait on it.
/// Signal subscribers and service jobs must own their own message queues.
pub fn system_read<T>(
  read: impl FnOnce(&dbus::blocking::Connection) -> T,
) -> Result<T, dbus::Error> {
  use dbus::blocking::Connection;
  use std::{sync::Mutex, time::Duration};
  static IDLE: Mutex<Option<Connection>> = Mutex::new(None);
  let cached = IDLE.lock().unwrap().take();
  let bus = match cached {
    Some(bus) if bus.channel().read_write(Some(Duration::ZERO)).is_ok() => bus,
    _ => Connection::new_system()?,
  };
  let result = read(&bus);
  if bus.channel().is_connected() {
    *IDLE.lock().unwrap() = Some(bus);
  }
  Ok(result)
}

use std::{
  fs,
  io::{self, Write},
  os::unix::fs::PermissionsExt,
  path::Path,
};

/// Same-directory atomic replacement, shared with the Python settings tools.
pub fn atomic(path: &Path, contents: &str) -> io::Result<()> {
  let dir = path
    .parent()
    .ok_or_else(|| io::Error::other("Missing settings directory"))?;
  fs::create_dir_all(dir)?;
  let mut tmp = tempfile::NamedTempFile::new_in(dir)?;
  tmp.write_all(contents.as_bytes())?;
  tmp
    .as_file()
    .set_permissions(fs::Permissions::from_mode(0o644))?;
  tmp.as_file().sync_all()?;
  tmp.persist(path).map_err(|e| e.error)?;
  Ok(())
}
