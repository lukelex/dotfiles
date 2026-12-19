mod bluetooth;
mod server;
mod storage;
mod webcam;
mod x11;

use std::{env, io, path::Path};

fn main() -> io::Result<()> {
  let args: Vec<_> = env::args_os().skip(1).collect();
  match args.as_slice() {
    [command] if command == "serve" => server::serve(),
    [command, rest @ ..] if command == "usb-storage" => {
      let args = rest.iter().map(|arg| {
        arg.to_str().map(str::to_owned).ok_or_else(|| io::Error::other("Invalid storage argument"))
      }).collect::<io::Result<Vec<_>>>()?;
      storage::execute(&args)
    }
    [command] if command == "bluetooth" => bluetooth::run(),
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
      "expected serve, usb-storage, bluetooth, x11-input, webcam, webcam-fixture SYSFS PROC or webcam-snapshot SYSFS PROC",
    )),
  }
}
