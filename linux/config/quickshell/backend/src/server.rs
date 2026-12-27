//! One process, one blocking worker per subscribed module. Slow inventory
//! commands never share an event loop with the privacy monitor.
use crate::{bluetooth, storage, webcam, x11};
use rustix::event::{poll, PollFd, PollFlags};
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use signal_hook::{
  consts::{SIGINT, SIGTERM},
  low_level::pipe,
};
use std::{
  collections::HashMap,
  io::{self, Write},
  os::unix::net::UnixStream,
  path::Path,
  sync::{
    atomic::{AtomicBool, Ordering},
    Arc,
  },
  thread,
  time::Duration,
};

#[derive(Clone, Copy, Deserialize, Serialize, PartialEq, Eq, Hash)]
#[serde(rename_all = "kebab-case")]
enum Module {
  Action,
  BrightnessSet,
  Information,
  MonitorSnapshot,
  Notices,
  Sounds,
  Wifi,
  WallpaperPreview,
  Audio,
  Kmonad,
  Preferences,
  Icons,
  Traffic,
  Webcam,
  #[serde(rename = "x11-input")]
  X11,
  Bluetooth,
  UsbStorage,
  Headset,
  Gamepads,
  GamepadTest,
  OpenEffects,
  PowerProfile,
  Vpn,
  TimezoneSafety,
  Displays,
  System,
  Brightness,
  NightLight,
  Inhibitors,
  #[serde(rename = "i3-layout")]
  I3Layout,
  #[serde(rename = "i3-mode")]
  I3Mode,
}

#[derive(Clone, Copy, Deserialize, Serialize)]
struct Subscription {
  module: Module,
  generation: u64,
}

#[derive(Deserialize)]
#[serde(rename_all = "lowercase")]
enum Operation {
  Start,
  Stop,
  Request,
}

#[derive(Deserialize)]
struct Command {
  module: Module,
  generation: u64,
  op: Operation,
  #[serde(default)]
  data: Value,
}

#[derive(Clone, Copy, Default)]
pub struct Output(Option<Subscription>);

impl Output {
  pub fn data(self, data: impl Serialize) -> io::Result<()> {
    if let Some(sub) = self.0 {
      sub.event("data", data)
    } else {
      line(&data)
    }
  }
  pub fn standalone(self) -> bool {
    self.0.is_none()
  }
}

fn line(value: &impl Serialize) -> io::Result<()> {
  let mut output = io::BufWriter::with_capacity(4096, io::stdout().lock());
  serde_json::to_writer(&mut output, value)?;
  output.write_all(b"\n")?;
  output.flush()
}

impl Subscription {
  fn event(self, event: &str, data: impl Serialize) -> io::Result<()> {
    #[derive(Serialize)]
    struct Frame<'a, T> {
      #[serde(flatten)]
      sub: Subscription,
      event: &'a str,
      data: T,
    }
    line(&Frame {
      sub: self,
      event,
      data,
    })
  }

  fn run(self, input: UnixStream, data: Value) -> bool {
    let out = Output(Some(self));
    match self.module {
      Module::Action => {
        let reply = match action(data, &input) {
          Ok(text) => json!({"code":0, "text":text, "error":""}),
          Err(e) => {
            json!({"code":if e.kind() == io::ErrorKind::TimedOut {124} else {1}, "text":"", "error":e.to_string()})
          }
        };
        out.data(reply).is_ok()
      }
      Module::BrightnessSet => crate::brightness::stream(input, out).is_ok(),
      Module::Information => crate::information::stream(input, out).is_ok(),
      Module::MonitorSnapshot => crate::displays::snapshots(input, out).is_ok(),
      Module::Notices => crate::notices::stream(input, out).is_ok(),
      Module::Sounds => crate::sounds::stream(input, out).is_ok(),
      Module::Wifi => crate::wifi::stream(input, out).is_ok(),
      Module::WallpaperPreview => crate::wallpaper::previews(input, out).is_ok(),
      Module::Audio => crate::audio::stream(input, out).is_ok(),
      Module::Kmonad => crate::kmonad::stream(input, out).is_ok(),
      Module::Preferences => crate::preferences::stream(input, out).is_ok(),
      Module::Icons => crate::icons::stream(input, out).is_ok(),
      Module::Traffic => crate::traffic::stream(input, out).is_ok(),
      Module::Webcam => webcam::stream(
        Path::new("/sys/class/video4linux"),
        Path::new("/proc"),
        &input,
        out,
      )
      .is_ok(),
      Module::X11 => x11::stream(&input, out).is_ok(),
      Module::UsbStorage => storage::stream(&input, out).is_ok(),
      Module::Bluetooth => bluetooth::stream(&input, None, out),
      Module::Headset => crate::probes::Probe::Headset.run(input, out).is_ok(),
      Module::Gamepads => crate::probes::Probe::Gamepads.run(input, out).is_ok(),
      Module::GamepadTest => qs_backend::gamepads::stream(input, |sample| out.data(sample)).is_ok(),
      Module::OpenEffects => crate::probes::Probe::Effects.run(input, out).is_ok(),
      Module::PowerProfile => crate::probes::Probe::Power.run(input, out).is_ok(),
      Module::Vpn => crate::vpn::stream(input, out).is_ok(),
      Module::TimezoneSafety => crate::probes::Probe::TimezoneSafety.run(input, out).is_ok(),
      Module::Displays => crate::displays::stream(input, out).is_ok(),
      Module::System => crate::probes::Probe::System.run(input, out).is_ok(),
      Module::Brightness => crate::probes::Probe::Brightness.run(input, out).is_ok(),
      Module::NightLight => crate::probes::Probe::NightLight.run(input, out).is_ok(),
      Module::Inhibitors => crate::probes::Probe::Inhibitors.run(input, out).is_ok(),
      Module::I3Layout => crate::probes::Probe::I3Layout.run(input, out).is_ok(),
      Module::I3Mode => crate::probes::Probe::I3Mode.run(input, out).is_ok(),
    }
  }
}

fn action(data: Value, stop: &UnixStream) -> io::Result<String> {
  #[derive(Deserialize)]
  struct Action {
    args: Vec<String>,
    #[serde(default)]
    payload: Value,
  }
  let Action { args, payload } = serde_json::from_value(data)?;
  let words = args.iter().map(String::as_str).collect::<Vec<_>>();
  let args = words.as_slice();
  match args {
    ["lookup", mode] => {
      let text = payload
        .as_str()
        .ok_or_else(|| io::Error::other("Expected text"))?;
      if *mode == "unicode" && text.encode_utf16().count() > 160 {
        return Err(io::Error::other("Character query too long"));
      }
      Ok(qs_backend::picker::local(mode, text)?.to_string())
    }
    ["weather" | "timezone" | "quote", ..] => crate::weather::action(args, stop),
    ["battery" | "helper", ..] => crate::helpers::action(args, stop),
    ["desktop", ..] => qs_backend::desktop::action(args, payload),
    ["wallpaper", ..] => crate::wallpaper::action(args),
    ["speaker-test", device, channel] => crate::speaker::test(device, channel, stop),
    _ => Err(io::Error::other("Unknown desktop action")),
  }
}

#[test]
fn local_actions_match_one_shot_and_exclude_external_lookups() {
  let (stop, _peer) = UnixStream::pair().unwrap();
  for (mode, text) in [
    ("base64", "decode SGVsbG8="),
    ("tz", "12:30 utc to london"),
    ("unicode", "right arrow"),
  ] {
    let actual = action(json!({"args":["lookup",mode],"payload":text}), &stop).unwrap();
    let expected = qs_backend::picker::lookup(mode, &json!(text).to_string()).unwrap();
    assert_eq!(serde_json::from_str::<Value>(&actual).unwrap(), expected);
  }
  assert!(action(json!({"args":["lookup","define"],"payload":"test"}), &stop).is_err());
  assert!(action(json!({"args":["lookup","tz"],"payload":{}}), &stop).is_err());
  let long = json!({"args":["lookup","unicode"],"payload":"x".repeat(161)});
  assert!(action(long, &stop).is_err());
}

struct Worker {
  generation: u64,
  control: Option<UnixStream>,
  done: Arc<AtomicBool>,
  thread: thread::JoinHandle<()>,
}

impl Worker {
  fn start(sub: Subscription, data: Value) -> io::Result<Self> {
    let (control, input) = UnixStream::pair()?;
    control.set_write_timeout(Some(Duration::from_millis(100)))?;
    let done = Arc::new(AtomicBool::new(false));
    let finished = Arc::clone(&done);
    let name = serde_json::to_value(sub.module)?;
    let thread = thread::Builder::new()
      .name(name.as_str().unwrap().to_owned())
      .spawn(move || {
        let success = std::panic::catch_unwind(|| sub.run(input, data)).unwrap_or(false);
        // Permit a new generation only after the old agent has released its resources.
        finished.store(true, Ordering::Release);
        let _ = sub.event(if success { "stopped" } else { "failed" }, ());
      })?;
    Ok(Self {
      generation: sub.generation,
      control: Some(control),
      done,
      thread,
    })
  }
}

#[derive(Default)]
struct Server {
  workers: HashMap<(Module, u64), Worker>,
  last_action: u64,
}
impl Server {
  fn command(&mut self, cmd: Command) -> io::Result<()> {
    let sub = Subscription {
      module: cmd.module,
      generation: cmd.generation,
    };
    // Subscriptions are singletons. Independent one-shot jobs can overlap,
    // so a slow weather request cannot block a speaker test or UI action.
    let key = if sub.module == Module::Action {
      if matches!(cmd.op, Operation::Start) {
        self
          .workers
          .retain(|(module, _), w| *module != Module::Action || !w.done.load(Ordering::Acquire));
        if sub.generation <= self.last_action
          || self
            .workers
            .keys()
            .filter(|(module, _)| *module == Module::Action)
            .count()
            >= 16
        {
          return sub.event("rejected", "stale action or too many requests");
        }
        self.last_action = sub.generation;
      } else if matches!(cmd.op, Operation::Request) {
        return sub.event("rejected", "one-shot action");
      }
      (sub.module, sub.generation)
    } else {
      (sub.module, 0)
    };
    let worker = self.workers.get_mut(&key);
    if matches!(cmd.op, Operation::Start) {
      if let Some(old) = worker {
        if old.generation >= sub.generation || !old.done.load(Ordering::Acquire) {
          return sub.event("rejected", "already running or stale generation");
        }
      }
      match Worker::start(sub, cmd.data) {
        Ok(new) => {
          self.workers.insert(key, new);
        }
        Err(_) => return sub.event("failed", ()),
      }
      return Ok(());
    }
    let Some(worker) =
      worker.filter(|w| w.generation == sub.generation && !w.done.load(Ordering::Acquire))
    else {
      return sub.event("rejected", "inactive generation");
    };
    if matches!(cmd.op, Operation::Stop) {
      worker.control.take();
      return Ok(());
    }
    let Some(control) = worker.control.as_mut() else {
      return sub.event("rejected", "stopping");
    };
    if matches!(
      sub.module,
      Module::Webcam | Module::X11 | Module::Displays | Module::Traffic
    ) || !cmd.data.is_object()
    {
      return sub.event("rejected", "unsupported request");
    }
    let mut bytes = serde_json::to_vec(&cmd.data)?;
    bytes.push(b'\n');
    if control.write_all(&bytes).is_err() {
      // Never retry or append another command after a partial write.
      worker.control.take();
      return sub.event("rejected", "agent unavailable");
    }
    Ok(())
  }
}
impl Drop for Server {
  fn drop(&mut self) {
    for worker in self.workers.values_mut() {
      worker.control.take();
    }
    for (_, worker) in self.workers.drain() {
      let _ = worker.thread.join();
    }
  }
}

pub fn shutdown_pipe() -> io::Result<UnixStream> {
  let (shutdown, sender) = UnixStream::pair()?;
  pipe::register(SIGTERM, sender.try_clone()?)?;
  pipe::register(SIGINT, sender)?;
  Ok(shutdown)
}

pub fn serve() -> io::Result<()> {
  // Most workers sleep on poll. Bound glibc's per-thread heap overhead
  // while allowing concurrent allocation during slow inventory requests.
  #[cfg(target_env = "gnu")]
  if std::env::var_os("MALLOC_ARENA_MAX").is_none() {
    // SAFETY: scalar allocator setting, before starting any worker threads.
    unsafe { libc::mallopt(libc::M_ARENA_MAX, 2) };
  }
  let mut server = Server::default();
  let shutdown = shutdown_pipe()?;
  let stdin = io::stdin();
  let stdout = io::stdout();
  let mut pending = Vec::new();
  let mut oversized = false;
  line(&json!({
    "event":"ready", "version":1, "actions":true, "localLookups":true, "unicodeLookup":true
  }))?;
  loop {
    let mut fds = [
      PollFd::new(&stdin, PollFlags::IN),
      PollFd::new(&shutdown, PollFlags::IN),
      PollFd::new(&stdout, PollFlags::empty()),
    ];
    match poll(&mut fds, None) {
      Err(rustix::io::Errno::INTR) => continue,
      r => r?,
    };
    if !fds[1].revents().is_empty() || !fds[2].revents().is_empty() {
      return Ok(());
    }
    let mut chunk = [0; 8192];
    let n = rustix::io::read(&stdin, &mut chunk[..])?;
    if n == 0 {
      return Ok(());
    }
    for &byte in &chunk[..n] {
      if oversized {
        if byte == b'\n' {
          oversized = false;
          line(&json!({"event":"invalid"}))?;
        }
        continue;
      }
      if byte != b'\n' {
        if pending.len() == 65536 {
          pending.clear();
          oversized = true;
          continue;
        }
        pending.push(byte);
        continue;
      }
      match serde_json::from_slice(&pending) {
        Ok(cmd) => server.command(cmd)?,
        Err(_) => line(&json!({"event":"invalid"}))?,
      }
      pending.clear();
    }
  }
}
