//! Read-only observations. Each worker blocks on its event source and control
//! pipe; the caller's sequence fences samples begun before an action.
use crate::{bus::Bus, server::Output};
use dbus::channel::BusType;
use rustix::{
  event::{poll, PollFd, PollFlags},
  fs::inotify::{self, CreateFlags, ReadFlags, WatchFlags},
};
use serde_json::{json, Value};
use std::{
  fs::{self, File},
  io::{self, Read, Seek},
  mem::MaybeUninit,
  os::{
    fd::{AsFd, OwnedFd},
    unix::net::UnixStream,
  },
  path::Path,
  process::Command,
  time::{Duration, Instant},
};

const EFFECTS: &str = "in.co.funinkina.Daemon";
const POWER: &str = "/sys/firmware/acpi/platform_profile";

#[derive(serde::Serialize)]
struct Reading {
  id: u64,
  code: i32,
  text: String,
  error: String,
}

pub enum Probe {
  Headset,
  Gamepads,
  Effects,
  Power,
  TimezoneSafety,
  System,
  Brightness,
  NightLight,
  Inhibitors,
  I3Layout,
  I3Mode,
}
enum Source {
  Gamepads(udev::MonitorSocket),
  Bus(Bus),
  Devices(OwnedFd),
  Profile(File),
  Timer,
}

impl Source {
  fn drain(&self) -> io::Result<bool> {
    match self {
      Self::Bus(bus) => bus.signals(),
      Self::Gamepads(socket) => Ok(socket.iter().count() > 0),
      Self::Devices(fd) => {
        let mut buf = [MaybeUninit::uninit(); 4096];
        let mut reader = inotify::Reader::new(fd, &mut buf);
        let mut dirty = false;
        loop {
          match reader.next() {
            Ok(e) => {
              dirty |= e.events().contains(ReadFlags::QUEUE_OVERFLOW)
                || e
                  .file_name()
                  .is_some_and(|name| name.to_bytes().starts_with(b"hidraw"))
            }
            Err(rustix::io::Errno::AGAIN) => return Ok(dirty),
            Err(e) => return Err(e.into()),
          }
        }
      }
      _ => Ok(false),
    }
  }
}

fn command(stop: &UnixStream, seconds: u64, args: &[&str]) -> (i32, String, String) {
  let mut cmd = Command::new(args[0]);
  cmd.env("LC_ALL", "C").args(&args[1..]);
  match qs_backend::query::run(&mut cmd, seconds, Some(stop)) {
    Ok(output) => (
      output.status.code().unwrap_or(1),
      String::from_utf8_lossy(&output.stdout).trim().into(),
      String::from_utf8_lossy(&output.stderr).trim().into(),
    ),
    Err(e) => (
      if e.kind() == io::ErrorKind::TimedOut {
        124
      } else {
        1
      },
      String::new(),
      e.to_string(),
    ),
  }
}
fn profile(file: &mut File, choices: &Path) -> io::Result<String> {
  file.rewind()?;
  let mut value = String::new();
  file.read_to_string(&mut value)?;
  if value.trim().is_empty() {
    return Err(io::Error::other("No current firmware profile"));
  }
  let available = fs::read_to_string(choices)
    .unwrap_or_default()
    .replace(['[', ']'], "")
    .split_whitespace()
    .count()
    > 1;
  Ok(format!("{available}\n{}", value.trim()))
}

#[test]
fn firmware_profile_requires_choices_and_a_current_value() {
  let root = tempfile::tempdir().unwrap();
  let current = root.path().join("profile");
  let choices = root.path().join("choices");
  fs::write(&current, "balanced\n").unwrap();
  let mut file = File::open(&current).unwrap();
  assert_eq!(profile(&mut file, &choices).unwrap(), "false\nbalanced");
  fs::write(&choices, "[balanced] performance\n").unwrap();
  assert_eq!(profile(&mut file, &choices).unwrap(), "true\nbalanced");
  fs::write(&current, "").unwrap();
  assert!(profile(&mut file, &choices).is_err());
}
impl Probe {
  fn source(&self) -> io::Result<Source> {
    Ok(match self {
      Self::NightLight=>Source::Bus(crate::telemetry::systemd()?),
      Self::Inhibitors=>Source::Bus(Bus::connect(BusType::System,&[
        "type='signal',sender='org.freedesktop.login1',path='/org/freedesktop/login1',member='PropertiesChanged',arg0='org.freedesktop.login1.Manager'"
      ])?),
      Self::System | Self::Brightness | Self::I3Layout | Self::I3Mode=>Source::Timer,
      Self::Effects => Source::Bus(Bus::connect(BusType::Session, &[
        "type='signal',sender='in.co.funinkina.Daemon',interface='in.co.funinkina.Effects1',member='BypassChanged'",
        "type='signal',sender='org.freedesktop.DBus',member='NameOwnerChanged',arg0='in.co.funinkina.Daemon'"
      ])?),
      Self::TimezoneSafety => Source::Bus(Bus::connect(BusType::System, &[
        "type='signal',sender='org.freedesktop.NetworkManager',interface='org.freedesktop.NetworkManager',member='StateChanged'",
        "type='signal',sender='org.freedesktop.NetworkManager',interface='org.freedesktop.NetworkManager',member='DeviceAdded'",
        "type='signal',sender='org.freedesktop.NetworkManager',interface='org.freedesktop.NetworkManager',member='DeviceRemoved'",
        "type='signal',sender='org.freedesktop.NetworkManager',interface='org.freedesktop.NetworkManager.Connection.Active',member='StateChanged'"
      ])?),
      Self::Power => Source::Profile(File::open(POWER)?),
      Self::Gamepads => Source::Gamepads(udev::MonitorBuilder::new()?
        .match_subsystem("input")?
        .match_subsystem("power_supply")?
        .listen()?),
      Self::Headset => {
        let fd = inotify::init(CreateFlags::CLOEXEC | CreateFlags::NONBLOCK)?;
        let mask = WatchFlags::CREATE | WatchFlags::DELETE | WatchFlags::ATTRIB
          | WatchFlags::MOVED_TO | WatchFlags::MOVED_FROM;
        inotify::add_watch(&fd, "/dev", mask)?;
        Source::Devices(fd)
      }
    })
  }
  fn sample(
    &self,
    source: &mut Source,
    stop: &UnixStream,
    event_only: &mut bool,
  ) -> (i32, String, String) {
    let native = |result: io::Result<String>| match result {
      Ok(text) => (0, text, String::new()),
      Err(error) => (1, String::new(), error.to_string()),
    };
    match self {
      Self::System => native(Ok(crate::telemetry::system(Path::new("/")))),
      Self::Brightness => native(crate::brightness::read(stop)),
      Self::I3Layout | Self::I3Mode => native(crate::telemetry::i3(matches!(self, Self::I3Mode))),
      Self::NightLight => {
        if let Source::Bus(bus) = source {
          if let Ok(text) = crate::telemetry::night(bus) {
            return native(Ok(text));
          }
        } else if let Ok(text) =
          qs_backend::systemd::Manager::connect().and_then(|m| m.state("gammastep.service", false))
        {
          return native(Ok(text));
        }
        command(
          stop,
          4,
          &[
            "systemctl",
            "--user",
            "show",
            "gammastep",
            "--property=LoadState,ActiveState",
          ],
        )
      }
      Self::Inhibitors => {
        if let Source::Bus(bus) = source {
          if let Ok(text) = crate::telemetry::inhibitors(bus) {
            return native(Ok(text));
          }
        }
        command(stop, 4, &["systemd-inhibit", "--list", "--json=short"])
      }
      Self::Effects => {
        if let Source::Bus(bus) = source {
          // A read-only status indicator must not start a stopped audio daemon.
          let mut request = dbus::Message::new_method_call(
            EFFECTS,
            "/in/co/funinkina/Daemon",
            "in.co.funinkina.Effects1",
            "GetBypass",
          )
          .unwrap();
          request.set_auto_start(false);
          let result = bus
            .0
            .channel()
            .send_with_reply_and_block(request, Duration::from_secs(3));
          match result {
            Ok(reply) => {
              let Some(on) = reply.get1::<bool>() else {
                return (1, String::new(), String::new());
              };
              return (
                0,
                if on {
                  "passthrough on (all effects bypassed)"
                } else {
                  "passthrough off (effects active)"
                }
                .into(),
                String::new(),
              );
            }
            Err(e)
              if matches!(
                e.name(),
                Some(
                  "org.freedesktop.DBus.Error.ServiceUnknown"
                    | "org.freedesktop.DBus.Error.NameHasNoOwner"
                )
              ) =>
            {
              // A missing daemon cannot change bypass state without first
              // acquiring its bus name. NameOwnerChanged wakes this probe.
              *event_only = true;
              return (1, String::new(), String::new());
            }
            _ => {}
          }
        }
        command(stop, 5, &["openeffectsctl", "passthrough"])
      }
      Self::Gamepads => {
        *event_only = matches!(source, Source::Gamepads(_));
        native(qs_backend::gamepads::read())
      }
      Self::Headset => crate::headset::read(Path::new("/dev"), Path::new("/sys/class"))
        .map(|devices| {
          // Only suppress periodic scans when inotify can wake us on hotplug.
          *event_only = devices.is_empty() && matches!(source, Source::Devices(_));
          native(Ok(json!({"devices":devices}).to_string()))
        })
        .unwrap_or_else(|| command(stop, 5, &["headsetcontrol", "-b", "-o", "json"])),
      Self::Power => {
        if let Source::Profile(file) = source {
          if let Ok(status) = profile(
            file,
            Path::new("/sys/firmware/acpi/platform_profile_choices"),
          ) {
            return (0, status, String::new());
          }
        }
        (1, String::new(), String::new())
      }
      Self::TimezoneSafety => {
        let bus = if let Source::Bus(bus) = source {
          Some(&bus.0)
        } else {
          None
        };
        let safe = crate::timezone::safe(bus, Some(stop));
        native(Ok(json!({"safe":safe}).to_string()))
      }
    }
  }
  pub fn run(self, control: UnixStream, out: Output) -> io::Result<()> {
    let mut source = Source::Timer;
    let mut retry_power = 5;
    let mut seq = None;
    let mut due = None;
    let mut pending = Vec::new();
    loop {
      let now = Instant::now();
      if let (Some(id), Some(deadline)) = (seq, due) {
        if now >= deadline {
          if matches!(source, Source::Timer) {
            source = self.source().unwrap_or(Source::Timer)
          }
          let mut event_only = false;
          let (code, text, error) = self.sample(&mut source, &control, &mut event_only);
          if code != 0 && matches!(source, Source::Profile(_)) {
            source = Source::Timer
          }
          out.data(Reading {
            id,
            code,
            text,
            error,
          })?;
          let seconds = match self {
            Self::System => 2,
            Self::Brightness => 5,
            Self::NightLight if matches!(source, Source::Bus(_)) && code == 0 => 30,
            Self::NightLight => 5,
            Self::Inhibitors => 30,
            Self::I3Layout | Self::I3Mode => 0,
            _ if event_only => 0,
            // Gamepads only reach this fallback when the udev monitor failed.
            Self::Headset | Self::Gamepads => 60,
            Self::Power if matches!(source, Source::Profile(_)) => {
              retry_power = 5;
              60
            }
            Self::Power => {
              let delay = retry_power;
              retry_power = (retry_power * 2).min(60);
              delay
            }
            Self::Effects if matches!(source, Source::Bus(_)) && code == 0 => 120,
            Self::Effects => 15,
            Self::TimezoneSafety => 10,
          };
          due = (seconds != 0).then(|| Instant::now() + Duration::from_secs(seconds));
          if source.drain()? {
            due = Some(Instant::now() + Duration::from_millis(150))
          }
        }
      }
      let mut fds = vec![PollFd::new(&control, PollFlags::IN)];
      match &source {
        Source::Profile(file) => fds.push(PollFd::new(file, PollFlags::PRI)),
        Source::Devices(fd) => fds.push(PollFd::new(fd, PollFlags::IN)),
        Source::Gamepads(socket) => fds.push(PollFd::new(socket, PollFlags::IN)),
        Source::Bus(bus) => fds.push(PollFd::new(bus, PollFlags::IN)),
        Source::Timer => {}
      }
      let timeout = due.map(|d| {
        d.saturating_duration_since(Instant::now())
          .try_into()
          .unwrap()
      });
      poll(&mut fds, timeout.as_ref())?;
      if fds[0].revents().intersects(PollFlags::HUP | PollFlags::ERR) {
        return Ok(());
      }
      let input = fds[0].revents().contains(PollFlags::IN);
      if fds.get(1).is_some_and(|fd| !fd.revents().is_empty()) {
        if matches!(source, Source::Profile(_)) {
          // A sysfs descriptor retains POLLPRI until the value is read again.
          source = Source::Timer;
          if seq.is_some() {
            due = Some(Instant::now() + Duration::from_millis(100))
          }
        } else if source.drain()? && seq.is_some() {
          let refresh = Instant::now() + Duration::from_millis(200);
          due = Some(due.map_or(refresh, |d| d.min(refresh)));
        }
      }
      if input {
        let mut buf = [0; 1024];
        let n = rustix::io::read(control.as_fd(), &mut buf[..])?;
        if n == 0 {
          return Ok(());
        }
        for b in &buf[..n] {
          if *b != b'\n' {
            if pending.len() >= 1024 {
              return Err(io::Error::other("Invalid probe request"));
            }
            pending.push(*b);
            continue;
          }
          let req: Value = serde_json::from_slice(&pending)?;
          pending.clear();
          let id = req["id"]
            .as_u64()
            .ok_or_else(|| io::Error::other("Missing probe sequence"))?;
          if seq.map_or(true, |last| id > last) {
            seq = Some(id);
            due = Some(Instant::now());
          }
        }
      }
    }
  }
}
