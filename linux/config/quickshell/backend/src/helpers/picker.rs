//! XDPH owns the selection handles. Only relay an offered source, and
//! never open a second chooser when the application cancelled its request.
use rustix::{
  event::{poll, PollFd, PollFlags},
  process::{kill_process_group, pidfd_open, Pid, PidfdFlags, Signal},
};
use std::{
  env,
  io::{self, Read},
  os::unix::process::CommandExt,
  process::{Command, Stdio},
  time::Duration,
};

use qs_backend::portal::{screens, windows};

fn chooser() -> io::Result<Command> {
  Ok(Command::new(
    env::current_exe()?.with_file_name("qs-picker"),
  ))
}

pub fn dialog() -> io::Result<()> {
  Err(chooser()?.arg("--picker").exec())
}

pub fn check() -> io::Result<()> {
  Err(chooser()?.arg("--check").exec())
}

fn allowed(response: &str, window_list: &str, output_list: &str) -> bool {
  if response.chars().any(char::is_control) {
    return false;
  }
  if let Some(id) = response.strip_prefix("[SELECTION]r/window:") {
    return windows(window_list).iter().any(|w| w.id == id);
  }
  if let Some(name) = response.strip_prefix("[SELECTION]r/screen:") {
    return screens(output_list).contains(&name);
  }
  false
}

pub fn supervise() -> io::Result<()> {
  let cancel = crate::server::shutdown_pipe()?;
  let mut child = Command::new(env::current_exe()?)
    .args(["helper", "share-picker", "--picker"])
    .process_group(0)
    .stdout(Stdio::piped())
    .spawn()?;
  let pid = Pid::from_raw(child.id() as i32).unwrap();
  let mut output = child.stdout.take().unwrap();
  let mut response = Vec::new();
  let mut wait = || -> io::Result<bool> {
    let fd = pidfd_open(pid, PidfdFlags::empty())?;
    let mut done = false;
    loop {
      let mut fds = [
        PollFd::new(&cancel, PollFlags::IN),
        PollFd::new(&fd, PollFlags::IN),
        PollFd::new(&output, PollFlags::IN),
      ];
      let count = if done { 2 } else { 3 };
      match poll(&mut fds[..count], None) {
        Err(rustix::io::Errno::INTR) => continue,
        result => result?,
      };
      if !fds[0].revents().is_empty() {
        let _ = kill_process_group(pid, Signal::TERM);
        if poll(
          &mut [PollFd::new(&fd, PollFlags::IN)],
          Some(&Duration::from_millis(200).try_into().unwrap()),
        )? == 0
        {
          let _ = kill_process_group(pid, Signal::KILL);
        }
        return Ok(false);
      }
      if !fds[1].revents().is_empty() && (done || fds[2].revents().is_empty()) {
        return Ok(true);
      }
      let mut buf = [0; 4096];
      let n = output.read(&mut buf)?;
      done = n == 0;
      if response.len() + n > 65536 {
        return Err(io::Error::other("Oversized portal response"));
      }
      response.extend_from_slice(&buf[..n]);
    }
  };
  let result = wait();
  // Reap outstanding grim processes even if GTK crashed.
  let _ = kill_process_group(pid, Signal::KILL);
  let status = child.wait()?;
  if matches!(result, Ok(false)) {
    return Ok(());
  }
  let response = String::from_utf8_lossy(&response);
  let text = response.trim();
  if status.success() && result.is_ok() {
    if text.is_empty() {
      return Ok(());
    }
    if allowed(
      text,
      &env::var("XDPH_WINDOW_SHARING_LIST").unwrap_or_default(),
      &env::var("XDPH_OUTPUT_SHARING_LIST").unwrap_or_default(),
    ) {
      println!("{text}");
      return Ok(());
    }
  }
  eprintln!(r#"{{"component": "share-picker", "event": "fallback", "reason": "picker-failed"}}"#);
  Err(
    Command::new("hyprland-share-picker")
      .arg("--allow-token")
      .exec(),
  )
}

#[test]
fn check_handles_and_byte_lengths() {
  let windows = "123[HC>]app[HT>]title[HE>]456[HA>]";
  assert!(allowed("[SELECTION]r/window:123", windows, ""));
  assert!(!allowed("[SELECTION]r/window:456", windows, ""));
  assert!(!allowed("debug\n[SELECTION]r/window:123", windows, ""));
  assert!(allowed(
    "[SELECTION]r/screen:écran",
    "",
    "6:écran:-1920:-100:1920:1080;"
  ));
  assert!(screens("5:écran:-1920:-100:1920:1080;").is_empty());
  assert!(screens("4:DP-1:0:0:1920").is_empty());
}
