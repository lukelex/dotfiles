use rustix::fs::{memfd_create, MemfdFlags};
use std::{
  ffi::OsStr,
  fs::File,
  io::{self, Seek, Write},
  os::unix::process::CommandExt,
  process::Command,
};

pub fn play(device: &OsStr, channel: &OsStr) -> io::Result<()> {
  let (mut cmd, audio) = tone(device, channel)?;
  Err(cmd.stdin(audio).exec())
}

pub fn test(
  device: &str,
  channel: &str,
  stop: &std::os::unix::net::UnixStream,
) -> io::Result<String> {
  let (mut cmd, audio) = tone(device.as_ref(), channel.as_ref())?;
  let end = std::time::Instant::now() + std::time::Duration::from_secs(4);
  let result = qs_backend::query::collect_output(&mut cmd, end, Some(stop), audio.into())?;
  if !result.status.success() {
    return Err(io::Error::other("Speaker test failed"));
  }
  Ok(String::new())
}

fn tone(device: &OsStr, channel: &OsStr) -> io::Result<(Command, File)> {
  let channel = channel.to_str().unwrap_or("");
  if device.is_empty() || !matches!(channel, "left" | "right" | "mono") {
    return Err(io::Error::other("Invalid speaker test"));
  }
  let mut bytes = Vec::with_capacity(96000);
  for i in 0..24000 {
    let envelope = i.min(23999 - i).min(960) as f64 / 960.;
    let sample = (3200. * envelope * (std::f64::consts::TAU * 440. * i as f64 / 48000.).sin())
      .round_ties_even() as i16;
    if channel == "mono" {
      bytes.extend_from_slice(&sample.to_le_bytes());
    } else {
      for side in ["left", "right"] {
        bytes.extend_from_slice(&if channel == side { sample } else { 0 }.to_le_bytes());
      }
    }
  }
  let mut audio = File::from(memfd_create("speaker-test", MemfdFlags::CLOEXEC)?);
  audio.write_all(&bytes)?;
  audio.rewind()?;
  let mut cmd = Command::new("pacat");
  cmd.args([
    "--playback",
    "--raw",
    &format!("--device={}", device.to_string_lossy()),
    "--client-name=Speaker test",
    "--rate=48000",
    "--format=s16le",
    "--latency-msec=40",
  ]);
  if channel == "mono" {
    cmd.arg("--channels=1");
  } else {
    cmd.args([
      "--channels=2",
      "--channel-map=front-left,front-right",
      "--no-remix",
    ]);
  }
  Ok((cmd, audio))
}
