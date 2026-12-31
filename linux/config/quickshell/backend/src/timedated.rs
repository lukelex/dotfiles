//! A private queue lets cancellation drop an outstanding authorization request.
use dbus::{arg::Variant, blocking::Connection, Message, MessageType};
use rustix::event::{poll, PollFd, PollFlags};
use std::{
  io,
  os::unix::net::UnixStream,
  time::{Duration, Instant},
};

pub(crate) const TIME: &str = "org.freedesktop.timedate1";
pub(crate) const PATH: &str = "/org/freedesktop/timedate1";

pub fn installed_zone(zone: &str) -> bool {
  use std::{fs::File, io::Read, path::Path};
  let mut header = [0; 4];
  !zone.split('/').any(str::is_empty)
    && zone
      .bytes()
      .all(|b| b.is_ascii_alphanumeric() || b"_+-/".contains(&b))
    && File::open(Path::new("/usr/share/zoneinfo").join(zone))
      .and_then(|mut file| file.read_exact(&mut header))
      .is_ok()
    && header == *b"TZif"
}

pub enum Change<'a> {
  Zone(&'a str),
  Ntp(bool),
}

fn active(stop: Option<&UnixStream>) -> io::Result<()> {
  if let Some(stop) = stop {
    if poll(
      &mut [PollFd::new(stop, PollFlags::empty())],
      Some(&Default::default()),
    )? != 0
    {
      return Err(io::Error::new(
        io::ErrorKind::Interrupted,
        "Subscription closed",
      ));
    }
  }
  Ok(())
}

fn request(
  bus: &Connection,
  message: Message,
  seconds: u64,
  stop: Option<&UnixStream>,
) -> io::Result<Message> {
  active(stop)?;
  let end = Instant::now() + Duration::from_secs(seconds);
  let channel = bus.channel();
  let serial = channel
    .send(message)
    .map_err(|_| io::Error::other("Cannot send timedated request"))?;
  loop {
    active(stop)?;
    let left = end
      .checked_duration_since(Instant::now())
      .ok_or_else(|| io::Error::new(io::ErrorKind::TimedOut, "Timedated request timed out"))?;
    let wait = if stop.is_some() {
      left.min(Duration::from_millis(50))
    } else {
      left
    };
    if let Some(mut reply) = channel
      .blocking_pop_message(wait)
      .map_err(io::Error::other)?
    {
      if reply.get_reply_serial() == Some(serial) {
        reply.as_result().map_err(io::Error::other)?;
        if reply.msg_type() != MessageType::MethodReturn {
          return Err(io::Error::other("Unexpected timedated response"));
        }
        return Ok(reply);
      }
    }
  }
}

fn probe(stop: Option<&UnixStream>) -> io::Result<(Connection, String)> {
  active(stop)?;
  let bus = Connection::new_system().map_err(io::Error::other)?;
  let get = Message::new_method_call(TIME, PATH, "org.freedesktop.DBus.Properties", "Get")
    .map_err(io::Error::other)?
    .append2(TIME, "Timezone");
  let Variant(zone) = request(&bus, get, 2, stop)?
    .read1::<Variant<String>>()
    .map_err(io::Error::other)?;
  if zone.trim().is_empty() {
    return Err(io::Error::other("Missing timezone"));
  }
  Ok((bus, zone))
}

pub fn current(
  stop: Option<&UnixStream>,
  fallback: impl FnOnce() -> Option<String>,
) -> Option<String> {
  match probe(stop) {
    Ok((_, zone)) => Some(zone),
    Err(_) => {
      active(stop).ok()?;
      fallback()
    }
  }
}

pub fn set<E: From<io::Error>>(
  change: Change<'_>,
  seconds: u64,
  stop: Option<&UnixStream>,
  fallback: impl FnOnce() -> Result<(), E>,
) -> Result<(), E> {
  // Get activates timedated even when it has exited after its idle timeout.
  // Only this read may select the CLI; a lost setter reply is ambiguous.
  let Ok((bus, _)) = probe(stop) else {
    active(stop)?;
    return fallback();
  };
  let call =
    |name: &str| Message::new_method_call(TIME, PATH, TIME, name).map_err(io::Error::other);
  // Both methods take an explicit interactive polkit argument.
  let message = match change {
    Change::Zone(zone) => call("SetTimezone")?.append2(zone, true),
    Change::Ntp(enabled) => call("SetNTP")?.append2(enabled, true),
  };
  let reply = request(&bus, message, seconds, stop)?;
  if reply.iter_init().get_refarg().is_some() {
    return Err(io::Error::other("Unexpected timedated response body").into());
  }
  Ok(())
}
