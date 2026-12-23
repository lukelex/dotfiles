use dbus::{arg::Variant, blocking::Connection, Message, MessageType};
use qs_backend::power_profiles::{available, lower};
use std::{env, os::unix::net::UnixStream, process::Command, thread, time::Duration};

const NAME: &str = "org.freedesktop.UPower.PowerProfiles";

fn next(bus: &Connection, method: &str) -> Message {
  loop {
    let msg = bus
      .channel()
      .blocking_pop_message(Duration::from_secs(2))
      .unwrap()
      .unwrap();
    if msg.msg_type() != MessageType::MethodCall {
      continue;
    }
    assert_eq!(
      msg.path().unwrap().to_string(),
      "/org/freedesktop/UPower/PowerProfiles"
    );
    assert_eq!(
      msg.interface().unwrap().to_string(),
      "org.freedesktop.DBus.Properties"
    );
    assert_eq!(msg.member().unwrap().to_string(), method);
    assert_eq!(msg.read2::<&str, &str>().unwrap(), (NAME, "ActiveProfile"));
    return msg;
  }
}

fn reply(bus: &Connection, msg: Message) {
  bus.channel().send(msg).unwrap();
  bus.channel().flush();
}

#[test]
fn private_profiles() {
  if env::var("QS_PRIVATE_PROFILES").as_deref() == Ok("1") {
    return fixture();
  }
  assert!(Command::new("dbus-run-session")
    .env_clear()
    .arg("--")
    .arg(env::current_exe().unwrap())
    .args(["--exact", "private_profiles"])
    .env("QS_PRIVATE_PROFILES", "1")
    .status()
    .unwrap()
    .success());
}

fn fixture() {
  assert_eq!(env::var("QS_PRIVATE_PROFILES").unwrap(), "1");
  env::set_var(
    "DBUS_SYSTEM_BUS_ADDRESS",
    env::var("DBUS_SESSION_BUS_ADDRESS").unwrap(),
  );
  let bus = Connection::new_system().unwrap();
  assert!(!available(&bus));
  assert_eq!(lower(true, None).unwrap(), None);
  bus.request_name(NAME, false, false, true).unwrap();
  assert!(available(&bus));
  for (profile, apply, target) in [
    ("performance", false, Some("balanced")),
    ("performance", true, Some("balanced")),
    ("balanced", true, Some("power-saver")),
    ("power-saver", true, None),
    ("unknown", true, None),
  ] {
    let worker = thread::spawn(move || lower(apply, None));
    reply(
      &bus,
      next(&bus, "Get").method_return().append1(Variant(profile)),
    );
    if let (true, Some(target)) = (apply, target) {
      let set = next(&bus, "Set");
      assert_eq!(
        set.read3::<&str, &str, Variant<&str>>().unwrap().2 .0,
        target
      );
      reply(&bus, set.method_return());
    }
    assert_eq!(worker.join().unwrap().unwrap(), Some(target.is_some()));
  }
  let worker = thread::spawn(|| lower(true, None));
  reply(
    &bus,
    next(&bus, "Get")
      .method_return()
      .append1(Variant("balanced")),
  );
  let set = next(&bus, "Set");
  reply(
    &bus,
    set.error(&"org.freedesktop.DBus.Error.AccessDenied".into(), c"denied"),
  );
  assert!(worker.join().unwrap().is_err());
  for during_set in [false, true] {
    let (client, stop) = UnixStream::pair().unwrap();
    let worker = thread::spawn(move || lower(true, Some(&stop)));
    let get = next(&bus, "Get");
    if during_set {
      reply(&bus, get.method_return().append1(Variant("performance")));
      next(&bus, "Set");
    }
    drop(client);
    assert_eq!(
      worker.join().unwrap().unwrap_err().to_string(),
      "Action cancelled"
    );
  }
}
