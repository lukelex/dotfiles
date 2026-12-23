use super::{History, Result, IMAGES, MIB, TEXT, URI};
use rustix::{
  event::{poll, PollFd, PollFlags},
  fs::{memfd_create, MemfdFlags},
  process::{kill_process_group, pidfd_open, Pid, PidfdFlags, Signal},
};
use std::{
  fs::File,
  io::{Seek, Write},
  os::unix::process::CommandExt,
  process::{Command, Stdio},
  time::{Duration, Instant},
};

// A seekable anonymous file avoids pipe backpressure for multi-MiB images.
fn input(data: &[u8]) -> Result<Stdio> {
  let mut file = File::from(memfd_create("clipboard", MemfdFlags::CLOEXEC)?);
  file.write_all(data)?;
  file.rewind()?;
  Ok(file.into())
}

fn output(args: &[&str], stdin: Stdio, limit: usize, seconds: u64) -> Result<Vec<u8>> {
  let out = crate::query::bounded_output(
    Command::new(args[0]).args(&args[1..]),
    Instant::now() + Duration::from_secs(seconds),
    None,
    stdin,
    limit,
  )?;
  if !out.status.success() {
    return Err("command failed".into());
  }
  Ok(out.stdout)
}

pub(super) fn choose(list: &str) -> Option<(&'static str, &'static str)> {
  let sensitive = [
    "x-kde-passwordmanagerhint",
    "application/x-keepassxc",
    "application/x-qt-image-sensitive",
    "application/x-1password",
  ];
  if list
    .lines()
    .any(|s| sensitive.iter().any(|v| s.eq_ignore_ascii_case(v)))
  {
    return None;
  }
  const GNOME: &str = "x-special/gnome-copied-files";
  let target = [URI, GNOME]
    .into_iter()
    .chain(IMAGES.iter().copied())
    .chain([TEXT, "UTF8_STRING", "text/plain", "STRING"])
    .find(|t| list.lines().any(|s| s == *t))?;
  let mime = if matches!(target, URI | GNOME) {
    URI
  } else if IMAGES.contains(&target) {
    target
  } else {
    TEXT
  };
  Some((target, mime))
}

pub fn capture(wayland: bool, budget: usize) -> Result<(&'static str, Vec<u8>)> {
  if let Some(payload) = super::native::capture(wayland, budget)? {
    return Ok(payload);
  }
  let read = |target: &str, limit| {
    if !wayland {
      output(
        &[
          "xclip",
          "-selection",
          "clipboard",
          "-out",
          "-target",
          target,
        ],
        Stdio::null(),
        limit,
        3,
      )
    } else if target == "TARGETS" {
      output(&["wl-paste", "--list-types"], Stdio::null(), limit, 3)
    } else {
      output(
        &["wl-paste", "--no-newline", "--type", target],
        Stdio::null(),
        limit,
        3,
      )
    }
  };
  let listing = read("TARGETS", 16384)?;
  let (target, mime) = choose(std::str::from_utf8(&listing)?).ok_or("ignored")?;
  let data = read(target, limit(mime).min(budget))?;
  Ok((mime, decode(target, data)))
}

pub(super) fn limit(mime: &str) -> usize {
  if IMAGES.contains(&mime) {
    32 * MIB
  } else {
    MIB
  }
}

pub(super) fn decode(target: &str, mut data: Vec<u8>) -> Vec<u8> {
  if target == "STRING" {
    data = data
      .into_iter()
      .map(char::from)
      .collect::<String>()
      .into_bytes();
  }
  data
}

pub fn thumbnail(mime: &str, data: &[u8]) -> Result<Vec<u8>> {
  // Only force a known raster decoder, never infer delegates from contents.
  if !IMAGES.contains(&mime) {
    return Err("invalid format".into());
  }
  let bytes = output(
    &[
      "magick",
      "-limit",
      "thread",
      "1",
      "-limit",
      "memory",
      "96MiB",
      "-limit",
      "map",
      "0",
      "-limit",
      "disk",
      "0",
      &format!("{}:-[0]", &mime[6..]),
      "-thumbnail",
      "80x80>",
      "-strip",
      "png:-",
    ],
    input(data)?,
    65536,
    4,
  )?;
  if bytes.is_empty() {
    return Err("empty thumbnail".into());
  }
  Ok(bytes)
}

pub fn restore(wayland: bool, (mime, data): (String, Vec<u8>)) -> Result<()> {
  if !matches!(mime.as_str(), TEXT | URI) && !IMAGES.contains(&mime.as_str()) {
    return Err("invalid format".into());
  }
  if super::native::restore(wayland, &mime, input(&data)?)? {
    return Ok(());
  }
  let mut cmd = if wayland {
    Command::new("wl-copy")
  } else {
    Command::new("xclip")
  };
  if wayland {
    cmd.args(["--type", &mime]);
  } else {
    cmd.args([
      "-selection",
      "clipboard",
      "-in",
      "-target",
      if mime == TEXT { "UTF8_STRING" } else { &mime },
    ]);
  }
  // Clipboard owners fork to serve future pastes. Do not wait for their pipes.
  let mut child = cmd
    .process_group(0)
    .stdin(input(&data)?)
    .stdout(Stdio::null())
    .stderr(Stdio::null())
    .spawn()?;
  let pid = Pid::from_raw(child.id() as i32).unwrap();
  let ready = pidfd_open(pid, PidfdFlags::empty()).and_then(|fd| {
    poll(
      &mut [PollFd::new(&fd, PollFlags::IN)],
      Some(&Duration::from_secs(4).try_into().unwrap()),
    )
  });
  if !matches!(ready, Ok(1)) {
    let _ = kill_process_group(pid, Signal::KILL);
    let _ = child.wait();
    return Err("restore timeout".into());
  }
  if !child.wait()?.success() {
    return Err("restore failed".into());
  }
  Ok(())
}

pub fn fallback(wayland: bool, history: &History) -> Result<()> {
  let rows = history.rows()?;
  if rows.is_empty() {
    return Ok(());
  }
  let mut labels = String::new();
  for row in &rows {
    let line = format!(
      "{} · {}",
      row["name"].as_str().unwrap_or_default(),
      row["detail"].as_str().unwrap_or_default()
    );
    labels.push_str(&line.split_whitespace().collect::<Vec<_>>().join(" "));
    labels.push('\n');
  }
  let args: &[&str] = if wayland {
    &["u_fuzzel", "--dmenu", "--index", "--prompt=clip: "]
  } else {
    &["rofi", "-dmenu", "-format", "i", "-p", "clip"]
  };
  let choice = Command::new(args[0])
    .args(&args[1..])
    .stdin(input(labels.as_bytes())?)
    .stderr(Stdio::null())
    .output()?;
  if choice.status.success() {
    let index = std::str::from_utf8(&choice.stdout)?
      .trim()
      .parse::<usize>()?;
    let key = rows
      .get(index)
      .and_then(|r| r["key"].as_str())
      .ok_or("invalid selection")?;
    restore(wayland, history.payload(key)?)?;
  }
  Ok(())
}

#[test]
fn sensitive_offers_override_file_and_image_priority() {
  let list = "UTF8_STRING\nimage/png\ntext/uri-list\n";
  assert_eq!(choose(list), Some((URI, URI)));
  for hint in [
    "x-kde-passwordManagerHint",
    "application/x-keepassxc",
    "application/x-qt-image-sensitive",
    "application/x-1password",
  ] {
    assert_eq!(choose(&format!("{list}{hint}")), None);
  }
}
