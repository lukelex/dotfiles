//! Page-scoped BlueZ agent. All calls and prompts share one private connection.
use crate::server::Output;
use dbus::{
  arg::{Dict, Iter, PropMap, RefArg, Variant},
  channel::{BusType, Channel},
  Message, MessageType, Path,
};
use rustix::event::{poll, PollFd, PollFlags};
use serde_json::{json, Value};
use std::{
  collections::{HashMap, HashSet},
  io,
  os::fd::BorrowedFd,
  os::unix::net::UnixStream,
  time::{Duration, Instant},
};

mod prompts;
use prompts::Prompt;
const DEVICE: &str = "org.bluez.Device1";
const ADAPTER: &str = "org.bluez.Adapter1";
const AGENT: &str = "/org/quickshell/BluetoothAgent";
const MANAGER: &str = "org.bluez.AgentManager1";
const PROPS: &str = "org.freedesktop.DBus.Properties";
const BUS: &str = "org.freedesktop.DBus";
const OBJECTS: &str = "org.freedesktop.DBus.ObjectManager";
type Interfaces = HashMap<String, PropMap>;
pub(crate) type Changes<'a> = Dict<'a, &'a str, Variant<Iter<'a>>, Iter<'a>>;
type Result<T> = std::result::Result<T, Box<dyn std::error::Error>>;

// Native Quickshell owns device details. Don't retain advertisements, UUIDs
// or unrelated GATT objects in the pairing agent.
fn keep_properties(interface: &str, props: &mut PropMap) -> bool {
  match interface {
    DEVICE => props.retain(|key, _| matches!(key.as_str(), "Adapter" | "Paired")),
    ADAPTER => props.retain(|key, _| key == "Powered"),
    _ => return false,
  }
  true
}

impl Output {
  fn emit(self, value: Value) {
    // A closed shell pipe must not prevent lease cleanup. Never log payloads.
    let _ = self.data(value);
  }
  fn result(self, req: &Value, error: &str, message: &str) {
    self.emit(json!({
      "event": "result", "id": req["id"], "path": req["path"].as_str().unwrap_or_default(),
      "error": error, "message": message
    }));
  }
}
fn call(owner: &str, path: &str, interface: &str, method: &str) -> Message {
  Message::new_method_call(owner, path, interface, method).expect("validated D-Bus identifiers")
}
fn flag(props: &PropMap, key: &str) -> bool {
  props.get(key).and_then(|v| v.0.as_i64()) == Some(1)
}

#[derive(PartialEq)]
enum Step {
  Pair,
  Trust,
  Connect,
  Disconnect,
  Forget,
  Cancel,
  Start(String),
  Stop,
}
struct Pending {
  serial: u32,
  request: Value,
}
#[derive(Default)]
struct Scan {
  deadline: Option<Instant>,
  request: Value,
  leases: HashSet<String>,
  seen: Vec<String>,
  errors: Vec<String>,
}
impl Scan {
  fn publish(&self, out: Output) {
    out.emit(json!({"event":"scan","active":self.deadline.is_some(),"seen":self.seen}));
  }
  fn sighting(&mut self, out: Output, path: &str) {
    if self.deadline.is_some() && !self.seen.iter().any(|p| p == path) {
      self.seen.push(path.into());
      self.publish(out);
    }
  }
}
struct Agent {
  out: Output,
  bus: Channel,
  owner: String,
  objects: HashMap<String, Interfaces>,
  calls: HashMap<u32, (Instant, Step)>,
  pending: Option<Pending>,
  prompt: Option<Prompt>,
  token: u64,
  scan: Scan,
}
impl Agent {
  fn register(out: Output) -> Result<Self> {
    let mut bus = Channel::get_private(BusType::System)?;
    bus.set_watch_enabled(true);
    let sync = |m| bus.send_with_reply_and_block(m, Duration::from_secs(5));
    let daemon = |method| call(BUS, "/org/freedesktop/DBus", BUS, method);
    sync(daemon("AddMatch").append1("type='signal',sender='org.freedesktop.DBus',interface='org.freedesktop.DBus',member='NameOwnerChanged',arg0='org.bluez'"))?;
    let owner: String = sync(daemon("GetNameOwner").append1("org.bluez"))?.read1()?;
    // Leave GATT notifications and media traffic on the bus. ObjectManager
    // still announces newly created devices before their property updates.
    for filter in [
      format!("interface='{OBJECTS}'"),
      format!("interface='{PROPS}',member='PropertiesChanged',arg0='{DEVICE}'"),
      format!("interface='{PROPS}',member='PropertiesChanged',arg0='{ADAPTER}'"),
    ] {
      sync(daemon("AddMatch").append1(format!("type='signal',sender='{owner}',{filter}")))?;
    }
    let initial = sync(call(&owner, "/", OBJECTS, "GetManagedObjects"))?;
    let objects: HashMap<Path, Interfaces> = initial.read1()?;
    let objects = objects
      .into_iter()
      .filter_map(|(p, mut i)| {
        i.retain(|name, props| keep_properties(name, props));
        (!i.is_empty()).then(|| (p.to_string(), i))
      })
      .collect();
    sync(
      call(&owner, "/org/bluez", MANAGER, "RegisterAgent")
        .append2(Path::new(AGENT)?, "KeyboardDisplay"),
    )?;
    Ok(Self {
      out,
      bus,
      owner,
      objects,
      calls: HashMap::new(),
      pending: None,
      prompt: None,
      token: 0,
      scan: Scan::default(),
    })
  }
  fn send(&mut self, msg: Message, step: Step, seconds: u64) -> Result<u32> {
    let serial = self.bus.send(msg).map_err(|_| "send failed")?;
    self.calls.insert(
      serial,
      (Instant::now() + Duration::from_secs(seconds), step),
    );
    Ok(serial)
  }
  fn finish(&mut self, error: &str, message: &str) {
    if let Some(p) = self.pending.take() {
      self.clear_prompt();
      self.out.result(&p.request, error, message);
    }
  }
  fn cancel(&mut self) -> Result<()> {
    if let Some(p) = &self.pending {
      if p.request["action"] == "pair" {
        let msg = call(
          &self.owner,
          p.request["path"].as_str().unwrap(),
          DEVICE,
          "CancelPairing",
        );
        self.finish("Pairing canceled.", "");
        self.send(msg, Step::Cancel, 5)?;
      }
    }
    Ok(())
  }
  fn request(&mut self, req: Value) -> Result<()> {
    let action = req["action"].as_str().unwrap_or_default();
    match action {
      "reply" => return self.answer(&req),
      "cancel" => return self.cancel(),
      "scan" => return self.start_scan(req),
      "stopScan" => return self.stop_scan(),
      "pair" | "connect" | "disconnect" | "forget" => (),
      _ => {
        self.out.result(&req, "Unsupported Bluetooth action.", "");
        return Ok(());
      }
    }
    if self.pending.is_some()
      || self
        .calls
        .values()
        .any(|(_, s)| matches!(s, Step::Pair | Step::Cancel))
    {
      self
        .out
        .result(&req, "Another device action is still pending.", "");
      return Ok(());
    }
    let Some(path) = req["path"].as_str() else {
      self.out.result(&req, "Invalid device identity.", "");
      return Ok(());
    };
    let Some(device) = self.objects.get(path).and_then(|i| i.get(DEVICE)) else {
      self.out.result(&req, "Device is no longer available.", "");
      return Ok(());
    };
    let device_call = |method| call(&self.owner, path, DEVICE, method);
    let (msg, step, timeout) = match action {
      "pair" if flag(device, "Paired") => {
        self
          .out
          .result(&req, "Device is already paired. Use Connect instead.", "");
        return Ok(());
      }
      "pair" => (device_call("Pair"), Step::Pair, 90),
      "forget" => {
        let Some(adapter) = device
          .get("Adapter")
          .and_then(|v| v.0.as_str())
          .filter(|s| Path::new(*s).is_ok())
        else {
          self.out.result(&req, "Adapter unavailable.", "");
          return Ok(());
        };
        (
          call(&self.owner, adapter, ADAPTER, "RemoveDevice").append1(Path::new(path)?),
          Step::Forget,
          15,
        )
      }
      "connect" => (device_call("Connect"), Step::Connect, 30),
      _ => (device_call("Disconnect"), Step::Disconnect, 30),
    };
    let serial = self.send(msg, step, timeout)?;
    self.pending = Some(Pending {
      serial,
      request: req,
    });
    Ok(())
  }
  fn complete(&mut self, serial: u32, error: &str) -> Result<()> {
    let Some((_, step)) = self.calls.remove(&serial) else {
      return Ok(());
    };
    match step {
      Step::Start(path) => return self.started(path, error),
      Step::Stop => {
        if !error.is_empty() {
          self.out.emit(
            json!({"event":"scanError","error":format!("Could not stop discovery: {error}. Close Bluetooth settings to release its discovery session.")}),
          );
        }
        return Ok(());
      }
      Step::Cancel => return Ok(()),
      _ => (),
    }
    // A removed device can reuse both the path and the caller's request id.
    let Some(p) = self.pending.as_ref().filter(|p| p.serial == serial) else {
      return Ok(());
    };
    let path = p.request["path"].as_str().unwrap().to_string();
    let pairing = p.request["action"] == "pair";
    match step {
      Step::Pair if !error.is_empty() => {
        self.send(
          call(&self.owner, &path, DEVICE, "CancelPairing"),
          Step::Cancel,
          5,
        )?;
        self.finish(error, "");
      }
      Step::Pair => {
        self.clear_prompt();
        let msg = call(&self.owner, &path, PROPS, "Set").append3(DEVICE, "Trusted", Variant(true));
        let serial = self.send(msg, Step::Trust, 10)?;
        self.pending.as_mut().unwrap().serial = serial;
      }
      Step::Trust if !error.is_empty() => self.finish(
        &format!("Paired, but could not enable automatic reconnection: {error}"),
        "",
      ),
      Step::Trust => {
        let serial = self.send(
          call(&self.owner, &path, DEVICE, "Connect"),
          Step::Connect,
          30,
        )?;
        self.pending.as_mut().unwrap().serial = serial;
      }
      Step::Connect if pairing => {
        let failure = if error.is_empty() {
          String::new()
        } else {
          format!("Paired and trusted, but connection failed: {error}")
        };
        self.finish(&failure, "Paired, trusted and connected.");
      }
      Step::Connect => self.finish(error, "Connected."),
      Step::Disconnect => self.finish(error, "Disconnected."),
      Step::Forget => self.finish(error, "Device forgotten."),
      _ => unreachable!(),
    }
    Ok(())
  }
  fn start_scan(&mut self, request: Value) -> Result<()> {
    if self.scan.deadline.is_some()
      || self
        .calls
        .values()
        .any(|(_, s)| matches!(s, Step::Start(_) | Step::Stop))
    {
      self.out.result(
        &request,
        "Discovery is still starting or stopping. Try again shortly.",
        "",
      );
      self.scan.publish(self.out);
      return Ok(());
    }
    let adapters: Vec<_> = self
      .objects
      .iter()
      .filter(|(_, i)| i.get(ADAPTER).is_some_and(|p| flag(p, "Powered")))
      .map(|(path, _)| path.clone())
      .collect();
    if adapters.is_empty() {
      self
        .out
        .result(&request, "No powered Bluetooth adapters are available.", "");
      self.scan.publish(self.out);
      return Ok(());
    }
    self.scan = Scan {
      request,
      deadline: Some(Instant::now() + Duration::from_secs(60)),
      ..Scan::default()
    };
    self.scan.publish(self.out);
    for path in adapters {
      self.send(
        call(&self.owner, &path, ADAPTER, "StartDiscovery"),
        Step::Start(path),
        15,
      )?;
    }
    Ok(())
  }
  fn release(&mut self, path: &str) -> Result<()> {
    self.send(
      call(&self.owner, path, ADAPTER, "StopDiscovery"),
      Step::Stop,
      5,
    )?;
    Ok(())
  }
  fn started(&mut self, path: String, error: &str) -> Result<()> {
    if self.scan.deadline.is_none() {
      if error.is_empty() {
        self.release(&path)?;
      }
      return Ok(());
    }
    if error.is_empty() {
      self.scan.leases.insert(path);
    } else {
      self
        .scan
        .errors
        .push(format!("{}: {error}", path.rsplit('/').next().unwrap()));
    }
    if !self
      .calls
      .values()
      .any(|(_, s)| matches!(s, Step::Start(_)))
    {
      self
        .out
        .result(&self.scan.request, &self.scan.errors.join("; "), "");
      if self.scan.leases.is_empty() {
        self.stop_scan()?;
      }
    }
    Ok(())
  }
  fn stop_scan(&mut self) -> Result<()> {
    self.scan.deadline = None;
    for path in std::mem::take(&mut self.scan.leases) {
      self.release(&path)?;
    }
    self.scan.publish(self.out);
    Ok(())
  }
  fn signal(&mut self, msg: &Message) -> Result<()> {
    let iface = msg.interface().ok_or("missing interface")?;
    let member = msg.member().ok_or("missing member")?;
    match (&*iface, &*member) {
      (OBJECTS, "InterfacesAdded") => {
        let (object, mut interfaces): (Path, Interfaces) = msg.read2()?;
        interfaces.retain(|name, props| keep_properties(name, props));
        if interfaces.is_empty() {
          return Ok(());
        }
        if interfaces.contains_key(DEVICE) {
          self.scan.sighting(self.out, &object);
        }
        self
          .objects
          .entry(object.to_string())
          .or_default()
          .extend(interfaces);
      }
      (OBJECTS, "InterfacesRemoved") => {
        let (object, interfaces): (Path, Vec<String>) = msg.read2()?;
        let path = object.to_string();
        for name in interfaces {
          if let Some(i) = self.objects.get_mut(&path) {
            i.remove(&name);
            if i.is_empty() {
              self.objects.remove(&path);
            }
          }
          if name == ADAPTER {
            self.scan.leases.remove(&path);
          }
          if name != DEVICE {
            continue;
          }
          if let Some(idx) = self.scan.seen.iter().position(|p| *p == path) {
            self.scan.seen.remove(idx);
            self.scan.publish(self.out);
          }
          if let Some(p) = self.pending.as_ref().filter(|p| p.request["path"] == path) {
            if p.request["action"] == "forget" {
              self.finish("", "Device forgotten.");
            } else {
              self.finish("Device disappeared during the operation.", "");
            }
          }
        }
      }
      (PROPS, "PropertiesChanged") => {
        let object = msg.path().ok_or("missing path")?;
        let path = &*object;
        let (name, changed, invalid): (&str, Changes, Vec<&str>) = msg.read3()?;
        // A late property signal cannot resurrect a removed device.
        let Some(props) = self.objects.get_mut(path).and_then(|i| i.get_mut(name)) else {
          return Ok(());
        };
        // Advertisements count as sightings regardless of their payload.
        let mut seen = false;
        let mut off = false;
        for (key, mut value) in changed {
          match (name, key) {
            (DEVICE, "RSSI" | "ManufacturerData" | "ServiceData") => seen = true,
            (DEVICE, "Paired" | "Adapter") | (ADAPTER, "Powered") => {
              let value = value.0.get_refarg().ok_or("invalid property")?;
              if key == "Powered" {
                off = value.as_i64() != Some(1);
              }
              props.insert(key.into(), Variant(value));
            }
            _ => (),
          }
        }
        if seen {
          self.scan.sighting(self.out, path);
        }
        for k in invalid {
          props.remove(k);
        }
        if off {
          self.scan.leases.remove(path);
          if !self
            .objects
            .values()
            .any(|i| i.get(ADAPTER).is_some_and(|p| flag(p, "Powered")))
          {
            self.stop_scan()?;
          }
          let adapter = self
            .pending
            .as_ref()
            .and_then(|p| self.objects.get(p.request["path"].as_str()?))
            .and_then(|i| i.get(DEVICE)?.get("Adapter")?.0.as_str());
          if adapter == Some(path) {
            self.cancel()?;
          }
        }
      }
      _ => (),
    }
    Ok(())
  }
  fn dispatch(&mut self, mut msg: Message) -> Result<()> {
    let bluez = msg.sender().as_deref() == Some(&self.owner);
    match msg.msg_type() {
      MessageType::MethodCall => self.prompt_request(msg, bluez)?,
      MessageType::Signal if bluez => self.signal(&msg)?,
      MessageType::Signal
        if msg.sender().as_deref() == Some(BUS)
          && msg.member().as_deref() == Some("NameOwnerChanged") =>
      {
        let (name, old, _): (String, String, String) = msg.read3()?;
        if name == "org.bluez" && old == self.owner {
          return Err("BlueZ restarted".into());
        }
      }
      MessageType::MethodReturn | MessageType::Error
        if bluez || msg.sender().as_deref() == Some(BUS) =>
      {
        if let Some(serial) = msg.get_reply_serial() {
          let error = msg
            .as_result()
            .err()
            .map(|e| e.name().unwrap_or("Bluetooth action failed").to_owned())
            .unwrap_or_default();
          self.complete(serial, &error)?;
        }
      }
      _ => (),
    }
    Ok(())
  }
  fn listen(
    &mut self,
    stdin: &impl std::os::fd::AsFd,
    shutdown: Option<&UnixStream>,
  ) -> Result<()> {
    let mut lines = Vec::new();
    self.out.emit(json!({"event":"ready"}));
    loop {
      while let Some(msg) = self.bus.pop_message() {
        self.dispatch(msg)?;
      }
      let now = Instant::now();
      if self.scan.deadline.is_some_and(|d| d <= now) {
        self.stop_scan()?;
      }
      let expired: Vec<_> = self
        .calls
        .iter()
        .filter(|(_, (d, _))| *d <= now)
        .map(|(s, _)| *s)
        .collect();
      for serial in expired {
        self.complete(serial, "Bluetooth operation timed out.")?;
      }
      let timeout = self
        .calls
        .values()
        .map(|(d, _)| *d)
        .chain(self.scan.deadline)
        .min()
        .map(|d| {
          d.saturating_duration_since(Instant::now())
            .try_into()
            .unwrap()
        });
      let watch = self.bus.watch();
      // SAFETY: Channel owns the descriptor; no libdbus calls until poll returns.
      let fd = unsafe { BorrowedFd::borrow_raw(watch.fd) };
      let mut flags = PollFlags::IN;
      if watch.write {
        flags |= PollFlags::OUT;
      }
      let mut fds = [
        PollFd::new(stdin, PollFlags::IN),
        PollFd::new(&fd, flags),
        PollFd::new(stdin, PollFlags::empty()),
      ];
      let count = if let Some(stop) = shutdown {
        fds[2] = PollFd::new(stop, PollFlags::IN);
        3
      } else {
        2
      };
      match poll(&mut fds[..count], timeout.as_ref()) {
        Err(rustix::io::Errno::INTR) => continue,
        result => result?,
      };
      if !fds[2].revents().is_empty() {
        return Ok(());
      }
      if !fds[0].revents().is_empty() {
        let mut chunk = [0; 8192];
        let n = rustix::io::read(stdin, &mut chunk[..])?;
        if n == 0 {
          return Ok(());
        }
        for &byte in &chunk[..n] {
          if byte != b'\n' {
            if lines.len() >= 65536 {
              return Ok(());
            }
            lines.push(byte);
            continue;
          }
          if let Ok(req @ Value::Object(_)) = serde_json::from_slice(&lines) {
            if req["action"] == "shutdown" {
              return Ok(());
            }
            self.request(req)?;
          }
          lines.clear();
        }
      }
      if !fds[1].revents().is_empty() {
        self
          .bus
          .read_write(Some(Duration::ZERO))
          .map_err(|_| "bus disconnected")?;
      }
    }
  }
}

pub fn run() -> io::Result<()> {
  let shutdown = crate::server::shutdown_pipe()?;
  stream(&io::stdin(), Some(&shutdown), Output::default());
  Ok(())
}

pub fn stream(input: &impl std::os::fd::AsFd, shutdown: Option<&UnixStream>, out: Output) -> bool {
  let Ok(mut agent) = Agent::register(out) else {
    out.emit(json!({"event":"fatal","error":"Could not register Bluetooth agent. Check BlueZ."}));
    return false;
  };
  let success = agent.listen(input, shutdown).is_ok();
  if !success {
    out.emit(
      json!({"event":"fatal","error":"Bluetooth service unavailable. Reopen Bluetooth settings to reconnect."}),
    );
  }
  let _ = agent.cancel();
  let _ = agent.stop_scan();
  let unregister =
    call(&agent.owner, "/org/bluez", MANAGER, "UnregisterAgent").append1(Path::new(AGENT).unwrap());
  let _ = agent
    .bus
    .send_with_reply_and_block(unregister, Duration::from_millis(250));
  success
}
