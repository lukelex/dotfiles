use dbus::{
  arg::Variant,
  blocking::Connection,
  channel::{MatchingReceiver, Sender},
  message::MatchRule,
};
use qs_backend::timedated::{current, set, Change};
use std::{
  io::{self, BufRead, BufReader},
  os::unix::net::UnixStream,
  process::{Child, Command, Stdio},
  thread,
  time::{Duration, Instant},
};

struct Bus(Child);
impl Drop for Bus {
  fn drop(&mut self) {
    let _ = self.0.kill();
    let _ = self.0.wait();
  }
}

fn no_retry() -> io::Result<()> {
  panic!("unexpected CLI mutation")
}

#[test]
fn private_timedated() {
  let mut daemon = Bus(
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
  std::env::set_var("DBUS_SYSTEM_BUS_ADDRESS", address);
  let bus = Connection::new_system().unwrap();
  let name = "org.freedesktop.timedate1";
  assert_eq!(
    current(None, || Some("fallback".into())).unwrap(),
    "fallback"
  );
  assert_eq!(
    set(Change::Ntp(true), 1, None, || Err(io::Error::other(
      "fallback"
    )))
    .unwrap_err()
    .to_string(),
    "fallback"
  );
  bus.request_name(name, false, false, true).unwrap();
  let (stop, peer) = UnixStream::pair().unwrap();
  let mut cancel = Some(peer);
  bus.start_receive(
    MatchRule::new_method_call(),
    Box::new(move |msg, conn| {
      assert_eq!(msg.path().as_deref(), Some("/org/freedesktop/timedate1"));
      let reply = match msg.member().as_deref() {
        Some("Get") => {
          assert_eq!(msg.read2::<&str, &str>().unwrap(), (name, "Timezone"));
          msg.method_return().append1(Variant("UTC"))
        }
        Some("SetTimezone") => match msg.read2::<&str, bool>().unwrap() {
          ("Europe/Oslo", true) => msg.method_return(),
          ("UTC", true) => msg.method_return().append1(false),
          _ => panic!("unexpected timezone or authorization"),
        },
        Some("SetNTP") => {
          let (enabled, interactive) = msg.read2::<bool, bool>().unwrap();
          assert!(interactive);
          if !enabled {
            drop(cancel.take());
            return true;
          }
          msg.error(&"org.freedesktop.DBus.Error.AccessDenied".into(), c"denied")
        }
        _ => panic!("unexpected message"),
      };
      conn.send(reply).unwrap();
      true
    }),
  );
  let service = thread::spawn(move || while bus.process(Duration::from_secs(1)).is_ok() {});
  assert_eq!(current(None, || panic!()).unwrap(), "UTC");
  set(Change::Zone("Europe/Oslo"), 2, None, no_retry).unwrap();
  assert!(set(Change::Zone("UTC"), 2, None, no_retry).is_err());
  assert!(set(Change::Ntp(true), 2, None, no_retry)
    .unwrap_err()
    .to_string()
    .contains("denied"));
  let start = Instant::now();
  let err = set(Change::Ntp(false), 5, Some(&stop), no_retry).unwrap_err();
  assert_eq!(err.kind(), io::ErrorKind::Interrupted);
  assert!(start.elapsed() < Duration::from_secs(2));
  assert!(current(Some(&stop), || panic!()).is_none());
  assert!(set(Change::Ntp(true), 2, Some(&stop), no_retry).is_err());
  assert_eq!(
    set(Change::Ntp(false), 1, None, no_retry)
      .unwrap_err()
      .kind(),
    io::ErrorKind::TimedOut
  );
  drop(daemon);
  service.join().unwrap();
}
