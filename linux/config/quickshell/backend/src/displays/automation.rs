use super::{expired, inventory::discover, layout::*, wayland, Paths, Result};
use rustix::{
  event::{poll, PollFd, PollFlags},
  process::{getuid, pidfd_open, pidfd_send_signal, Pid, PidfdFlags, Signal},
};
use serde_json::json;
use sha2::{Digest, Sha256};
use std::{
  env,
  fmt::Write,
  fs,
  os::{fd::OwnedFd, unix::fs::MetadataExt},
  path::Path,
  process::{Command, Stdio},
  time::Duration,
};

fn kanshi(profiles: &[&Profile]) -> Result<String> {
  let mut text = String::new();
  for (index, p) in profiles.iter().enumerate() {
    writeln!(text, "profile managed-{index} {{")?;
    for o in &p.outputs {
      let criteria = o
        .identity
        .strip_prefix("description:")
        .unwrap_or(&o.connector);
      write!(text, "  output {}", json!(criteria))?;
      if o.enabled {
        writeln!(
          text,
          " enable mode {}@{}Hz position {},{} scale {} transform {}",
          o.mode,
          o.rate,
          o.x,
          o.y,
          o.scale,
          ["normal", "90", "180", "270"][o.transform()?]
        )?;
      } else {
        text.push_str(" disable\n");
      }
    }
    if p.outputs.iter().any(|o| o.depth.is_some()) {
      let exe = env::current_exe()?.to_string_lossy().replace('\'', "'\\''");
      writeln!(text, "  exec '{exe}' monitors profile-color '{}'", p.name)?;
    }
    text.push_str("}\n");
  }
  Ok(text)
}
impl Paths {
  pub(super) fn managed(&self) -> Result<()> {
    if !wayland() {
      return Ok(());
    }
    let config = self.dir.join("kanshi.conf");
    let mut conflict = false;
    crate::webcam::pids::visit(Path::new("/proc"), |proc| {
      if !proc.metadata().is_ok_and(|m| m.uid() == getuid().as_raw()) {
        return;
      }
      let Ok(data) = fs::read(proc.join("cmdline")) else {
        return;
      };
      let mut args = data.split(|&c| c == 0);
      if args.next().and_then(|s| s.rsplit(|&c| c == b'/').next()) == Some(b"kanshi")
        && !args.any(|s| s == config.as_os_str().as_encoded_bytes())
      {
        conflict = true;
      }
    })?;
    if conflict {
      return Err("An unmanaged kanshi instance is running. Restart the desktop session to use the new monitor manager.".into());
    }
    Ok(())
  }
  fn kanshi_fd(&self) -> Result<Option<OwnedFd>> {
    let Some(pid) = self
      .read("kanshi-pid")?
      .as_u64()
      .and_then(|v| i32::try_from(v).ok())
      .filter(|v| *v > 1)
      .and_then(Pid::from_raw)
    else {
      return Ok(None);
    };
    let fd = match pidfd_open(pid, PidfdFlags::empty()) {
      Err(rustix::io::Errno::SRCH) => return Ok(None),
      r => r?,
    };
    let config = self.dir.join("kanshi.conf");
    let cmd = fs::read(format!("/proc/{}/cmdline", pid.as_raw_pid())).unwrap_or_default();
    Ok(
      cmd
        .split(|&b| b == 0)
        .any(|s| s == config.as_os_str().as_encoded_bytes())
        .then_some(fd),
    )
  }
  pub(super) fn stop_kanshi(&self) -> Result<()> {
    if let Some(fd) = self.kanshi_fd()? {
      match pidfd_send_signal(&fd, Signal::TERM) {
        Err(rustix::io::Errno::SRCH) => {}
        r => r?,
      }
      if poll(
        &mut [PollFd::new(&fd, PollFlags::IN)],
        Some(&Duration::from_secs(2).try_into()?),
      )? == 0
      {
        return Err("Could not pause kanshi before changing displays".into());
      }
    }
    self.remove("kanshi-pid")
  }
  fn start_kanshi(&self, profiles: &[&Profile]) -> Result<()> {
    self.managed()?;
    self.stop_kanshi()?;
    let path = self.dir.join("kanshi.conf");
    qs_backend::atomic(&path, &kanshi(profiles)?)?;
    let mut child = Command::new("kanshi")
      .arg("-c")
      .arg(path)
      .stdin(Stdio::null())
      .stdout(Stdio::null())
      .stderr(Stdio::null())
      .spawn()?;
    if let Err(e) = self.write("kanshi-pid", &child.id()) {
      let _ = child.kill();
      let _ = child.wait();
      return Err(e);
    }
    // The watch loop reaps this direct child and reconciles after exits.
    let fd = pidfd_open(
      Pid::from_raw(child.id() as i32).unwrap(),
      PidfdFlags::empty(),
    )?;
    if poll(
      &mut [PollFd::new(&fd, PollFlags::IN)],
      Some(&Duration::from_millis(150).try_into()?),
    )? > 0
    {
      child.wait()?;
      self.remove("kanshi-pid")?;
      return Err("kanshi failed to start; check saved monitor profiles".into());
    }
    Ok(())
  }
  pub(super) fn color(&self, name: &str) -> Result<()> {
    let _lock = self.lock(false)?;
    if !wayland() || !self.read("pending")?.is_null() || !self.read("hold")?.is_null() {
      return Ok(());
    }
    let store = self.load()?;
    if let Some(p) = store
      .profiles
      .iter()
      .find(|p| store.automatic && p.session == session() && p.name == name)
    {
      let displays = discover()?;
      let outputs = resolve(&p.outputs, &displays, true)?;
      if !equal(&outputs, &displays) {
        self.apply(&outputs)?;
      }
    }
    Ok(())
  }
  pub(super) fn step(&self, mode: &str, previous: &str) -> Result<String> {
    let _lock = self.lock(false)?;
    if mode == "stop" {
      self.stop_kanshi()?;
      return Ok(String::new());
    }
    let result = self.reconcile(mode, previous);
    if let Err(e) = &result {
      self.write("automation-error", &e.to_string())?;
    }
    result
  }
  fn reconcile(&self, mode: &str, previous: &str) -> Result<String> {
    let pending = self.read("pending")?;
    if !pending.is_null() && expired(&self.dir) {
      self.restore(&pending)?;
      return Ok(previous.into());
    }
    if mode != "update" {
      self.block()?;
      if mode == "defer" {
        self.write("hold", &topology(&clean(&discover()?)))?;
      } else if pending.is_null() {
        self.remove("hold")?;
      }
    }
    let store = self.load()?;
    if !store.automatic || !pending.is_null() {
      self.stop_kanshi()?;
      return Ok(String::new());
    }
    let displays = discover()?;
    let mut outputs = clean(&displays);
    let hardware = topology(&outputs);
    let hold = self.read("hold")?;
    if hold == json!(hardware) {
      return Ok(previous.into());
    }
    if !hold.is_null() {
      self.remove("hold")?;
    }
    let signature = format!(
      "{:x}",
      Sha256::digest(serde_json::to_vec(&(&store, hardware))?)
    );
    if previous == signature && (!wayland() || self.kanshi_fd()?.is_some()) {
      return Ok(signature);
    }
    self.write("automation-error", &"")?;
    let profiles = store.preferred();
    if wayland() {
      self.start_kanshi(&profiles)?;
    } else if let Some((profile, draft)) = profiles.iter().find_map(|p| {
      resolve(&p.outputs, &displays, true)
        .ok()
        .map(|draft| (p, draft))
    }) {
      if !equal(&draft, &displays) {
        self.apply(&draft)?;
        self.postswitch("automatic", &profile.name, Some(&draft))?;
      }
    } else if !outputs.is_empty() && !outputs.iter().any(|o| o.enabled) {
      outputs[0].reset(&displays[0]);
      self.apply(&outputs)?;
    }
    Ok(signature)
  }
}
