use crate::bus::Bus;
use dbus::{
  arg::{prop_cast, PropMap},
  blocking::BlockingSender,
  channel::BusType,
  Message, Path,
};
use std::{collections::HashMap, io, time::Duration};

pub(super) const FILESYSTEM: &str = "org.freedesktop.UDisks2.Filesystem";
pub(super) type Objects = HashMap<Path<'static>, HashMap<String, PropMap>>;

pub(super) fn objects(bus: &Bus) -> io::Result<(String, Objects)> {
  let request = Message::new_method_call(
    "org.freedesktop.UDisks2",
    "/org/freedesktop/UDisks2",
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
    .filter(|name| name.starts_with(':'))
    .ok_or_else(|| io::Error::other("Missing UDisks owner"))?
    .to_string();
  Ok((owner, reply.read1().map_err(io::Error::other)?))
}

pub(super) struct Target {
  bus: Bus,
  owner: String,
  object: Path<'static>,
}

pub(super) fn lookup(path: &str) -> io::Result<Option<Target>> {
  // Only transport/discovery failure permits the legacy command. A successful
  // inventory with a missing or ambiguous block must fail closed.
  let Ok(bus) = Bus::connect(BusType::System, &[]) else {
    return Ok(None);
  };
  let Ok((owner, objects)) = objects(&bus) else {
    return Ok(None);
  };
  let mut matches = objects.into_iter().filter(|(object, interfaces)| {
    object.starts_with("/org/freedesktop/UDisks2/block_devices/")
      && interfaces.contains_key(FILESYSTEM)
      && interfaces
        .get("org.freedesktop.UDisks2.Block")
        .and_then(|block| prop_cast::<Vec<u8>>(block, "Device"))
        .is_some_and(|device| device.strip_suffix(&[0]) == Some(path.as_bytes()))
  });
  match (matches.next(), matches.next()) {
    (Some((object, _)), None) => Ok(Some(Target { bus, owner, object })),
    _ => Err(io::Error::other("USB volume is no longer available.")),
  }
}

impl Target {
  pub(super) fn apply(self, action: &str, path: &str) -> io::Result<String> {
    let proxy = self
      .bus
      .0
      .with_proxy(self.owner, self.object, Duration::from_secs(45));
    // Empty options allow UDisks to request polkit interaction for manual
    // actions. Never retry an error: even a lost reply may mean success.
    let args = (PropMap::new(),);
    if action == "mount" {
      let (point,): (String,) = proxy
        .method_call(FILESYSTEM, "Mount", args)
        .map_err(io::Error::other)?;
      Ok(format!("Mounted {path} at {point}"))
    } else {
      let (): () = proxy
        .method_call(FILESYSTEM, "Unmount", args)
        .map_err(io::Error::other)?;
      Ok(format!("Unmounted {path}"))
    }
  }
}
