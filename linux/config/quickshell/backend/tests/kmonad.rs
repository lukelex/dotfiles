use std::{
  fs,
  io::{BufRead, BufReader, Write},
  os::unix::fs::PermissionsExt,
  process::{Command, Stdio},
  thread::sleep,
  time::{Duration, Instant},
};

fn until(mut ready: impl FnMut() -> bool) {
  let deadline = Instant::now() + Duration::from_secs(3);
  while !ready() {
    assert!(
      Instant::now() < deadline,
      "subscription transition timed out"
    );
    sleep(Duration::from_millis(10));
  }
}

#[test]
fn idle_subscription_ends_on_reload_and_backend_sigkill() {
  let home = tempfile::tempdir().unwrap();
  let bin = home.path().join(".local/bin");
  fs::create_dir_all(&bin).unwrap();
  let manager = bin.join("kmonad-device-manager");
  fs::write(
    &manager,
    r#"#!/bin/sh
case "$1" in
  snapshot) echo '{"devices":[],"configurations":[],"health":{"healthy":true},"event_cursor":{"server_id":"fake","event_id":7}}' ;;
  events)
    test "$*" = "events subscribe --after 7 --server fake --json" || exit 1
    echo $$ >> "$HOME/pids"
    exec /bin/sleep 15 ;;
esac
"#,
  )
  .unwrap();
  fs::set_permissions(&manager, fs::Permissions::from_mode(0o755)).unwrap();
  fs::hard_link(&manager, bin.join("kmonad")).unwrap();
  let mut backend = Command::new(env!("CARGO_BIN_EXE_qs-backend"))
    .arg("serve")
    .env("HOME", home.path())
    .env("PATH", bin)
    .stdin(Stdio::piped())
    .stdout(Stdio::piped())
    .spawn()
    .unwrap();
  let mut output = BufReader::new(backend.stdout.take().unwrap());
  rustix::fs::fcntl_setfl(output.get_ref(), rustix::fs::OFlags::NONBLOCK).unwrap();
  for generation in 1..=3 {
    let send =
      |op: &str| format!("{{\"op\":\"{op}\",\"module\":\"kmonad\",\"generation\":{generation}}}\n");
    let input = backend.stdin.as_mut().unwrap();
    input.write_all(send("start").as_bytes()).unwrap();
    let mut pid = 0;
    until(|| {
      let pids = fs::read_to_string(home.path().join("pids")).unwrap_or_default();
      pid = pids
        .lines()
        .nth(generation - 1)
        .and_then(|p| p.parse().ok())
        .unwrap_or(0u32);
      fs::read_to_string(format!("/proc/{pid}/comm")).is_ok_and(|s| s.trim() == "sleep")
    });
    if generation < 3 {
      input.write_all(send("stop").as_bytes()).unwrap();
      let mut line = String::new();
      until(|| {
        if output.read_line(&mut line).is_ok() {
          let stopped = line.contains("\"event\":\"stopped\"");
          line.clear();
          return stopped;
        }
        false
      });
    } else {
      backend.kill().unwrap();
      backend.wait().unwrap();
    }
    until(|| !std::path::Path::new(&format!("/proc/{pid}/exe")).exists());
  }
}
