//! Battery warning actions. Only an absent provider selects the platform helper.
use dbus::{arg::Variant, blocking::Connection, Message, MessageType};
use rustix::event::{poll, PollFd, PollFlags};
use std::{
  io,
  os::unix::net::UnixStream,
  time::{Duration, Instant},
};

const NAME: &str = "org.freedesktop.UPower.PowerProfiles";
const PATH: &str = "/org/freedesktop/UPower/PowerProfiles";
const PROPERTIES: &str = "org.freedesktop.DBus.Properties";

pub fn available(bus: &Connection) -> bool {
  owner(bus).is_ok()
}

fn owner(bus: &Connection) -> Result<String, dbus::Error> {
  let (name,) = bus
    .with_proxy(
      "org.freedesktop.DBus",
      "/org/freedesktop/DBus",
      Duration::from_secs(1),
    )
    .method_call("org.freedesktop.DBus", "GetNameOwner", (NAME,))?;
  Ok(name)
}

fn active(stop: Option<&UnixStream>) -> io::Result<()> {
  if let Some(socket) = stop {
    if poll(
      &mut [PollFd::new(socket, PollFlags::empty())],
      Some(&Default::default()),
    )? != 0
    {
      return Err(io::Error::other("Action cancelled"));
    }
  }
  Ok(())
}

// A dedicated connection lets us abandon a pending reply on client disconnect.
fn call(
  bus: &Connection,
  msg: Message,
  seconds: u64,
  stop: Option<&UnixStream>,
) -> io::Result<Message> {
  let failed = || io::Error::other("Power profile request failed");
  let channel = bus.channel();
  let deadline = Instant::now() + Duration::from_secs(seconds);
  active(stop)?;
  let serial = channel.send(msg).map_err(|_| failed())?;
  loop {
    active(stop)?;
    let mut wait = deadline
      .checked_duration_since(Instant::now())
      .ok_or_else(|| io::Error::new(io::ErrorKind::TimedOut, "Power profile request timed out"))?;
    if let Some(reply) = channel.pop_message() {
      if reply.get_reply_serial() == Some(serial) {
        return (reply.msg_type() == MessageType::MethodReturn)
          .then_some(reply)
          .ok_or_else(failed);
      }
      continue;
    }
    if stop.is_some() {
      wait = wait.min(Duration::from_millis(40));
    }
    channel.read_write(Some(wait)).map_err(|_| failed())?;
  }
}

/// None selects u_performance-profile. Once a provider is selected, even an
/// ambiguous Set failure is terminal: a second action could lower twice.
pub fn lower(apply: bool, stop: Option<&UnixStream>) -> io::Result<Option<bool>> {
  active(stop)?;
  let Ok(bus) = Connection::new_system() else {
    return Ok(None);
  };
  let name = match owner(&bus) {
    Ok(name) => name,
    Err(e) if e.name() == Some("org.freedesktop.DBus.Error.NameHasNoOwner") => return Ok(None),
    Err(_) => return Err(io::Error::other("Cannot identify power profile provider")),
  };
  let request =
    |method| Message::new_method_call(&name, PATH, PROPERTIES, method).map_err(io::Error::other);
  let get = request("Get")?.append2(NAME, "ActiveProfile");
  let reply = call(&bus, get, 3, stop)?;
  let Variant(profile) = reply.read1::<Variant<String>>().map_err(io::Error::other)?;
  let target = match profile.as_str() {
    "performance" => "balanced",
    "balanced" => "power-saver",
    _ => return Ok(Some(false)),
  };
  if apply {
    let set = request("Set")?.append3(NAME, "ActiveProfile", Variant(target));
    call(&bus, set, 5, stop)?;
  }
  Ok(Some(true))
}
