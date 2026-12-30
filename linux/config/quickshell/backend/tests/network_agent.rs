//! Exercise the actual process and wire format without touching the system bus.
use dbus::{
  arg::{PropMap, Variant},
  blocking::Connection,
  channel::Sender,
  message::MatchRule,
};
use serde_json::{json, Value};
use std::{
  collections::HashMap,
  io::{BufRead, BufReader, Write},
  process::{Child, Command, Stdio},
  sync::mpsc,
  time::Duration,
};

const AGENT: &str = "org.freedesktop.NetworkManager.SecretAgent";
const PATH: &str = "/org/freedesktop/NetworkManager/SecretAgent";
const WAIT: Duration = Duration::from_secs(5);
type Profile = HashMap<String, PropMap>;
struct Guard(Child);
impl Drop for Guard {
  fn drop(&mut self) {
    let _ = self.0.kill();
    let _ = self.0.wait();
  }
}

fn request(group: &str, flags: u32) -> (Profile, dbus::Path<'static>, String, Vec<String>, u32) {
  let mut connection = PropMap::new();
  connection.insert("uuid".into(), Variant(Box::new("fixture".to_owned())));
  connection.insert("id".into(), Variant(Box::new("Test network".to_owned())));
  let mut config = PropMap::new();
  match group {
    "802-1x" => config.insert("eap".into(), Variant(Box::new(vec!["peap".to_owned()]))),
    "vpn" => config.insert(
      "service-type".into(),
      Variant(Box::new(
        "org.freedesktop.NetworkManager.openvpn".to_owned(),
      )),
    ),
    _ => config.insert("key-mgmt".into(), Variant(Box::new("wpa-psk".to_owned()))),
  };
  (
    Profile::from([("connection".into(), connection), (group.into(), config)]),
    dbus::Path::new("/fixture").unwrap(),
    group.into(),
    vec![],
    flags,
  )
}

#[test]
fn private_agent() {
  let mut daemon = Guard(
    Command::new("dbus-daemon")
      .args(["--session", "--nofork", "--print-address=1"])
      .stdout(Stdio::piped())
      .spawn()
      .unwrap(),
  );
  let address = BufReader::new(daemon.0.stdout.take().unwrap())
    .lines()
    .next()
    .unwrap()
    .unwrap();
  let bus = Connection::new_address(&address).unwrap();
  bus
    .request_name("org.freedesktop.NetworkManager", false, false, true)
    .unwrap();
  let (tx, rx) = mpsc::channel();
  bus
    .add_match(
      MatchRule::new_method_call(),
      move |(id,): (String,), conn, msg| {
        assert_eq!(msg.member().unwrap().to_string(), "Register");
        assert_eq!(id, "org.dotfiles.Quickshell");
        tx.send(msg.sender().unwrap().to_string()).unwrap();
        conn.send(msg.method_return()).unwrap();
        true
      },
    )
    .unwrap();
  let mut child = Guard(
    Command::new(env!("CARGO_BIN_EXE_qs-backend"))
      .arg("network-agent")
      .env("DBUS_SYSTEM_BUS_ADDRESS", &address)
      .env("DBUS_SESSION_BUS_ADDRESS", &address)
      .stdin(Stdio::piped())
      .stdout(Stdio::piped())
      .spawn()
      .unwrap(),
  );
  let start = std::time::Instant::now();
  let owner = loop {
    bus.process(Duration::from_millis(100)).unwrap();
    if let Ok(name) = rx.try_recv() {
      break name;
    }
    assert!(start.elapsed() < WAIT, "Agent did not register");
  };
  let outsider = Connection::new_address(&address).unwrap();
  let rejected: Result<(Profile,), _> =
    outsider
      .with_proxy(&owner, PATH, WAIT)
      .method_call(AGENT, "GetSecrets", request("vpn", 1));
  assert_eq!(
    rejected.unwrap_err().name(),
    Some("org.freedesktop.DBus.Error.AccessDenied")
  );
  let proxy = bus.with_proxy(&owner, PATH, WAIT);
  let silent: Result<(Profile,), _> = proxy.method_call(AGENT, "GetSecrets", request("vpn", 0));
  assert!(silent.unwrap_err().name().unwrap().ends_with(".NoSecrets"));
  let mut input = child.0.stdin.take().unwrap();
  let stdout = child.0.stdout.take().unwrap();
  let mut lines = BufReader::new(stdout).lines();
  let mut pending = dbus::Message::new_method_call(&owner, PATH, AGENT, "GetSecrets").unwrap();
  pending.append_all(request("vpn", 1));
  bus.send(pending).unwrap();
  bus.channel().flush();
  let opened: Value = serde_json::from_str(&lines.next().unwrap().unwrap()).unwrap();
  let _: () = proxy
    .method_call(
      AGENT,
      "CancelGetSecrets",
      (dbus::Path::new("/fixture").unwrap(), "vpn"),
    )
    .unwrap();
  let closed: Value = serde_json::from_str(&lines.next().unwrap().unwrap()).unwrap();
  assert_eq!(closed, json!({"closed":opened["id"]}));
  let ui = std::thread::spawn(move || {
    for (i, name) in ["psk", "password", "password", "password"]
      .into_iter()
      .enumerate()
    {
      let line = lines.next().unwrap().unwrap();
      let prompt: Value = serde_json::from_str(&line).unwrap();
      assert_eq!(prompt["key"], name);
      assert_eq!(prompt["retry"], true);
      assert!(!line.contains("fixture-secret"));
      writeln!(input, "{}", json!({"id":"stale","secret":"wrong"})).unwrap();
      let secret = (i != 3).then_some("fixture-secret");
      writeln!(input, "{}", json!({"id":prompt["id"],"secret":secret})).unwrap();
      let closed: Value = serde_json::from_str(&lines.next().unwrap().unwrap()).unwrap();
      assert_eq!(closed, json!({"closed":prompt["id"]}));
    }
    input
  });
  for group in ["802-11-wireless-security", "802-1x", "vpn"] {
    let (reply,): (Profile,) = proxy
      .method_call(AGENT, "GetSecrets", request(group, 3))
      .unwrap();
    if group == "vpn" {
      let values = reply[group]["secrets"]
        .0
        .as_iter()
        .unwrap()
        .map(|v| v.as_str().unwrap())
        .collect::<Vec<_>>();
      assert_eq!(values, ["password", "fixture-secret"]);
    } else {
      let key = if group == "802-1x" { "password" } else { "psk" };
      assert_eq!(reply[group][key].0.as_str(), Some("fixture-secret"));
    }
  }
  let cancel: Result<(Profile,), _> = proxy.method_call(AGENT, "GetSecrets", request("vpn", 3));
  assert!(cancel
    .unwrap_err()
    .name()
    .unwrap()
    .ends_with(".UserCanceled"));
  drop(ui.join().unwrap());
}
