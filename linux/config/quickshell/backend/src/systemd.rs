//! User manager only. Choose the transport before sending any mutation:
//! a lost reply can mean the requested change has already taken effect.
use dbus::{
  blocking::{stdintf::org_freedesktop_dbus::Properties, Connection, Proxy},
  Message, MessageType, Path,
};
use rustix::event::{poll, PollFd, PollFlags};
use std::{
  io,
  os::unix::net::UnixStream,
  process::Command,
  sync::mpsc,
  thread,
  time::{Duration, Instant},
};

const NAME: &str = "org.freedesktop.systemd1";
const ROOT: &str = "/org/freedesktop/systemd1";
const MANAGER: &str = "org.freedesktop.systemd1.Manager";
const UNIT: &str = "org.freedesktop.systemd1.Unit";
const BUS: &str = "org.freedesktop.DBus";
const TIMEOUT: Duration = Duration::from_secs(2);
type Changes = Vec<(String, String, String)>;

pub struct Manager {
  bus: Connection,
  owner: String,
}

impl Manager {
  pub fn connect() -> Result<Self, dbus::Error> {
    // libdbus can block during authentication before method timeouts apply.
    // Only open the connection here; a late worker must never dispatch work.
    let (send, recv) = mpsc::sync_channel(1);
    thread::Builder::new()
      .spawn(move || {
        let _ = send.send(Connection::new_session());
      })
      .map_err(|_| dbus::Error::new_failed("Cannot open user bus"))?;
    let bus = recv
      .recv_timeout(TIMEOUT)
      .map_err(|_| dbus::Error::new_failed("User bus connection timed out"))??;
    let (owner,) = bus
      .with_proxy(BUS, "/org/freedesktop/DBus", TIMEOUT)
      .method_call(BUS, "GetNameOwner", (NAME,))?;
    Ok(Self { bus, owner })
  }

  fn proxy(&self) -> Proxy<'_, &Connection> {
    self.bus.with_proxy(self.owner.as_str(), ROOT, TIMEOUT)
  }

  pub fn environment(&self) -> Result<Vec<String>, dbus::Error> {
    self.proxy().get(MANAGER, "Environment")
  }

  fn unit(&self, name: &str) -> Result<Proxy<'_, &Connection>, dbus::Error> {
    let (path,): (Path<'static>,) = self.proxy().method_call(MANAGER, "LoadUnit", (name,))?;
    Ok(self.bus.with_proxy(self.owner.as_str(), path, TIMEOUT))
  }

  pub fn state(&self, name: &str, capabilities: bool) -> Result<String, dbus::Error> {
    let unit = self.unit(name)?;
    let load: String = unit.get(UNIT, "LoadState")?;
    let active: String = unit.get(UNIT, "ActiveState")?;
    let mut text = format!("LoadState={load}\nActiveState={active}");
    if capabilities {
      for key in ["CanStart", "CanStop"] {
        let allowed: bool = unit.get(UNIT, key)?;
        text.push_str(&format!("\n{key}={}", if allowed { "yes" } else { "no" }));
      }
    }
    Ok(text)
  }

  pub fn active(&self, name: &str) -> Result<String, dbus::Error> {
    self.unit(name)?.get(UNIT, "ActiveState")
  }

  pub fn reload(&self) -> Result<(), dbus::Error> {
    self.proxy().method_call(MANAGER, "Reload", ())
  }

  pub fn reset_failed(&self, unit: &str) -> Result<(), dbus::Error> {
    self
      .proxy()
      .method_call(MANAGER, "ResetFailedUnit", (unit,))
  }

  pub fn link(&self, path: &str) -> Result<(), dbus::Error> {
    let _: (Changes,) =
      self
        .proxy()
        .method_call(MANAGER, "LinkUnitFiles", (vec![path], false, false))?;
    self.reload()
  }

  pub fn enable(&self, path: &str, enabled: bool) -> Result<(), dbus::Error> {
    if enabled {
      let _: (bool, Changes) =
        self
          .proxy()
          .method_call(MANAGER, "EnableUnitFiles", (vec![path], false, false))?;
    } else {
      let _: (Changes,) =
        self
          .proxy()
          .method_call(MANAGER, "DisableUnitFiles", (vec![path], false))?;
    }
    self.reload()
  }

  pub fn subscribe(self) -> Result<Self, dbus::Error> {
    let rule = format!(
      "type='signal',sender='{}',path='{ROOT}',interface='{MANAGER}',member='JobRemoved'",
      self.owner
    );
    let (): () = self
      .bus
      .with_proxy(BUS, "/org/freedesktop/DBus", TIMEOUT)
      .method_call(BUS, "AddMatch", (rule,))?;
    let (): () = self.proxy().method_call(MANAGER, "Subscribe", ())?;
    Ok(self)
  }

  pub fn job(
    &self,
    action: &str,
    unit: &str,
    deadline: Instant,
    stop: Option<&UnixStream>,
  ) -> io::Result<()> {
    let method = match action {
      "start" => "StartUnit",
      "stop" => "StopUnit",
      "restart" => "RestartUnit",
      "try-restart" => "TryRestartUnit",
      _ => return Err(io::Error::other("Unsupported service action")),
    };
    let mut proxy = self.proxy();
    proxy.timeout = remaining(deadline)?.min(TIMEOUT);
    let (job,): (Path<'static>,) = proxy
      .method_call(MANAGER, method, (unit, "replace"))
      .map_err(io::Error::other)?;
    let channel = self.bus.channel();
    loop {
      let mut wait = remaining(deadline)?;
      if let Some(socket) = stop {
        let mut fds = [PollFd::new(socket, PollFlags::empty())];
        if poll(&mut fds, Some(&Duration::ZERO.try_into().unwrap()))? != 0 {
          return Err(io::Error::other("Service request disconnected"));
        }
        wait = wait.min(Duration::from_millis(100));
      }
      // A fast job can finish before the method reply. Drain queued signals first.
      if let Some(msg) = channel.pop_message() {
        if let Some(result) = completion(&msg, &self.owner, &job) {
          return result;
        }
      } else {
        channel
          .read_write(Some(wait))
          .map_err(|_| io::Error::other("User bus disconnected"))?;
      }
    }
  }
}

fn remaining(deadline: Instant) -> io::Result<Duration> {
  deadline
    .checked_duration_since(Instant::now())
    .ok_or_else(|| io::Error::new(io::ErrorKind::TimedOut, "Service job timed out"))
}

fn completion(msg: &Message, owner: &str, job: &Path<'_>) -> Option<io::Result<()>> {
  if msg.msg_type() != MessageType::Signal
    || msg.sender().as_deref() != Some(owner)
    || msg.path().as_deref() != Some(ROOT)
    || msg.interface().as_deref() != Some(MANAGER)
    || msg.member().as_deref() != Some("JobRemoved")
  {
    return None;
  }
  let (_, path, unit, result) = msg.read4::<u32, Path, &str, &str>().ok()?;
  if &path != job {
    return None;
  }
  Some(if result == "done" {
    Ok(())
  } else {
    Err(io::Error::other(format!("{unit} job {result}")))
  })
}

pub fn service(
  action: &str,
  unit: &str,
  seconds: u64,
  stop: Option<&UnixStream>,
) -> io::Result<()> {
  let deadline = Instant::now() + Duration::from_secs(seconds);
  if let Ok(manager) = Manager::connect().and_then(Manager::subscribe) {
    let name = unit.strip_suffix(".service").unwrap_or(unit);
    return manager.job(action, &format!("{name}.service"), deadline, stop);
  }
  let output = crate::query::run_until(
    Command::new("systemctl").args(["--user", action, unit]),
    deadline,
    stop,
  )?;
  if output.status.success() {
    return Ok(());
  }
  let error = String::from_utf8_lossy(&output.stderr);
  Err(io::Error::other(if error.trim().is_empty() {
    format!("Could not {action} {unit}")
  } else {
    error.trim().to_owned()
  }))
}

pub fn unit_files(states: &[&str], pattern: &str) -> Result<Vec<(String, String)>, dbus::Error> {
  let (mut units,): (Vec<(String, String)>,) = Manager::connect()?.proxy().method_call(
    MANAGER,
    "ListUnitFilesByPatterns",
    (states, vec![pattern]),
  )?;
  for (path, _) in &mut units {
    if let Some(pos) = path.rfind('/') {
      path.drain(..=pos);
    }
  }
  units.sort_unstable();
  Ok(units)
}

#[cfg(test)]
mod tests {
  use super::*;
  use dbus::{blocking::stdintf::org_freedesktop_dbus::RequestNameReply, channel::Sender};
  use std::{env, fs, os::unix::fs::PermissionsExt, thread};

  #[test]
  fn private_jobs() {
    if env::var_os("QS_JOB_FIXTURE").is_none() {
      let dir = tempfile::tempdir().unwrap();
      let cli = dir.path().join("systemctl");
      fs::write(&cli, "#!/bin/sh\necho \"$@\" >> \"$QS_JOB_FIXTURE\"\n").unwrap();
      fs::set_permissions(&cli, fs::Permissions::from_mode(0o755)).unwrap();
      let calls = dir.path().join("calls");
      let status = Command::new("dbus-run-session")
        .args(["--", "/usr/bin/env"])
        .arg(format!("PATH={}", dir.path().display()))
        .arg(env::current_exe().unwrap())
        .args(["--exact", "systemd::tests::private_jobs"])
        .env("QS_JOB_FIXTURE", &calls)
        .status()
        .unwrap();
      assert!(status.success());
      assert_eq!(
        fs::read_to_string(calls).unwrap(),
        "--user start fallback.service\n"
      );
      return;
    }

    let bus = Connection::new_session().unwrap();
    assert_eq!(
      bus.request_name(NAME, false, false, true).unwrap(),
      RequestNameReply::PrimaryOwner
    );
    let server = thread::spawn(move || {
      for outcome in ["done", "failed", "timeout"] {
        for method in ["Subscribe", "RestartUnit"] {
          let call = loop {
            let msg = bus
              .channel()
              .blocking_pop_message(Duration::from_secs(3))
              .unwrap()
              .unwrap();
            if msg.msg_type() == MessageType::MethodCall {
              break msg;
            }
          };
          assert_eq!(call.member().as_deref(), Some(method));
          if method == "Subscribe" {
            bus.send(call.method_return()).unwrap();
            continue;
          }
          assert_eq!(
            call.read2::<&str, &str>().unwrap(),
            ("test.service", "replace")
          );
          // Complete an unrelated job, then this job before its method reply.
          for (id, result) in [(1u32, "done"), (2, outcome)] {
            if result != "timeout" {
              bus
                .send(
                  Message::new_signal(ROOT, MANAGER, "JobRemoved")
                    .unwrap()
                    .append2(id, Path::new(format!("{ROOT}/job/{id}")).unwrap())
                    .append2("test.service", result),
                )
                .unwrap();
            }
          }
          bus
            .send(
              call
                .method_return()
                .append1(Path::new(format!("{ROOT}/job/2")).unwrap()),
            )
            .unwrap();
        }
      }
      bus.channel().flush();
    });
    service("restart", "test.service", 2, None).unwrap();
    assert!(service("restart", "test.service", 2, None)
      .unwrap_err()
      .to_string()
      .contains("failed"));
    assert_eq!(
      service("restart", "test.service", 1, None)
        .unwrap_err()
        .kind(),
      io::ErrorKind::TimedOut
    );
    server.join().unwrap();
    service("start", "fallback.service", 2, None).unwrap();
  }
}
