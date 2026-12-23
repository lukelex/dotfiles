use crate::bus::Bus;
use dbus::{
  arg::{prop_cast, PropMap, Variant},
  blocking::BlockingSender,
  channel::BusType,
  Message, Path,
};
use rustix::{
  event::{poll, PollFd, PollFlags},
  fs::inotify::{self, CreateFlags, WatchFlags},
};
use std::{
  collections::HashMap,
  fs,
  io::{self, Read, Write},
  time::Duration,
};

const SERVICE: &str = "org.freedesktop.UDisks2";
const ROOT: &str = "/org/freedesktop/UDisks2";
const FILESYSTEM: &str = "org.freedesktop.UDisks2.Filesystem";
type Objects = HashMap<Path<'static>, HashMap<String, PropMap>>;

#[derive(PartialEq, Eq, Debug)]
struct Volume {
  drive: String,
  detected: u64,
  uuid: String,
}

type Inventory = HashMap<String, (Volume, bool)>;

fn volume(objects: &Objects, path: &Path<'static>) -> Option<(Volume, bool)> {
  let interfaces = objects.get(path)?;
  let block = interfaces.get("org.freedesktop.UDisks2.Block")?;
  let points = &interfaces.get(FILESYSTEM)?.get("MountPoints")?.0;
  let drive = prop_cast::<Path>(block, "Drive")?;
  let info = objects.get(drive)?.get("org.freedesktop.UDisks2.Drive")?;
  if !path.starts_with("/org/freedesktop/UDisks2/block_devices/")
    || !interfaces.contains_key("org.freedesktop.UDisks2.Partition")
    || prop_cast::<String>(info, "ConnectionBus")? != "usb"
    || prop_cast::<String>(block, "IdUsage")? != "filesystem"
    || *prop_cast::<bool>(block, "HintIgnore")?
    || *prop_cast::<bool>(block, "HintSystem")?
    || !*prop_cast::<bool>(block, "HintAuto")?
    || points.signature() != "aay"
  {
    return None;
  }
  Some((
    Volume {
      drive: drive.to_string(),
      detected: *prop_cast(info, "TimeMediaDetected")?,
      uuid: prop_cast::<String>(block, "IdUUID")?.clone(),
    },
    points.as_iter()?.next().is_none(),
  ))
}

fn inventory(bus: &Bus) -> io::Result<(String, Inventory)> {
  let request = Message::new_method_call(
    SERVICE,
    ROOT,
    "org.freedesktop.DBus.ObjectManager",
    "GetManagedObjects",
  )
  .unwrap();
  let reply = bus
    .0
    .send_with_reply_and_block(request, Duration::from_secs(4))
    .map_err(io::Error::other)?;
  let owner = reply
    .sender()
    .ok_or_else(|| io::Error::other("Missing UDisks owner"))?
    .to_string();
  let objects: Objects = reply.read1().map_err(io::Error::other)?;
  let volumes = objects
    .keys()
    .filter_map(|path| Some((path.to_string(), volume(&objects, path)?)))
    .collect();
  Ok((owner, volumes))
}

fn mount(
  bus: &Bus,
  owner: &str,
  current: &Inventory,
  previous: &Inventory,
  file: Option<&std::path::Path>,
) -> io::Result<()> {
  let mut failure = None;
  for (path, (id, empty)) in current {
    // Mounted volumes remain in the baseline across manual unmounts.
    if !empty || previous.get(path).is_some_and(|(old, _)| old == id) {
      continue;
    }
    // Revalidate after earlier, potentially slow Mount calls. Address the
    // unique owner so a daemon restart cannot redirect an outstanding call.
    let (sender, fresh) = inventory(bus)?;
    if sender != owner || fresh.get(path) != current.get(path) {
      continue;
    }
    if let Some(file) = file {
      check_owner(file)?;
    }
    let proxy = bus
      .0
      .with_proxy(owner, path.as_str(), Duration::from_secs(15));
    let options = HashMap::from([("auth.no_user_interaction", Variant(true))]);
    let result: Result<(String,), _> = proxy.method_call(FILESYSTEM, "Mount", (options,));
    if let Err(error) = result {
      failure = Some(io::Error::other(error));
    }
  }
  failure.map_or(Ok(()), Err)
}

pub(super) fn attached() -> io::Result<()> {
  let bus = Bus::connect(BusType::System, &[])?;
  let (owner, current) = inventory(&bus)?;
  mount(&bus, &owner, &current, &Inventory::new(), None)
}

fn check_owner(file: &std::path::Path) -> io::Result<()> {
  if fs::read_to_string(file)?.trim() != std::process::id().to_string() {
    return Err(io::Error::other("USB automounter replaced"));
  }
  Ok(())
}

pub(super) fn watch(file: &std::path::Path) -> io::Result<()> {
  let mut go = [0];
  io::stdin().read_exact(&mut go)?;
  if go != [b'G'] {
    return Err(io::Error::other("Invalid automount handshake"));
  }
  // The legacy implementation unlinks the PID file before taking over.
  let notify = inotify::init(CreateFlags::CLOEXEC)?;
  inotify::add_watch(
    &notify,
    file,
    WatchFlags::DELETE_SELF | WatchFlags::MOVE_SELF | WatchFlags::MODIFY,
  )?;
  check_owner(file)?;
  let bus = Bus::connect(BusType::System, &[
    "type='signal',sender='org.freedesktop.UDisks2',interface='org.freedesktop.DBus.ObjectManager'",
    "type='signal',sender='org.freedesktop.UDisks2',interface='org.freedesktop.DBus.Properties',path_namespace='/org/freedesktop/UDisks2'",
    "type='signal',sender='org.freedesktop.DBus',member='NameOwnerChanged',arg0='org.freedesktop.UDisks2'",
  ])?;
  let (mut owner, mut previous) = inventory(&bus)?;
  io::stdout().write_all(b"R")?;
  io::stdout().flush()?;
  loop {
    // Blocking calls may leave signals queued inside libdbus.
    if bus.signals_matching(|msg| {
      matches!(
        msg.member().as_deref(),
        Some("InterfacesAdded" | "InterfacesRemoved" | "PropertiesChanged")
      ) || (msg.member().as_deref() == Some("NameOwnerChanged")
        && msg
          .read3::<String, String, String>()
          .is_ok_and(|(_, _, new)| !new.is_empty()))
    })? {
      let Ok((sender, current)) = inventory(&bus) else {
        continue;
      };
      if owner == sender {
        // A denied mount must not trigger a retry loop or stop the worker.
        let _ = mount(&bus, &sender, &current, &previous, Some(file));
      }
      owner = sender;
      previous = current;
      continue;
    }
    let mut fds = [
      PollFd::new(&notify, PollFlags::IN),
      PollFd::new(&bus, PollFlags::IN),
    ];
    poll(&mut fds, None)?;
    if !fds[0].revents().is_empty() {
      return Ok(());
    }
  }
}
