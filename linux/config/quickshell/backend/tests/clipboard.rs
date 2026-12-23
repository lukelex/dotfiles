//! All clipboard tools and state live in a temporary home. Never use the host session.
use serde_json::{json, Value};
use std::{
  fs,
  io::{BufRead, BufReader, Write},
  os::unix::fs::PermissionsExt,
  path::Path,
  process::{Child, ChildStdout, Command, Stdio},
  time::{Duration, Instant},
};
use tempfile::TempDir;

fn fixture() -> TempDir {
  let tmp = tempfile::tempdir().unwrap();
  for (name, body) in [
    (
      "xclip",
      r#"case "$*" in
      *TARGETS*) cat types;;
      *-out*) echo "$@" >> reads; cat data;;
      *) echo "$@" > target; cat > restored;;
    esac"#,
    ),
    (
      "wl-paste",
      r#"if [ "$1" = --list-types ]; then cat types; else echo "$@" >> reads; cat data; fi"#,
    ),
    ("wl-copy", r#"echo "$@" > target; cat > restored"#),
    (
      "magick",
      r#"echo called >> conversions; cat >/dev/null; printf png"#,
    ),
    ("rofi", "cat >/dev/null; echo 0"),
    ("u_fuzzel", "cat >/dev/null; echo 0"),
  ] {
    let path = tmp.path().join(name);
    fs::write(&path, format!("#!/bin/sh\n{body}\n")).unwrap();
    fs::set_permissions(path, fs::Permissions::from_mode(0o700)).unwrap();
  }
  fs::write(tmp.path().join("types"), "UTF8_STRING\n").unwrap();
  tmp
}

fn command(root: &Path, session: &str, legacy: bool) -> Command {
  let mut cmd = if legacy {
    let mut c = Command::new("python3");
    c.args(["-B", "-S"])
      .arg(Path::new(env!("CARGO_MANIFEST_DIR")).join("../scripts/clipboard_service.py"));
    c
  } else {
    Command::new(env!("CARGO_BIN_EXE_qs-clipboard"))
  };
  cmd
    .current_dir(root)
    .env_clear()
    .env("HOME", root)
    .env("XDG_STATE_HOME", root)
    .env("PATH", format!("{}:/usr/bin:/bin", root.display()))
    .env("XDG_SESSION_TYPE", session);
  cmd
}

struct Worker(Child, BufReader<ChildStdout>);

#[test]
fn pause_interrupts_wayland_setup_and_stale_offers_never_fall_back() {
  use std::io::Read;
  use std::os::unix::net::UnixListener;
  let tmp = fixture();
  let socket = tmp.path().join("display");
  let listener = UnixListener::bind(&socket).unwrap();
  let mut child = command(tmp.path(), "wayland", false)
    .env("WAYLAND_DISPLAY", &socket)
    .stdin(Stdio::piped())
    .stdout(Stdio::piped())
    .spawn()
    .unwrap();
  let output = child.stdout.take().unwrap();
  let mut worker = Worker(child, BufReader::new(output));
  assert_eq!(
    worker.call(json!({"action":"configure","count":10,"mib":1}))["sharedWatch"],
    true
  );
  worker.send(&json!({"action":"watch","id":1}));
  use rustix::event::{poll, PollFd, PollFlags};
  let timeout = Duration::from_secs(2).try_into().unwrap();
  assert_eq!(
    poll(&mut [PollFd::new(&listener, PollFlags::IN)], Some(&timeout)).unwrap(),
    1
  );
  let (mut peer, _) = listener.accept().unwrap();
  peer.set_read_timeout(Some(Duration::from_secs(2))).unwrap();
  let mut header = [0; 8];
  peer.read_exact(&mut header).unwrap();
  worker.send(&json!({"action":"pause"}));
  peer.read_to_end(&mut Vec::new()).unwrap();
  worker.send(&json!({"action":"capture","offer":2}));
  assert!(worker.list().is_empty());
  drop(listener);
  let fallback = worker.call(json!({"action":"watch","id":2}));
  assert_eq!(fallback["id"], 2);
  assert_eq!(fallback["fallback"], true);
  assert!(!tmp.path().join("reads").exists());
  worker.finish();
}

// Run alone: RUSAGE_CHILDREN includes the reaped worker and its clipboard tools.
// QS_CLIP_BENCH=1 cargo test --release --locked --test clipboard compare_workers -- --ignored --nocapture
#[test]
#[ignore = "opt-in paired CPU and memory benchmark"]
fn compare_workers() {
  if std::env::var_os("QS_CLIP_BENCH").is_none() {
    return;
  }
  fn cpu() -> f64 {
    let mut r = std::mem::MaybeUninit::uninit();
    // SAFETY: getrusage initializes the struct on success.
    let usage = unsafe {
      assert_eq!(libc::getrusage(libc::RUSAGE_CHILDREN, r.as_mut_ptr()), 0);
      r.assume_init()
    };
    [usage.ru_utime, usage.ru_stime]
      .iter()
      .map(|t| t.tv_sec as f64 * 1000. + t.tv_usec as f64 / 1000.)
      .sum()
  }
  fn memory(w: &Worker, key: &str) -> f64 {
    let raw = fs::read_to_string(format!("/proc/{}/smaps_rollup", w.0.id())).unwrap();
    raw
      .lines()
      .find(|l| l.starts_with(key))
      .unwrap()
      .split_whitespace()
      .nth(1)
      .unwrap()
      .parse()
      .unwrap()
  }
  fn worker_cpu(w: &Worker) -> f64 {
    fs::read_dir(format!("/proc/{}/task", w.0.id()))
      .unwrap()
      .map(|entry| {
        let stat = fs::read_to_string(entry.unwrap().path().join("schedstat")).unwrap();
        stat
          .split_whitespace()
          .next()
          .unwrap()
          .parse::<f64>()
          .unwrap()
          / 1e6
      })
      .sum()
  }
  for session in ["x11", "wayland"] {
    let mut samples = [Vec::new(), Vec::new()];
    for round in 0..7 {
      for idx in [round % 2, 1 - round % 2] {
        let tmp = fixture();
        let root = tmp.path();
        let before = cpu();
        let w = Worker::start(root, session, idx == 0);
        let idle = memory(&w, "Pss:");
        let anon = memory(&w, "Anonymous:");
        w.finish();
        let startup = cpu() - before;
        let before = cpu();
        let mut w = Worker::start(root, session, idx == 0);
        for i in 0..32 {
          fs::write(
            root.join("data"),
            format!("entry {i} {}", "example ".repeat(128)),
          )
          .unwrap();
          assert_eq!(w.call(json!({"action":"capture"}))["count"], i + 1);
        }
        w.finish();
        let capture = (cpu() - before - startup) / 32.;
        let mut w = Worker::start(root, session, idx == 0);
        assert_eq!(w.list().len(), 32);
        let start = worker_cpu(&w);
        for _ in 0..100 {
          assert_eq!(w.list().len(), 32);
        }
        let list = (worker_cpu(&w) - start) * 10.;
        let loaded = memory(&w, "Pss:");
        w.finish();
        samples[idx].push([startup, idle, anon, capture, list, loaded]);
      }
    }
    for (label, rows) in ["python", "rust"].iter().zip(samples) {
      let medians: [f64; 6] = std::array::from_fn(|i| {
        let mut v: Vec<_> = rows.iter().map(|r| r[i]).collect();
        v.sort_by(f64::total_cmp);
        v[v.len() / 2]
      });
      println!("{session} {label} startup_ms idle_pss_kib anon_kib capture_ms list_us populated_pss_kib: {medians:.3?}");
    }
  }
}
impl Worker {
  fn start(root: &Path, session: &str, legacy: bool) -> Self {
    let mut child = command(root, session, legacy)
      .stdin(Stdio::piped())
      .stdout(Stdio::piped())
      .spawn()
      .unwrap();
    let stdout = child.stdout.take().unwrap();
    let mut worker = Self(child, BufReader::new(stdout));
    worker.call(json!({"action":"configure","count":100,"mib":128}));
    worker
  }
  fn send(&mut self, request: &Value) {
    writeln!(self.0.stdin.as_mut().unwrap(), "{request}").unwrap();
  }
  fn call(&mut self, request: Value) -> Value {
    use rustix::event::{poll, PollFd, PollFlags};
    self.send(&request);
    if self.1.buffer().is_empty() {
      let mut fds = [PollFd::new(self.1.get_ref(), PollFlags::IN)];
      assert_eq!(
        poll(&mut fds, Some(&Duration::from_secs(8).try_into().unwrap())).unwrap(),
        1
      );
    }
    let mut line = String::new();
    self.1.read_line(&mut line).unwrap();
    let reply: Value = serde_json::from_str(&line).unwrap();
    assert_eq!(reply["action"], request["action"]);
    reply
  }
  fn list(&mut self) -> Vec<Value> {
    let result = self.call(json!({"action":"list","id":7}));
    assert_eq!(result["id"], 7);
    result["rows"].as_array().unwrap().clone()
  }
  fn finish(mut self) {
    drop(self.0.stdin.take());
    assert!(self.0.wait().unwrap().success());
  }
}

#[test]
fn disconnected_wayland_never_replays_a_restore() {
  let tmp = fixture();
  let root = tmp.path();
  fs::write(root.join("example"), []).unwrap();
  let mut child = command(root, "wayland", false)
    .env("XDG_RUNTIME_DIR", root)
    .env("WAYLAND_DISPLAY", "missing-private-socket")
    .stdin(Stdio::piped())
    .stdout(Stdio::piped())
    .spawn()
    .unwrap();
  let stdout = child.stdout.take().unwrap();
  let mut worker = Worker(child, BufReader::new(stdout));
  let file = format!("file://{}/example", root.display());
  let reply = worker.call(json!({"action":"copyFile","key":file}));
  assert_eq!(reply["failed"], true);
  worker.finish();
  assert!(!root.join("target").exists());
}

#[test]
fn shared_history_and_exact_restore() {
  for session in ["x11", "wayland"] {
    let tmp = fixture();
    let root = tmp.path();
    let text = "it's $HOME\n你好\u{a0}--hello\n";
    fs::write(root.join("data"), text).unwrap();
    let mut old = Worker::start(root, session, true);
    assert_eq!(old.call(json!({"action":"capture"}))["count"], 1);
    let rows = old.list();
    old.finish();
    let mut new = Worker::start(root, session, false);
    assert_eq!(new.list(), rows);
    let key = &rows[0]["key"];
    assert_eq!(new.call(json!({"action":"capture"}))["count"], 1);
    new.call(json!({"action":"pin","key":key}));
    assert!(new.list()[0]["name"].as_str().unwrap().starts_with("★ "));
    new.call(json!({"action":"restore","key":key}));
    assert_eq!(fs::read_to_string(root.join("restored")).unwrap(), text);
    fs::write(root.join("types"), "image/png\nUTF8_STRING\n").unwrap();
    fs::write(root.join("data"), b"\x89PNG\0\xff").unwrap();
    for _ in 0..2 {
      assert_eq!(new.call(json!({"action":"capture"}))["count"], 2);
    }
    assert_eq!(
      fs::read_to_string(root.join("conversions")).unwrap(),
      "called\n"
    );
    let rows = new.list();
    let image = &rows[1]["key"];
    let thumbnail = root.join(format!(
      "dotfiles/clipboard/{}.png",
      image.as_str().unwrap()
    ));
    assert!(thumbnail.exists());
    new.finish();
    let mut old = Worker::start(root, session, true);
    assert_eq!(old.list(), rows);
    old.call(json!({"action":"restore","key":image}));
    assert_eq!(fs::read(root.join("restored")).unwrap(), b"\x89PNG\0\xff");
    old.finish();
    assert!(command(root, session, false)
      .arg("fallback")
      .status()
      .unwrap()
      .success());
    assert_eq!(fs::read_to_string(root.join("restored")).unwrap(), text);
    let mut worker = Worker::start(root, session, false);
    assert_eq!(
      worker.call(json!({"action":"configure","count":1,"mib":1}))["full"],
      true
    );
    assert!(!thumbnail.exists());
    worker.call(json!({"action":"unpin","key":key}));
    worker.call(json!({"action":"delete","key":key}));
    assert_eq!(
      worker.call(json!({"action":"restore","key":key}))["failed"],
      true
    );
    worker.finish();
  }
}

#[test]
fn offers_files_privacy_and_pause() {
  for session in ["x11", "wayland"] {
    let tmp = fixture();
    let root = tmp.path();
    let mut w = Worker::start(root, session, false);
    fs::write(
      root.join("types"),
      "UTF8_STRING\nx-kde-passwordManagerHint\n",
    )
    .unwrap();
    w.send(&json!({"action":"capture"}));
    w.call(json!({"action":"configure","count":3,"mib":1}));
    assert!(!root.join("reads").exists());
    fs::write(root.join("types"), "UTF8_STRING\ntext/uri-list\n").unwrap();
    fs::write(root.join("song #1.mp3"), []).unwrap();
    fs::write(root.join("photo.png"), []).unwrap();
    let first = format!("file://{}/song%20%231.mp3", root.display());
    let files = format!("{first}\r\nfile://{}/photo.png\r\n", root.display());
    fs::write(root.join("data"), format!("cut\n{files}")).unwrap();
    w.call(json!({"action":"capture"}));
    let rows = w.list();
    assert_eq!(rows[0]["terms"], "audio/mpeg image/png");
    let key = &rows[0]["key"];
    w.call(json!({"action":"restore","key":key}));
    assert_eq!(fs::read_to_string(root.join("restored")).unwrap(), files);
    w.call(json!({"action":"copyFile","key":first}));
    assert_eq!(
      fs::read_to_string(root.join("restored")).unwrap(),
      format!("{first}\r\n")
    );
    fs::remove_file(root.join("photo.png")).unwrap();
    assert_eq!(
      w.call(json!({"action":"restore","key":key}))["failed"],
      true
    );
    assert_eq!(
      w.call(json!({"action":"copyFile","key":"file://remote/etc/passwd"}))["failed"],
      true
    );
    w.call(json!({"action":"clear"}));
    fs::write(root.join("types"), "UTF8_STRING\n").unwrap();
    fs::remove_file(root.join("data")).unwrap();
    fs::remove_file(root.join("reads")).unwrap();
    assert!(Command::new("mkfifo")
      .arg(root.join("data"))
      .status()
      .unwrap()
      .success());
    w.send(&json!({"action":"capture"}));
    let deadline = Instant::now() + Duration::from_secs(2);
    while !root.join("reads").exists() {
      assert!(Instant::now() < deadline);
      std::thread::sleep(Duration::from_millis(5));
    }
    w.send(&json!({"action":"pause"}));
    assert!(w.list().is_empty());
    fs::write(root.join("data"), "discard me").unwrap();
    assert_eq!(
      w.call(json!({"action":"configure","count":3,"mib":1}))["count"],
      0
    );
    w.finish();
  }
}
