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

fn offered_window(mut list: &str, id: &str) -> bool {
  while let Some((number, rest)) = list.split_once("[HC>]") {
    let Some((_, rest)) = rest.split_once("[HT>]") else {
      return false;
    };
    let Some((_, rest)) = rest.split_once("[HE>]") else {
      return false;
    };
    let Some((address, next)) = rest.split_once("[HA>]") else {
      return false;
    };
    if number.parse::<u64>().is_err() || address.parse::<u64>().is_err() {
      return false;
    }
    if id == number {
      return true;
    }
    list = next;
  }
  false
}
fn offered_screen(mut list: &str, name: &str) -> bool {
  while let Some((len, rest)) = list.split_once(':') {
    let Ok(len) = len.parse::<usize>() else {
      return false;
    };
    let Some((output, rest)) = rest.split_at_checked(len) else {
      return false;
    };
    let Some((geometry, next)) = rest.strip_prefix(':').and_then(|s| s.split_once(';')) else {
      return false;
    };
    let mut fields = geometry.split(':');
    if output.is_empty()
      || !(0..4).all(|i| {
        fields.next().is_some_and(|v| {
          if i < 2 {
            v.parse::<i32>().is_ok()
          } else {
            v.parse::<u32>().is_ok()
          }
        })
      })
      || fields.next().is_some()
    {
      return false;
    }
    if name == output {
      return true;
    }
    list = next;
  }
  false
}
fn allowed(response: &str) -> bool {
  if response.chars().any(char::is_control) {
    return false;
  }
  if let Some(id) = response.strip_prefix("[SELECTION]r/window:") {
    return offered_window(
      &env::var("XDPH_WINDOW_SHARING_LIST").unwrap_or_default(),
      id,
    );
  }
  if let Some(name) = response.strip_prefix("[SELECTION]r/screen:") {
    return offered_screen(
      &env::var("XDPH_OUTPUT_SHARING_LIST").unwrap_or_default(),
      name,
    );
  }
  false
}

pub fn supervise() -> io::Result<()> {
  let cancel = crate::server::shutdown_pipe()?;
  let script = super::home()?.join("dotfiles/linux/config/hypr/share-picker.py");
  let mut child = Command::new("python3")
    .arg("-B")
    .arg(script)
    .arg("--picker")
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
  if result.is_err() {
    let _ = kill_process_group(pid, Signal::KILL);
  }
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
    if allowed(text) {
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
  assert!(offered_window(windows, "123"));
  assert!(!offered_window(windows, "456"));
  assert!(offered_screen("6:écran:-1920:-100:1920:1080;", "écran"));
  assert!(!offered_screen("5:écran:-1920:-100:1920:1080;", "écran"));
  assert!(!offered_screen("4:DP-1:0:0:1920", "DP-1"));
}
