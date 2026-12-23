//! One manager subscription survives closing Settings. Events only invalidate
//! the inventory; snapshots remain authoritative across manager restarts.
use crate::server::Output;
use qs_backend::query;
use rustix::event::{poll, PollFd, PollFlags};
use serde_json::{json, Value};
use std::{
  collections::HashSet,
  env,
  io::{self, Read},
  os::unix::{net::UnixStream, process::CommandExt},
  path::{Path, PathBuf},
  process::{Child, Command, Stdio},
  time::{Duration, Instant},
};

const UNIT: &str = "kmonad-device-manager.service";
const RETRY: Duration = Duration::from_millis(1500);
const DEBOUNCE: Duration = Duration::from_millis(150);
const MAX_SAFE: u64 = (1 << 53) - 1;

fn executable(path: &Path) -> bool {
  path.is_file() && rustix::fs::access(path, rustix::fs::Access::EXEC_OK).is_ok()
}

fn recovery(properties: &str, reachable: bool) -> &'static str {
  let has = |line| properties.lines().any(|s| s == line);
  if !has("LoadState=loaded") || !has("CanStart=yes") {
    return "";
  }
  if has("ActiveState=active") && has("CanStop=yes") {
    return "restart";
  }
  if !reachable && (has("ActiveState=inactive") || has("ActiveState=failed")) {
    return "start";
  }
  ""
}

fn id(value: &Value) -> Option<&str> {
  value
    .as_str()
    .filter(|s| !s.is_empty() && !s.starts_with('-') && !s.contains('\0'))
}

fn cursor(data: &Value) -> Option<(&str, u64)> {
  let cursor = &data["event_cursor"];
  data["health"]["healthy"].as_bool()?;
  let mut ids = HashSet::new();
  for item in data["devices"]
    .as_array()?
    .iter()
    .chain(data["configurations"].as_array()?)
  {
    if !ids.insert(id(&item["id"])?) {
      return None;
    }
  }
  let event = cursor["event_id"].as_u64()?;
  (event <= MAX_SAFE).then_some((id(&cursor["server_id"])?, event))
}

fn allowed(data: &Value, request: &Value, args: &[&str], operation: Option<&str>) -> bool {
  if let Some(op) = operation {
    return args == ["identify", "cancel", op]
      && request["server"] == data["event_cursor"]["server_id"];
  }
  if args == ["--doctor"] {
    return true;
  }
  let Some((server, _)) = cursor(data) else {
    return false;
  };
  if request["server"] != server {
    return false;
  }
  match args {
    ["identify", "start", device, "--timeout", "15"] => {
      data["devices"].as_array().unwrap().iter().any(|d| {
        d["id"] == *device
          && d["role"] != "manager_output"
          && d["availability"] == "connected"
          && d["runtime_conflict"] != true
      })
    }
    ["config", action @ ("enable" | "disable"), config, revision] => {
      data["configurations"].as_array().unwrap().iter().any(|c| {
        c["id"] == *config
          && c["ownership"] == "managed"
          && c["enabled"] == (*action == "disable")
          && c["desired_revision"]
            .as_u64()
            .is_some_and(|r| (1..=MAX_SAFE).contains(&r) && r.to_string() == *revision)
      })
    }
    _ => false,
  }
}

struct Events(Child);
impl Events {
  fn subscribe(binary: &Path, server: &str, event: u64) -> io::Result<Self> {
    let mut cmd = Command::new(binary);
    cmd
      .args([
        "events",
        "subscribe",
        "--after",
        &event.to_string(),
        "--server",
        server,
        "--json",
      ])
      .stdin(Stdio::null())
      .stdout(Stdio::piped())
      .stderr(Stdio::null());

    // Drop handles normal shutdown. An idle subscriber may never write to
    // the broken pipe after a crash. Tie it to the spawning worker as well.
    let parent = std::process::id();
    // SAFETY: only raw Linux calls and allocation-free errors after fork.
    unsafe {
      cmd.pre_exec(move || {
        if libc::prctl(libc::PR_SET_PDEATHSIG, libc::SIGKILL, 0, 0, 0) != 0 {
          return Err(io::Error::last_os_error());
        }
        // Parent death before prctl is not signalled retroactively.
        if libc::getppid() as u32 != parent {
          return Err(io::Error::from_raw_os_error(libc::ESRCH));
        }
        Ok(())
      });
    }
    cmd.spawn().map(Self)
  }
}

impl Drop for Events {
  fn drop(&mut self) {
    let _ = self.0.kill();
    let _ = self.0.wait();
  }
}

struct Manager {
  input: UnixStream,
  out: Output,
  binary: PathBuf,
  active: bool,
  data: Value,
  capabilities: Vec<String>,
  events: Option<Events>,
  due: Option<Instant>,
  delay: Duration,
  recovery: &'static str,
  identification: Option<(String, Instant)>,
}

fn pending(op: &Value) -> bool {
  matches!(
    op["state"].as_str(),
    Some("queued" | "running" | "waiting" | "cancelling")
  )
}

impl Drop for Manager {
  fn drop(&mut self) {
    self.events = None;
    if let Some((op, deadline)) = &self.identification {
      if Instant::now() < *deadline {
        let _ = query::run(
          Command::new(&self.binary).args(["identify", "cancel", op]),
          3,
          None,
        );
      }
    }
  }
}

impl Manager {
  fn retry(&mut self) {
    self.due = Some(Instant::now() + self.delay);
    self.delay = (self.delay * 2).min(Duration::from_secs(if self.active { 15 } else { 60 }));
  }

  fn read(&self, args: &[&str]) -> Value {
    query::run(
      Command::new(&self.binary).args(args).arg("--json"),
      5,
      Some(&self.input),
    )
    .ok()
    .filter(|r| r.status.success())
    .and_then(|r| serde_json::from_slice(&r.stdout).ok())
    .unwrap_or_default()
  }

  fn unit_action(&self) -> &'static str {
    if let Ok(properties) =
      qs_backend::systemd::Manager::connect().and_then(|m| m.state(UNIT, true))
    {
      return recovery(&properties, !self.data.is_null());
    }
    let cmd = [
      "--user",
      "show",
      UNIT,
      "--property=LoadState,ActiveState,CanStart,CanStop",
    ];
    query::run(Command::new("systemctl").args(cmd), 3, Some(&self.input))
      .ok()
      .filter(|r| r.status.success())
      .map(|r| recovery(&String::from_utf8_lossy(&r.stdout), !self.data.is_null()))
      .unwrap_or("")
  }

  fn snapshot(&mut self) -> io::Result<()> {
    self.due = None;
    self.recovery = "";
    self.out.data(json!({"kind":"refreshing"}))?;
    let installed = env::split_paths(&env::var_os("PATH").unwrap_or_default())
      .any(|p| executable(&p.join("kmonad")));
    let missing = match (installed, executable(&self.binary)) {
      (true, true) => "",
      (false, true) => "KMonad",
      (true, false) => "KMonad Device Manager",
      (false, false) => "KMonad and KMonad Device Manager",
    };
    let data = if missing.is_empty() {
      self.read(&["snapshot"])
    } else {
      Value::Null
    };
    let next = cursor(&data);
    if next.is_none() || next.map(|c| c.0) != cursor(&self.data).map(|c| c.0) {
      self.events = None;
      self.capabilities.clear();
      self.identification = None;
    }
    if let Some((op, deadline)) = &self.identification {
      if Instant::now() >= *deadline
        || data["operations"]
          .as_array()
          .is_some_and(|ops| ops.iter().any(|item| item["id"] == *op && !pending(item)))
      {
        self.identification = None;
      }
    }
    if let Some((server, event)) = next {
      if self.events.is_none() {
        self.events = Events::subscribe(&self.binary, server, event).ok();
      }
      if self.active && self.capabilities.is_empty() {
        let info = self.read(&["manager", "get"]);
        if info["server_id"] == server {
          self.capabilities = info["capabilities"]
            .as_array()
            .into_iter()
            .flatten()
            .filter(|c| c["available"] == true)
            .filter_map(|c| c["name"].as_str().map(str::to_owned))
            .collect();
        } else if info["server_id"].is_string() {
          self.retry();
        }
      }
      self.data = data;
    } else {
      self.data = Value::Null;
    }
    if missing.is_empty() && self.data["health"]["healthy"] != true {
      if self.active {
        self.recovery = self.unit_action();
      }
      self.retry();
    } else if missing.is_empty() && self.events.is_none() {
      self.retry();
    } else if self.due.is_none() {
      self.delay = RETRY;
    }
    self.out.data(json!({"kind":"snapshot", "missing":missing, "data":self.data, "recovery":self.recovery, "capabilities":self.capabilities}))
  }

  fn request(&mut self, req: Value) -> io::Result<()> {
    match req["kind"].as_str() {
      Some("page" | "refresh") => {
        self.active = req["active"] == true;
        if self.active || req["kind"] == "refresh" {
          self.delay = RETRY;
          self.due = Some(Instant::now());
        }
      }
      Some("recover") => {
        let action = self.recovery;
        self.recovery = "";
        let mut error = "Service state changed. Refresh and try again.".to_owned();
        if self.active
          && !action.is_empty()
          && req["action"] == action
          && self.unit_action() == action
        {
          self.events = None;
          error = qs_backend::systemd::service(action, UNIT, 45, Some(&self.input))
            .err()
            .map(|e| e.to_string())
            .unwrap_or_default();
        }
        self.out.data(json!({"kind":"recovered", "error":error}))?;
        self.delay = RETRY;
        self.due = Some(Instant::now() + DEBOUNCE);
      }
      Some("request") => {
        let args: Option<Vec<_>> = req["args"]
          .as_array()
          .and_then(|a| a.iter().map(Value::as_str).collect());
        let args = args.unwrap_or_default();
        let mut data = Value::Null;
        let mut error = Value::Null;
        let operation = self
          .identification
          .as_ref()
          .filter(|(_, deadline)| *deadline > Instant::now())
          .map(|(op, _)| op.as_str());
        if allowed(&self.data, &req, &args, operation) {
          if let Ok(r) = query::run(
            Command::new(&self.binary).args(&args).arg("--json"),
            15,
            Some(&self.input),
          ) {
            data = serde_json::from_slice(&r.stdout).unwrap_or_default();
            let op = &data["operation"];
            match args.as_slice() {
              ["identify", "start", target, ..]
                if op["kind"] == "identify" && op["resource"]["id"] == *target && pending(op) =>
              {
                self.identification =
                  id(&op["id"]).map(|id| (id.to_owned(), Instant::now() + Duration::from_secs(17)));
              }
              ["identify", "cancel", target] if op["id"] == *target && !pending(op) => {
                self.identification = None
              }
              _ => (),
            }
            error = serde_json::from_slice::<Value>(&r.stderr).unwrap_or_default()["error"]
              ["message"]
              .clone();
          }
        }
        self
          .out
          .data(json!({"kind":"result", "data":data, "error":error}))?;
        if args != ["--doctor"] {
          self.due = Some(Instant::now() + DEBOUNCE);
        }
      }
      _ => (),
    }
    Ok(())
  }

  fn run(&mut self) -> io::Result<()> {
    let mut pending = Vec::new();
    let mut buf = [0; 8192];
    loop {
      let mut fds = vec![PollFd::new(&self.input, PollFlags::IN)];
      if let Some(events) = &self.events {
        fds.push(PollFd::new(
          events.0.stdout.as_ref().unwrap(),
          PollFlags::IN,
        ));
      }
      let timeout = self.due.map(|t| {
        t.saturating_duration_since(Instant::now())
          .try_into()
          .unwrap()
      });
      poll(&mut fds, timeout.as_ref())?;
      let control = fds[0].revents();
      if control.intersects(PollFlags::HUP | PollFlags::ERR) {
        return Ok(());
      }
      if fds.get(1).is_some_and(|fd| !fd.revents().is_empty()) {
        let pipe = self.events.as_mut().unwrap().0.stdout.as_mut().unwrap();
        if pipe.read(&mut buf)? == 0 {
          self.events = None;
          self.data = Value::Null;
          self.identification = None;
          self.retry();
          self.out.data(json!({"kind":"disconnected"}))?;
        } else {
          let due = Instant::now() + DEBOUNCE;
          self.due = Some(self.due.unwrap_or(due).min(due));
        }
      }
      if control.contains(PollFlags::IN) {
        let n = self.input.read(&mut buf)?;
        if n == 0 {
          return Ok(());
        }
        pending.extend_from_slice(&buf[..n]);
        while let Some(i) = pending.iter().position(|b| *b == b'\n') {
          self.request(serde_json::from_slice(&pending[..i])?)?;
          pending.drain(..=i);
        }
      }
      if self.due.is_some_and(|t| Instant::now() >= t) {
        self.snapshot()?;
      }
    }
  }
}

pub fn stream(input: UnixStream, out: Output) -> io::Result<()> {
  Manager {
    input,
    out,
    binary: crate::settings::home()?.join(".local/bin/kmonad-device-manager"),
    active: false,
    data: Value::Null,
    capabilities: vec![],
    events: None,
    due: Some(Instant::now()),
    delay: RETRY,
    recovery: "",
    identification: None,
  }
  .run()
}

#[cfg(test)]
mod tests {
  use super::*;

  #[test]
  fn service_recovery_requires_loaded_startable_unit_and_safe_state() {
    let base = "LoadState=loaded\nCanStart=yes\n";
    for state in ["inactive", "failed"] {
      let unit = format!("{base}ActiveState={state}\n");
      assert_eq!(recovery(&unit, false), "start");
      assert_eq!(recovery(&unit, true), "");
    }
    let unit = format!("{base}ActiveState=active\nCanStop=yes\n");
    assert_eq!(recovery(&unit, true), "restart");
    for field in [
      "CanStart=yes",
      "LoadState=loaded",
      "CanStop=yes",
      "ActiveState=active",
    ] {
      assert_eq!(recovery(&unit.replace(field, ""), false), "");
    }
  }

  #[test]
  fn requests_are_scoped_to_the_observed_server_target_and_revision() {
    let mut data = json!({"event_cursor":{"server_id":"s","event_id":23},"health":{"healthy":true},
      "devices":[{"id":"d","availability":"connected"}],
      "configurations":[{"id":"c","enabled":false,"ownership":"managed","desired_revision":7}]});
    let req = json!({"server":"s"});
    assert!(allowed(
      &data,
      &req,
      &["identify", "cancel", "op"],
      Some("op")
    ));
    assert!(!allowed(
      &data,
      &req,
      &["identify", "cancel", "other"],
      Some("op")
    ));
    let toggle = ["config", "enable", "c", "7"];
    let identify = ["identify", "start", "d", "--timeout", "15"];
    assert_eq!(cursor(&data), Some(("s", 23)));
    assert!(allowed(&data, &req, &toggle, None));
    assert!(allowed(&data, &req, &identify, None));
    assert!(!allowed(&data, &json!({"server":"old"}), &toggle, None));
    assert!(!allowed(&data, &req, &["config", "enable", "c", "6"], None));
    assert!(!allowed(
      &data,
      &req,
      &["identify", "cancel", "--help"],
      None
    ));
    assert!(!allowed(&data, &req, &["other"], None));
    data["devices"][0]["role"] = json!("manager_output");
    assert!(!allowed(&data, &req, &identify, None));
    data["configurations"][0]["ownership"] = json!("external");
    assert!(!allowed(&data, &req, &toggle, None));
    data["configurations"][0]["id"] = json!("d");
    assert_eq!(cursor(&data), None);
  }
}
