//! cargo run --release --example notices -- target/release/qs-backend [legacy]
use dbus::{arg::PropMap, blocking::Connection, Message};
use std::{
  io::{BufRead, BufReader, Write},
  process::{Command, Stdio},
  time::Duration,
};

struct Daemon(std::process::Child);
impl Drop for Daemon {
  fn drop(&mut self) {
    let _ = self.0.kill();
    let _ = self.0.wait();
  }
}

fn main() {
  let mut daemon = Daemon(
    Command::new("dbus-daemon")
      .args(["--session", "--nofork", "--print-address=1"])
      .stdout(Stdio::piped())
      .spawn()
      .unwrap(),
  );
  let address = BufReader::new(daemon.0.stdout.take().unwrap())
    .lines()
    .next()
    .unwrap()
    .unwrap();
  assert!(address.starts_with("unix:"));
  std::env::set_var("DBUS_SESSION_BUS_ADDRESS", address);
  let bus = Connection::new_session().unwrap();
  let name = "org.freedesktop.Notifications";
  bus.request_name(name, false, false, true).unwrap();
  let legacy = std::env::args().nth(2).is_some();
  let server = std::thread::spawn(move || {
    let channel = bus.channel();
    let mut id = 0u32;
    while id < if legacy { 100 } else { 105 } {
      let msg = channel
        .blocking_pop_message(Duration::from_secs(5))
        .unwrap()
        .unwrap();
      let reply = match msg.member().as_deref() {
        Some("GetServerInformation") => msg
          .method_return()
          .append3("Mock", "Test", "1")
          .append1("1.2"),
        Some("GetCapabilities") => msg.method_return().append1(vec!["actions", "body"]),
        Some("Notify") => {
          id += 1;
          let (app, _, _, title, body, actions, _, expiry): (
            String,
            u32,
            String,
            String,
            String,
            Vec<String>,
            PropMap,
            i32,
          ) = msg.read_all().unwrap();
          assert_eq!(expiry, -1);
          if !legacy && id > 100 {
            if id == 101 {
              assert_eq!(app, "Clipboard history");
            } else {
              assert_eq!(actions, ["open", "View result"]);
              assert_eq!(
                title,
                if id == 103 {
                  "AI request failed"
                } else {
                  "AI answer ready"
                }
              );
              assert!(body.is_empty());
            }
          } else {
            assert_eq!(app, "Application picker");
            assert_eq!(title, "Reminder");
            assert!(actions.is_empty());
          }
          msg.method_return().append1(id)
        }
        _ => continue,
      };
      channel.send(reply).unwrap();
      let signal =
        |member| Message::new_signal("/org/freedesktop/Notifications", name, member).unwrap();
      if id == 103 {
        channel
          .send(signal("ActionInvoked").append2(id, "open"))
          .unwrap();
        channel
          .send(signal("NotificationClosed").append2(102u32, 2u32))
          .unwrap();
      }
      if id == 105 {
        for key in [104u32, 105] {
          channel
            .send(signal("ActionInvoked").append2(key, "open"))
            .unwrap();
        }
      }
      channel.flush();
    }
    bus
  });
  if legacy {
    for _ in 0..100 {
      assert!(Command::new("timeout")
        .args([
          "5",
          "notify-send",
          "-a",
          "Application picker",
          "--",
          "Reminder"
        ])
        .status()
        .unwrap()
        .success());
    }
  } else {
    let mut child = Command::new(std::env::args().nth(1).unwrap())
      .arg("serve")
      .stdin(Stdio::piped())
      .stdout(Stdio::piped())
      .spawn()
      .unwrap();
    let mut input = child.stdin.take().unwrap();
    let mut lines = BufReader::new(child.stdout.take().unwrap()).lines();
    assert!(lines.next().unwrap().unwrap().contains("ready"));
    writeln!(
      input,
      r#"{{"module":"notices","generation":1,"op":"start"}}"#
    )
    .unwrap();
    let mut send = |id, kind: &str| {
      let data = serde_json::json!({"id":id,"kind":kind,"title":"Reminder","body":"fixture"});
      writeln!(
        input,
        r#"{{"module":"notices","generation":1,"op":"request","data":{data}}}"#
      )
      .unwrap();
    };
    for i in 1..=100 {
      send(i, "alarm");
    }
    for (id, kind) in [
      (101, "clipboard"),
      (102, "answer"),
      (103, "error"),
      (104, "answer"),
      (104, "cancel"),
      (105, "answer"),
    ] {
      send(id, kind);
    }
    for (id, action) in [(103, "open"), (102, ""), (105, "open")] {
      let frame: serde_json::Value = serde_json::from_str(&lines.next().unwrap().unwrap()).unwrap();
      assert_eq!(frame["data"], serde_json::json!({"id":id,"action":action}));
    }
    drop(input);
    assert!(child.wait().unwrap().success());
  }
  let _bus = server.join().unwrap();
  // Exclude the private daemon (still running) and the mock in this process.
  unsafe {
    let mut usage = std::mem::zeroed();
    assert_eq!(libc::getrusage(libc::RUSAGE_CHILDREN, &mut usage), 0);
    let micros = |t: libc::timeval| t.tv_sec * 1_000_000 + t.tv_usec;
    println!(
      "CPU {} us, peak {} KiB",
      micros(usage.ru_utime) + micros(usage.ru_stime),
      usage.ru_maxrss
    );
  }
}
