//! Choose the transport before sending any mutation:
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
const DM: &str = "org.freedesktop.DisplayManager";
const SEAT: &str = "org.freedesktop.DisplayManager.Seat";

fn display_seat(seat: &str, path: Option<String>) -> Option<String> {
  match path {
    Some(p)
      if !seat.is_empty()
        && p.starts_with("/org/freedesktop/DisplayManager/Seat")
        && Path::new(p.as_str()).is_ok() =>
    {
      Some(p)
    }
    None if seat == "seat0" => Some("/org/freedesktop/DisplayManager/Seat0".into()),
    _ => None,
  }
}

fn session_details(bus: &Connection) -> (Option<u64>, Option<String>) {
  let session = bus.with_proxy(
    "org.freedesktop.login1",
    "/org/freedesktop/login1/session/auto",
    TIMEOUT,
  );
  let interface = "org.freedesktop.login1.Session";
  let start = session
    .get::<u64>(interface, "Timestamp")
    .ok()
    .filter(|t| *t > 0);
  let seat = session
    .get::<(String, Path<'static>)>(interface, "Seat")
    .ok()
    .and_then(|(name, _)| display_seat(&name, std::env::var("XDG_SEAT_PATH").ok()))
    .filter(|path| {
      bus
        .with_proxy(DM, path.as_str(), TIMEOUT)
        .get::<bool>(SEAT, "CanSwitch")
        .unwrap_or(false)
    });
  (start, seat)
}

fn sleep_available(result: Result<(String,), dbus::Error>) -> bool {
  matches!(result, Ok((value,)) if value == "yes")
}

#[test]
fn sleep_requires_unconditional_support() {
  for value in ["no", "na", "challenge", "unknown"] {
    assert!(!sleep_available(Ok((value.into(),))));
  }
  assert!(sleep_available(Ok(("yes".into(),))));
}

pub fn session_info() -> io::Result<()> {
  let bus = Connection::new_system().map_err(io::Error::other)?;
  let (start, seat) = session_details(&bus);
  let manager = bus.with_proxy("org.freedesktop.login1", "/org/freedesktop/login1", TIMEOUT);
  println!(
    "{}",
    serde_json::json!({
      "started": start.map(|us| us / 1000),
      "switchUser": seat.is_some(),
      "suspend": sleep_available(manager.method_call("org.freedesktop.login1.Manager", "CanSuspend", ())),
      "hibernate": sleep_available(manager.method_call("org.freedesktop.login1.Manager", "CanHibernate", ()))
    })
  );
  Ok(())
}

pub fn switch_user(lock: impl FnOnce() -> io::Result<()>) -> io::Result<()> {
  let bus = Connection::new_system().map_err(io::Error::other)?;
  let seat = session_details(&bus)
    .1
    .ok_or_else(|| io::Error::other("User switching unavailable"))?;
  lock()?;
  bus
    .with_proxy(DM, seat, TIMEOUT)
    .method_call(SEAT, "SwitchToGreeter", ())
    .map_err(io::Error::other)
}

#[test]
fn display_seat_requires_a_local_session() {
  assert!(display_seat("", None).is_none());
  assert!(display_seat("seat1", None).is_none());
  assert!(display_seat("seat0", Some("invalid".into())).is_none());
  assert!(display_seat("seat0", None).is_some());
}
type Changes = Vec<(String, String, String)>;

// Only explicit session IDs. Leave loginctl's special selectors and terminal
// authentication agent to the CLI. None means no request was sent.
pub fn terminate_session(id: &str) -> Option<io::Result<()>> {
  use gio::glib::variant::ToVariant;
  use std::io::IsTerminal;
  if id.is_empty()
    || matches!(id, "self" | "auto")
    || !id.bytes().all(|c| c.is_ascii_alphanumeric())
    || io::stdin().is_terminal()
  {
    return None;
  }
  let (send, recv) = mpsc::sync_channel(1);
  thread::Builder::new()
    .spawn(move || {
      let _ = send.send(gio::bus_get_sync(
        gio::BusType::System,
        gio::Cancellable::NONE,
      ));
    })
    .ok()?;
  let bus = recv.recv_timeout(TIMEOUT).ok()?.ok()?;
  Some(
    bus
      .call_sync(
        Some("org.freedesktop.login1"),
        "/org/freedesktop/login1",
        "org.freedesktop.login1.Manager",
        "TerminateSession",
        Some(&(id,).to_variant()),
        Some(gio::glib::VariantTy::UNIT),
        gio::DBusCallFlags::ALLOW_INTERACTIVE_AUTHORIZATION,
        120_000,
        gio::Cancellable::NONE,
      )
      .map(drop)
      .map_err(io::Error::other),
  )
}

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

  pub fn replace_environment(&self, names: &[&str], values: &[String]) -> Result<(), dbus::Error> {
    self
      .proxy()
      .method_call(MANAGER, "UnsetAndSetEnvironment", (names, values))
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

// Exit 77 is reserved for pre-dispatch fallback in the launcher scripts.
pub fn shell_unit(op: &str) -> io::Result<()> {
  let (unset, import): (&[&str], &[&str]) = match op {
    "probe" => return Ok(()),
    "hyprland" => (
      &["DISPLAY", "I3SOCK", "XAUTHORITY"],
      &[
        "HYPRLAND_INSTANCE_SIGNATURE",
        "WAYLAND_DISPLAY",
        "XDG_RUNTIME_DIR",
        "XDG_SESSION_TYPE",
      ],
    ),
    "i3" => (
      &[
        "HYPRLAND_INSTANCE_SIGNATURE",
        "WAYLAND_DISPLAY",
        "XAUTHORITY",
      ],
      &["DISPLAY", "I3SOCK", "XDG_SESSION_TYPE", "XAUTHORITY"],
    ),
    "rebuild" | "rust" => (&[], &[]),
    _ => return Err(io::Error::other("Unknown shell unit operation")),
  };
  let mut values = Vec::new();
  for key in import {
    match std::env::var(key) {
      Ok(value) if *key == "XAUTHORITY" && value.is_empty() => (),
      Ok(value) => values.push(format!("{key}={value}")),
      Err(std::env::VarError::NotPresent) => (),
      Err(_) => std::process::exit(77),
    }
  }
  let Ok(manager) = Manager::connect().and_then(Manager::subscribe) else {
    std::process::exit(77);
  };
  let action = if import.is_empty() {
    if op == "rust" {
      manager.reload().map_err(io::Error::other)?;
    }
    "try-restart"
  } else {
    manager
      .replace_environment(unset, &values)
      .map_err(io::Error::other)?;
    "restart"
  };
  manager.job(
    action,
    "quickshell.service",
    Instant::now() + Duration::from_secs(120),
    None,
  )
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
  fn private_session() {
    if env::var_os("QS_SESSION_FIXTURE").is_none() {
      assert!(Command::new("dbus-run-session")
        .args([
          "--",
          "/bin/sh",
          "-c",
          "export DBUS_SYSTEM_BUS_ADDRESS=\"$DBUS_SESSION_BUS_ADDRESS\"; exec \"$@\"",
          "fixture"
        ])
        .arg(env::current_exe().unwrap())
        .args(["--exact", "systemd::tests::private_session"])
        .env("QS_SESSION_FIXTURE", "1")
        .stdin(std::process::Stdio::null())
        .status()
        .unwrap()
        .success());
      return;
    }
    assert_eq!(
      env::var("DBUS_SYSTEM_BUS_ADDRESS").unwrap(),
      env::var("DBUS_SESSION_BUS_ADDRESS").unwrap()
    );
    let bus = Connection::new_session().unwrap();
    let login = "org.freedesktop.login1";
    for name in [NAME, login] {
      assert_eq!(
        bus.request_name(name, false, false, true).unwrap(),
        RequestNameReply::PrimaryOwner
      );
    }
    let server = thread::spawn(move || {
      for method in [
        "UnsetAndSetEnvironment",
        "TerminateSession",
        "TerminateSession",
      ] {
        let call = loop {
          let msg = bus
            .channel()
            .blocking_pop_message(Duration::from_secs(4))
            .unwrap()
            .unwrap();
          if msg.msg_type() == MessageType::MethodCall {
            break msg;
          }
        };
        assert_eq!(call.member().as_deref(), Some(method));
        let mut reply = call.method_return();
        if method == "TerminateSession" {
          assert_eq!(
            call.interface().as_deref(),
            Some("org.freedesktop.login1.Manager")
          );
          if call.read1::<&str>().unwrap() == "c2" {
            reply = call.error(&"org.freedesktop.DBus.Error.AccessDenied".into(), c"denied");
          }
        } else {
          let (names, values) = call.read2::<Vec<String>, Vec<String>>().unwrap();
          assert_eq!(names, ["DISPLAY", "WAYLAND_DISPLAY"]);
          assert_eq!(values, ["DISPLAY=:1"]);
        }
        bus.send(reply).unwrap();
        bus.channel().flush();
      }
    });
    Manager::connect()
      .unwrap()
      .replace_environment(&["DISPLAY", "WAYLAND_DISPLAY"], &["DISPLAY=:1".into()])
      .unwrap();
    assert!(terminate_session("self").is_none());
    terminate_session("c1").unwrap().unwrap();
    assert!(terminate_session("c2")
      .unwrap()
      .unwrap_err()
      .to_string()
      .contains("denied"));
    server.join().unwrap();
  }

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
        .args(["--exact", "systemd::tests::private_jobs", "--nocapture"])
        .env("QS_JOB_FIXTURE", &calls)
        .env("DISPLAY", ":7")
        .env("I3SOCK", "/fixture")
        .env("XDG_SESSION_TYPE", "x11")
        .env_remove("XAUTHORITY")
        .status()
        .unwrap();
      assert!(status.success());
      if env::var_os("QS_JOB_BENCH").is_some() {
        return;
      }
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
    let bench = env::var("QS_JOB_BENCH").ok();
    let outcomes = match bench.as_deref() {
      Some("cli") => vec![],
      Some("native") => vec!["rebuild"; 100],
      None => vec!["i3", "rust", "done", "failed", "timeout"],
      _ => panic!("Expected cli or native"),
    };
    let server = thread::spawn(move || {
      for outcome in outcomes {
        let (methods, unit): (&[&str], _) = match outcome {
          "i3" => (
            &["Subscribe", "UnsetAndSetEnvironment", "RestartUnit"],
            "quickshell.service",
          ),
          "rust" => (
            &["Subscribe", "Reload", "TryRestartUnit"],
            "quickshell.service",
          ),
          "rebuild" => (&["Subscribe", "TryRestartUnit"], "quickshell.service"),
          _ => (&["Subscribe", "RestartUnit"], "test.service"),
        };
        for &method in methods {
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
          if method == "UnsetAndSetEnvironment" {
            let (unset, values) = call.read2::<Vec<String>, Vec<String>>().unwrap();
            assert_eq!(
              unset,
              [
                "HYPRLAND_INSTANCE_SIGNATURE",
                "WAYLAND_DISPLAY",
                "XAUTHORITY"
              ]
            );
            assert_eq!(
              values,
              ["DISPLAY=:7", "I3SOCK=/fixture", "XDG_SESSION_TYPE=x11"]
            );
          }
          if !method.ends_with("Unit") {
            bus.send(call.method_return()).unwrap();
            continue;
          }
          assert_eq!(call.read2::<&str, &str>().unwrap(), (unit, "replace"));
          // Complete an unrelated job, then this job before its method reply.
          let result = if unit == "test.service" {
            outcome
          } else {
            "done"
          };
          for (id, result) in [(1u32, "done"), (2, result)] {
            if result != "timeout" {
              bus
                .send(
                  Message::new_signal(ROOT, MANAGER, "JobRemoved")
                    .unwrap()
                    .append2(id, Path::new(format!("{ROOT}/job/{id}")).unwrap())
                    .append2(unit, result),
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
    if let Some(mode) = bench {
      for _ in 0..100 {
        if mode == "cli" {
          assert!(crate::query::run(
            Command::new("systemctl").args(["--user", "try-restart", "quickshell.service"]),
            2,
            None,
          )
          .unwrap()
          .status
          .success());
        } else {
          shell_unit("rebuild").unwrap();
        }
      }
      server.join().unwrap();
      for who in [libc::RUSAGE_SELF, libc::RUSAGE_CHILDREN] {
        let mut usage = std::mem::MaybeUninit::uninit();
        // SAFETY: successful getrusage initializes the supplied output buffer.
        let u = unsafe {
          assert_eq!(libc::getrusage(who, usage.as_mut_ptr()), 0);
          usage.assume_init()
        };
        eprintln!(
          "{mode}: peak {} KiB, cpu {} us",
          u.ru_maxrss,
          (u.ru_utime.tv_sec + u.ru_stime.tv_sec) * 1000000
            + u.ru_utime.tv_usec
            + u.ru_stime.tv_usec
        );
      }
      return;
    }
    shell_unit("i3").unwrap();
    shell_unit("rust").unwrap();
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
