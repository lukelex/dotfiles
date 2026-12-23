//! Linux-only synthetic cost breakdown. Never inherit a desktop bus.
#[path = "../src/bus.rs"]
mod bus;
use bus::Bus;
use dbus::{blocking::Connection, channel::BusType};
use serde::Serialize;
use serde_json::{json, Value};
use std::{
  env, fs,
  hint::black_box,
  io::{BufWriter, Read, Write},
  os::unix::net::UnixStream,
  process::{Child, Command, Stdio},
  thread,
  time::{Duration, Instant},
};

struct Daemon(Child);
impl Drop for Daemon {
  fn drop(&mut self) {
    let _ = self.0.kill();
    let _ = self.0.wait();
  }
}

fn cpu() -> Duration {
  let mut t = libc::timespec {
    tv_sec: 0,
    tv_nsec: 0,
  };
  // SAFETY: t is writable for the duration of the call.
  assert_eq!(
    unsafe { libc::clock_gettime(libc::CLOCK_PROCESS_CPUTIME_ID, &mut t) },
    0
  );
  Duration::new(t.tv_sec as u64, t.tv_nsec as u32)
}

fn memory(label: &str) {
  let stats = fs::read_to_string("/proc/self/smaps_rollup").unwrap();
  let kb = |key| {
    stats
      .lines()
      .find_map(|l| l.strip_prefix(key))
      .unwrap()
      .split_whitespace()
      .next()
      .unwrap()
      .parse::<usize>()
      .unwrap()
  };
  println!(
    "{label}: RSS={} private={} KiB fds={} threads={}",
    kb("Rss:"),
    kb("Private_Clean:") + kb("Private_Dirty:"),
    fs::read_dir("/proc/self/fd").unwrap().count(),
    fs::read_dir("/proc/self/task").unwrap().count()
  );
}

fn measure(label: &str, n: usize, mut work: impl FnMut()) {
  let start = Instant::now();
  let before = cpu();
  for _ in 0..n {
    work();
  }
  let ns = |d: Duration| d.as_nanos() / n as u128;
  println!(
    "{label} n={n} cpu={} wall={} ns/op",
    ns(cpu() - before),
    ns(start.elapsed())
  );
}

fn read(c: &Connection) {
  let (id,): (String,) = c
    .with_proxy(
      "org.freedesktop.DBus",
      "/org/freedesktop/DBus",
      Duration::from_secs(2),
    )
    .method_call("org.freedesktop.DBus", "GetId", ())
    .unwrap();
  assert_eq!(id.len(), 32);
}

fn connections() {
  let open = || Connection::new_system().unwrap();
  let c = open();
  read(&c);
  memory("warm");
  let mut peers = Vec::new();
  for _ in 0..32 {
    peers.push(open());
  }
  memory("32 extra clients");
  drop(peers);
  measure("fresh", 1000, || read(&open()));
  measure("retained", 1000, || read(&c));
  qs_backend::system_read(read).unwrap();
  measure("system_read", 1000, || {
    qs_backend::system_read(read).unwrap()
  });
}

fn worker(watch: bool) -> (UnixStream, thread::JoinHandle<()>) {
  let (mut tx, mut rx) = UnixStream::pair().unwrap();
  let thread = thread::spawn(move || {
    let bus = watch.then(|| {
      let bus = Bus::connect(
        BusType::System,
        &["type='signal',interface='org.example.Profile'"],
      )
      .unwrap();
      assert!(!bus.signals().unwrap());
      bus
    });
    rx.write_all(&[1]).unwrap();
    let mut byte = [0];
    while rx.read(&mut byte).unwrap() == 1 {
      rx.write_all(&byte).unwrap();
    }
    drop(bus);
  });
  tx.read_exact(&mut [0]).unwrap();
  (tx, thread)
}

fn workers(watch: bool) {
  let start = || worker(watch);
  let stop = |(tx, thread): (UnixStream, thread::JoinHandle<()>)| {
    drop(tx);
    thread.join().unwrap();
  };
  let mut pool = vec![start()];
  memory("one worker");
  pool.extend((0..16).map(|_| start()));
  memory("17 workers");
  measure("blocked 1s", 1, || thread::sleep(Duration::from_secs(1)));
  let mut i = 0;
  measure("round trip", 10000, || {
    let tx = &mut pool[i].0;
    tx.write_all(&[1]).unwrap();
    tx.read_exact(&mut [0]).unwrap();
    i = (i + 1) % pool.len();
  });
  pool.into_iter().for_each(stop);
  measure("start+stop", 500, || stop(start()));
}

#[derive(Serialize)]
struct Sub {
  module: &'static str,
  generation: u64,
}
#[derive(Serialize)]
struct Frame {
  #[serde(flatten)]
  sub: Sub,
  event: &'static str,
  data: Value,
}

fn frame(rows: usize) -> Frame {
  let data = (0..rows)
    .map(|i| json!({"id":i,"name":"Fixture \"device\"","active":true,"level":42.5}))
    .collect();
  Frame {
    sub: Sub {
      module: "fixture",
      generation: 1,
    },
    event: "data",
    data,
  }
}

#[derive(Default)]
struct Sink(usize, usize);
impl Write for Sink {
  fn write(&mut self, bytes: &[u8]) -> std::io::Result<usize> {
    self.0 += black_box(bytes).len();
    self.1 += 1;
    Ok(bytes.len())
  }
  fn flush(&mut self) -> std::io::Result<()> {
    Ok(())
  }
}

fn line(f: &Frame, out: &mut impl Write) {
  serde_json::to_writer(&mut *out, f).unwrap();
  out.write_all(b"\n").unwrap();
  out.flush().unwrap();
}

fn json_cost(rows: usize) {
  let n = 200000 / rows;
  let mut sink = Sink::default();
  line(&frame(1), &mut BufWriter::with_capacity(512, &mut sink));
  memory("warm");
  let f = frame(rows);
  memory("frame");
  let mut count = Sink::default();
  line(&f, &mut BufWriter::with_capacity(512, &mut count));
  println!("{} bytes {} writes", count.0, count.1);
  measure("buffered", n, || {
    line(&f, &mut BufWriter::with_capacity(512, &mut sink))
  });
  memory("buffered");
  let mut bytes = Vec::new();
  measure("reuse", n, || {
    bytes.clear();
    line(&f, &mut bytes);
    sink.write_all(&bytes).unwrap();
  });
  assert_eq!(bytes.len(), count.0);
  println!("capacity {}", bytes.capacity());
  memory("reuse");
}

fn main() {
  match env::args().nth(1).as_deref() {
    Some("connections" | "watch") => {
      let dir = tempfile::tempdir().unwrap();
      let address = format!("unix:path={}/bus", dir.path().display());
      let mut daemon = Daemon(
        Command::new("dbus-daemon")
          .env_clear()
          .args([
            "--session",
            "--nofork",
            "--print-address=1",
            "--address",
            &address,
          ])
          .stdout(Stdio::piped())
          .spawn()
          .unwrap(),
      );
      use std::io::BufRead;
      let actual = std::io::BufReader::new(daemon.0.stdout.take().unwrap())
        .lines()
        .next()
        .unwrap()
        .unwrap();
      assert!(actual.starts_with(&format!("{address},")));
      env::set_var("DBUS_SYSTEM_BUS_ADDRESS", &actual);
      env::set_var("DBUS_SESSION_BUS_ADDRESS", &actual);
      if env::args().nth(1).unwrap() == "watch" {
        workers(true)
      } else {
        connections()
      }
    }
    Some("threads") => workers(false),
    Some("small") => json_cost(1),
    Some("large") => json_cost(256),
    _ => panic!("choose connections, threads, watch, small or large"),
  }
}

#[test]
fn framing_matches_compact_json() {
  for rows in [1, 256] {
    let f = frame(rows);
    let mut expected = serde_json::to_vec(&f).unwrap();
    expected.push(b'\n');
    let mut bytes = Vec::new();
    line(&f, &mut BufWriter::with_capacity(512, &mut bytes));
    assert_eq!(bytes, expected);
  }
}
