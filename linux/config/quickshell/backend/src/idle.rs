//! Independent logind session owner. A child loss must restart the entire unit.
use crate::bus::Bus;
use dbus::{blocking::stdintf::org_freedesktop_dbus::Properties, channel::BusType, Path};
use qs_backend::{query, systemd::Manager};
use rustix::{
  event::{poll, PollFd, PollFlags},
  process::{pidfd_open, Pid, PidfdFlags},
};
use std::{
  env, fs, io,
  path::PathBuf,
  process::{Child, Command},
  time::{Duration, Instant},
};

const LOGIN: &str = "org.freedesktop.login1";
const SESSION: &str = "org.freedesktop.login1.Session";
const TIMEOUT: Duration = Duration::from_secs(2);

struct Children(Vec<Child>);
impl Drop for Children {
  fn drop(&mut self) {
    for child in &mut self.0 {
      let _ = child.kill();
      let _ = child.wait();
    }
  }
}

fn alive(bus: &Bus, path: &Path<'_>, desktop: Option<&str>) -> io::Result<bool> {
  let proxy = bus.0.with_proxy(LOGIN, path, TIMEOUT);
  let state: String = proxy.get(SESSION, "State").map_err(io::Error::other)?;
  let kind: String = proxy.get(SESSION, "Type").map_err(io::Error::other)?;
  Ok(
    matches!(state.as_str(), "active" | "online")
      && matches!(kind.as_str(), "x11" | "wayland")
      && desktop.map_or(true, |d| kind == d),
  )
}

fn lookup(bus: &Bus, id: &str) -> Result<Path<'static>, dbus::Error> {
  let (path,) = bus
    .0
    .with_proxy(LOGIN, "/org/freedesktop/login1", TIMEOUT)
    .method_call("org.freedesktop.login1.Manager", "GetSession", (id,))?;
  Ok(path)
}

fn systemctl(args: &[&str]) -> io::Result<String> {
  let output = query::run(Command::new("systemctl").arg("--user").args(args), 15, None)?;
  if !output.status.success() {
    return Err(io::Error::other(format!("systemctl {} failed", args[0])));
  }
  String::from_utf8(output.stdout).map_err(io::Error::other)
}

pub fn initialize(start: bool) -> io::Result<()> {
  const VARS: [&str; 9] = [
    "DISPLAY",
    "XAUTHORITY",
    "WAYLAND_DISPLAY",
    "HYPRLAND_INSTANCE_SIGNATURE",
    "XDG_SESSION_TYPE",
    "XDG_SESSION_DESKTOP",
    "XDG_CURRENT_DESKTOP",
    "XDG_SESSION_ID",
    "DBUS_SESSION_BUS_ADDRESS",
  ];
  let _lock = if start {
    let dir = PathBuf::from(
      env::var_os("XDG_RUNTIME_DIR")
        .ok_or_else(|| io::Error::other("Missing runtime directory"))?,
    );
    let file = fs::OpenOptions::new()
      .create(true)
      .append(true)
      .open(dir.join("dotfiles-session-start.lock"))?;
    rustix::fs::flock(&file, rustix::fs::FlockOperation::LockExclusive)?;
    Some(file)
  } else {
    None
  };
  let id = env::var("XDG_SESSION_ID").map_err(io::Error::other)?;
  let desktop = env::var("XDG_SESSION_TYPE").map_err(io::Error::other)?;
  let bus = Bus::connect(BusType::System, &[])?;
  if id.is_empty()
    || !alive(
      &bus,
      &lookup(&bus, &id).map_err(io::Error::other)?,
      Some(&desktop),
    )?
  {
    return Err(io::Error::other("No live graphical logind session"));
  }
  if !start {
    return Ok(());
  }
  let (manager, vars) = match Manager::connect()
    .and_then(Manager::subscribe)
    .and_then(|m| m.environment().map(|vars| (m, vars)))
  {
    Ok((m, vars)) => (Some(m), vars),
    Err(_) => (
      None,
      systemctl(&["show-environment"])?
        .lines()
        .map(str::to_owned)
        .collect(),
    ),
  };
  let job = |action: &str, unit: &str| match &manager {
    Some(m) => m.job(action, unit, Instant::now() + Duration::from_secs(15), None),
    None => systemctl(&[action, unit]).map(drop),
  };
  if let Some(previous) = vars
    .iter()
    .find_map(|line| line.strip_prefix("XDG_SESSION_ID="))
    .filter(|s| !s.is_empty() && *s != id)
  {
    // Only a positively absent or retired session permits stopping its lock.
    match lookup(&bus, previous) {
      Ok(path) if alive(&bus, &path, None)? => {
        return Err(io::Error::other("Another graphical session is still live"))
      }
      Ok(_) => {}
      Err(e) if e.name() == Some("org.freedesktop.login1.NoSuchSession") => {}
      Err(e) => return Err(io::Error::other(e)),
    }
    job("stop", "dotfiles-lock.service")?;
  }
  job("stop", "dotfiles-idle.service")?;
  let retired = match manager
    .as_ref()
    .and_then(|m| m.state("xautolock.service", false).ok())
  {
    Some(state) => state,
    None => systemctl(&[
      "show",
      "xautolock.service",
      "-p",
      "LoadState",
      "-p",
      "ActiveState",
    ])?,
  };
  let field = |key: &str| {
    retired
      .lines()
      .find_map(|line| line.strip_prefix(key))
      .filter(|s| !s.is_empty())
  };
  match (field("LoadState="), field("ActiveState=")) {
    (Some("not-found"), Some("inactive")) => {}
    (Some(_), Some(_)) => {
      job("stop", "xautolock.service")?;
    }
    _ => {
      return Err(io::Error::other(
        "Cannot determine the retired idle owner state",
      ))
    }
  }
  if let Some(m) = &manager {
    let values = VARS
      .iter()
      .filter_map(|key| {
        env::var_os(key).filter(|v| !v.is_empty()).map(|value| {
          value
            .into_string()
            .map(|v| format!("{key}={v}"))
            .map_err(|_| io::Error::other("Invalid session environment"))
        })
      })
      .collect::<io::Result<Vec<_>>>()?;
    m.replace_environment(&VARS, &values)
      .map_err(io::Error::other)?;
    m.reload().map_err(io::Error::other)?;
  } else {
    let mut args = vec!["unset-environment"];
    args.extend(VARS);
    systemctl(&args)?;
    let mut args = vec!["import-environment"];
    args.extend(
      VARS
        .into_iter()
        .filter(|k| env::var_os(k).is_some_and(|v| !v.is_empty())),
    );
    systemctl(&args)?;
    systemctl(&["daemon-reload"])?;
  }
  job("start", "dotfiles-idle.service")
}

pub fn run() -> io::Result<()> {
  let session = env::var("XDG_SESSION_ID").map_err(io::Error::other)?;
  let desktop = env::var("XDG_SESSION_TYPE").map_err(io::Error::other)?;
  if session.is_empty() || !matches!(desktop.as_str(), "x11" | "wayland") {
    return Err(io::Error::other("No graphical session"));
  }
  let stop = crate::server::shutdown_pipe()?;
  let bus = Bus::connect(BusType::System, &[
    "type='signal',sender='org.freedesktop.login1',member='SessionRemoved'",
    "type='signal',sender='org.freedesktop.DBus',member='NameOwnerChanged',arg0='org.freedesktop.login1'",
  ])?;
  let path = lookup(&bus, &session).map_err(io::Error::other)?;
  bus
    .0
    .add_match_no_cb(&format!(
      "type='signal',sender='{LOGIN}',path='{path}',member='PropertiesChanged'"
    ))
    .map_err(io::Error::other)?;
  if !alive(&bus, &path, Some(&desktop))? {
    return Ok(());
  }
  let linux = PathBuf::from(env::var_os("HOME").ok_or_else(|| io::Error::other("Missing HOME"))?)
    .join("dotfiles/linux");
  let mut children = Children(Vec::new());
  if desktop == "x11" {
    if !query::run(Command::new("xset").args(["s", "off"]), 2, None)?
      .status
      .success()
    {
      return Err(io::Error::other("Cannot disable X screensaver"));
    }
    // The user service runs outside session-*.scope, so logind cannot
    // infer the graphical session from xss-lock's PID.
    children.0.push(
      Command::new("xss-lock")
        .args(["--transfer-sleep-lock", "--session", &session, "--"])
        .arg(linux.join("scripts/exit"))
        .arg("lock")
        .spawn()?,
    );
  }
  children.0.push(crate::settings::idle_command()?.spawn()?);
  let pids = children
    .0
    .iter()
    .map(|child| {
      pidfd_open(
        Pid::from_raw(child.id() as i32).unwrap(),
        PidfdFlags::empty(),
      )
    })
    .collect::<Result<Vec<_>, _>>()?;
  loop {
    // A blocking property read can also queue another signal in libdbus.
    while bus.signals()? {
      if !alive(&bus, &path, Some(&desktop))? {
        return Ok(());
      }
    }
    let mut fds = vec![
      PollFd::new(&stop, PollFlags::IN),
      PollFd::new(&bus, PollFlags::IN),
    ];
    fds.extend(pids.iter().map(|pid| PollFd::new(pid, PollFlags::IN)));
    match poll(&mut fds, None) {
      Err(rustix::io::Errno::INTR) => continue,
      result => result?,
    };
    if !fds[0].revents().is_empty() {
      return Ok(());
    }
    if fds[2..].iter().any(|fd| !fd.revents().is_empty()) {
      return Err(io::Error::other("Idle or sleep-lock child exited"));
    }
  }
}
