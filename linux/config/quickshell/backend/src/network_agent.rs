//! One private stdin/stdout channel per shell. Only the current NM bus owner
//! may request credentials. Never forward the settings map or hints to QML.
use gio::{
  glib::{self, variant::ObjectPath, Variant},
  prelude::*,
  DBusMethodInvocation as Call,
};
use serde_json::{json, Value};
use std::{
  cell::RefCell,
  collections::HashMap,
  io::{self, Read, Write},
  process::Command,
  rc::Rc,
  time::Duration,
};

const NM: &str = "org.freedesktop.NetworkManager";
const AGENT: &str = "org.freedesktop.NetworkManager.SecretAgent";
const WIFI: &str = "802-11-wireless-security";
const EAP: &str = "802-1x";
const XML: &str = r#"<node><interface name="org.freedesktop.NetworkManager.SecretAgent">
<method name="GetSecrets"><arg type="a{sa{sv}}"/><arg type="o"/><arg type="s"/><arg type="as"/><arg type="u"/><arg type="a{sa{sv}}" direction="out"/></method>
<method name="CancelGetSecrets"><arg type="o"/><arg type="s"/></method>
<method name="SaveSecrets"><arg type="a{sa{sv}}"/><arg type="o"/></method>
<method name="DeleteSecrets"><arg type="a{sa{sv}}"/><arg type="o"/></method>
</interface></node>"#;
type Props = HashMap<String, Variant>;
type Profile = HashMap<String, Props>;
type Request = (Profile, ObjectPath, String, Vec<String>, u32);

fn field<'a>(p: &'a Profile, group: &str, key: &str) -> Option<&'a str> {
  p.get(group)?.get(key)?.str()
}

// Only handle password-based VPN plugins. Do not guess at challenge/response
// protocols or pass arbitrary plugin-supplied prompt text to the desktop.
fn key(p: &Profile, group: &str, hints: &[String]) -> Option<&'static str> {
  match group {
    WIFI if matches!(field(p, WIFI, "key-mgmt")?, "sae" | "wpa-psk") => Some("psk"),
    EAP => {
      let methods = p.get(EAP)?.get("eap")?.get::<Vec<String>>()?;
      match methods.first()?.as_str() {
        "tls" => Some("private-key-password"),
        "peap" | "ttls" | "pwd" => Some("password"),
        _ => None,
      }
    }
    "vpn" => {
      let plugin =
        field(p, "vpn", "service-type")?.strip_prefix("org.freedesktop.NetworkManager.")?;
      let name = match plugin {
        "openvpn" if hints.iter().any(|h| h == "cert-pass") => "cert-pass",
        "openvpn" | "pptp" | "l2tp" | "sstp" => "password",
        _ => return None,
      };
      hints
        .iter()
        .all(|h| h == name || h.starts_with("x-vpn-message:"))
        .then_some(name)
    }
    _ => None,
  }
}

fn flags(p: &Profile, group: &str, name: &str) -> u32 {
  let key = format!("{name}-flags");
  if group == "vpn" {
    p.get(group)
      .and_then(|v| v.get("data"))
      .and_then(Variant::get::<HashMap<String, String>>)
      .and_then(|data| data.get(&key)?.parse().ok())
      .unwrap_or(0)
  } else {
    p.get(group)
      .and_then(|v| v.get(&key))
      .and_then(Variant::get::<u32>)
      .unwrap_or(0)
  }
}

fn response(group: &str, name: &str, password: &str) -> Variant {
  let values = if group == "vpn" {
    Props::from([(
      "secrets".into(),
      HashMap::from([(name, password)]).to_variant(),
    )])
  } else {
    Props::from([(name.into(), password.to_variant())])
  };
  (Profile::from([(group.into(), values)]),).to_variant()
}

fn fail(call: Call, kind: &str) {
  call.return_dbus_error(
    &format!("{AGENT}.{kind}"),
    "Network credentials unavailable",
  )
}

// Match the freedesktop Secret Service attributes used by nm-applet.
fn vault(op: &str, uuid: &str, group: &str, name: &str, input: Option<&str>) -> Option<Vec<u8>> {
  let mut cmd = Command::new("/usr/bin/secret-tool");
  cmd.arg(op);
  if op == "store" {
    cmd.arg("--label=Network credential");
  }
  cmd.args([
    "connection-uuid",
    uuid,
    "setting-name",
    group,
    "setting-key",
    name,
  ]);
  let out = match input {
    Some(value) => crate::query::with_input(&mut cmd, 4, value.as_bytes(), None),
    None => crate::query::run(&mut cmd, 4, None),
  }
  .ok()?;
  out.status.success().then_some(out.stdout)
}

fn persist(p: &Profile, uuid: &str, delete: bool) -> bool {
  for (group, name) in [
    (WIFI, "psk"),
    (EAP, "password"),
    (EAP, "private-key-password"),
    ("vpn", "password"),
    ("vpn", "cert-pass"),
  ] {
    if !p.contains_key(group) {
      continue;
    }
    if delete {
      if flags(p, group, name) == 1 {
        vault("clear", uuid, group, name, None);
      }
      continue;
    }
    if flags(p, group, name) != 1 {
      continue;
    }
    let vpn = p[group]
      .get("secrets")
      .and_then(Variant::get::<HashMap<String, String>>);
    let secret = if group == "vpn" {
      vpn.as_ref().and_then(|v| v.get(name)).map(String::as_str)
    } else {
      field(p, group, name)
    };
    if let Some(s) = secret.filter(|s| !s.is_empty()) {
      if vault("store", uuid, group, name, Some(s)).is_none() {
        return false;
      }
    }
  }
  true
}

struct Prompt {
  id: String,
  path: ObjectPath,
  group: String,
  name: &'static str,
  call: Call,
}
#[derive(Default)]
struct State {
  owner: String,
  pending: Option<Prompt>,
}
type Shared = Rc<RefCell<State>>;

fn emit(data: Value) {
  let _ = writeln!(io::stdout().lock(), "{data}");
}
impl State {
  fn finish(&mut self, error: &str, password: Option<&str>) {
    if let Some(p) = self.pending.take() {
      emit(json!({"closed":p.id}));
      if let Some(secret) = password {
        p.call
          .return_value(Some(&response(&p.group, p.name, secret)));
      } else {
        fail(p.call, error);
      }
    }
  }
  fn answer(&mut self, data: Value) {
    let Some(prompt) = &self.pending else { return };
    if data["id"] != prompt.id {
      return;
    }
    let secret = data["secret"]
      .as_str()
      .filter(|s| !s.is_empty() && s.len() <= 4096 && !s.contains('\0'));
    self.finish("UserCanceled", secret);
  }
}

fn dispatch(state: &Shared, sender: Option<&str>, method: &str, args: Variant, call: Call) {
  let mut s = state.borrow_mut();
  if s.owner.is_empty() || sender != Some(s.owner.as_str()) {
    return call.return_dbus_error(
      "org.freedesktop.DBus.Error.AccessDenied",
      "Unauthorized sender",
    );
  }
  if method == "CancelGetSecrets" {
    if let Some((path, group)) = args.get::<(ObjectPath, String)>() {
      if s
        .pending
        .as_ref()
        .is_some_and(|p| p.path == path && p.group == group)
      {
        s.finish("AgentCanceled", None);
      }
    }
    return call.return_value(None);
  }
  if matches!(method, "SaveSecrets" | "DeleteSecrets") {
    let Some((profile, _)) = args.get::<(Profile, ObjectPath)>() else {
      return fail(call, "InvalidConnection");
    };
    let Some(uuid) = field(&profile, "connection", "uuid") else {
      return fail(call, "InvalidConnection");
    };
    if !persist(&profile, uuid, method == "DeleteSecrets") {
      return fail(call, "Failed");
    }
    return call.return_value(None);
  }
  let Some((p, path, group, hints, options)) = args.get::<Request>() else {
    return fail(call, "InvalidConnection");
  };
  let Some(uuid) = field(&p, "connection", "uuid") else {
    return fail(call, "InvalidConnection");
  };
  let Some(name) = key(&p, &group, &hints) else {
    return fail(call, "NoSecrets");
  };
  let policy = flags(&p, &group, name);
  if policy & 4 != 0 {
    return fail(call, "NoSecrets");
  }
  if policy == 1 && options & 2 == 0 {
    if let Some(secret) = vault("lookup", uuid, &group, name, None)
      .and_then(|b| String::from_utf8(b).ok())
      .filter(|s| !s.is_empty() && !s.contains('\0'))
    {
      return call.return_value(Some(&response(&group, name, &secret)));
    }
  }
  if options & 1 == 0 || s.pending.is_some() {
    return fail(call, "NoSecrets");
  }
  let id = glib::uuid_string_random().to_string();
  let label = field(&p, "connection", "id").unwrap_or("Network");
  emit(json!({"id":id,"label":label,"group":group,"key":name,"retry":options & 2 != 0}));
  s.pending = Some(Prompt {
    id: id.clone(),
    path,
    group,
    name,
    call,
  });
  let weak = Rc::downgrade(state);
  glib::timeout_add_local_once(Duration::from_secs(90), move || {
    if let Some(state) = weak.upgrade() {
      let mut s = state.borrow_mut();
      if s.pending.as_ref().is_some_and(|p| p.id == id) {
        s.finish("UserCanceled", None);
      }
    }
  });
}

pub fn run() -> io::Result<()> {
  let bus =
    gio::bus_get_sync(gio::BusType::System, gio::Cancellable::NONE).map_err(io::Error::other)?;
  let info = gio::DBusNodeInfo::for_xml(XML)
    .map_err(io::Error::other)?
    .lookup_interface(AGENT)
    .unwrap();
  let state = Shared::default();
  let requests = state.clone();
  let _object = bus
    .register_object("/org/freedesktop/NetworkManager/SecretAgent", &info)
    .method_call(move |_, sender, _, _, method, args, call| {
      dispatch(&requests, sender, method, args, call)
    })
    .build()
    .map_err(io::Error::other)?;
  let ready = state.clone();
  let gone = state.clone();
  let main = glib::MainLoop::new(None, false);
  let stop = main.clone();
  let _watch = gio::bus_watch_name_on_connection(
    &bus,
    NM,
    gio::BusNameWatcherFlags::NONE,
    move |bus, _, owner| {
      if bus
        .call_sync(
          Some(owner),
          "/org/freedesktop/NetworkManager/AgentManager",
          "org.freedesktop.NetworkManager.AgentManager",
          "Register",
          Some(&("org.dotfiles.Quickshell",).to_variant()),
          None,
          gio::DBusCallFlags::NO_AUTO_START,
          5000,
          gio::Cancellable::NONE,
        )
        .is_err()
      {
        stop.quit();
        return;
      }
      ready.borrow_mut().owner = owner.into();
    },
    move |_, _| {
      let mut s = gone.borrow_mut();
      s.owner.clear();
      s.finish("AgentCanceled", None);
    },
  );
  let quit = main.clone();
  let mut line = Vec::new();
  glib::unix_fd_add_local(
    0,
    glib::IOCondition::IN | glib::IOCondition::HUP,
    move |_, _| {
      // A single pipe read can contain multiple answers, or part of a UTF-8
      // character. Never block cancellation waiting for the rest of a line.
      let mut chunk = [0u8; 8192];
      let count = io::stdin().read(&mut chunk).unwrap_or(0);
      if count == 0 {
        quit.quit();
        return glib::ControlFlow::Break;
      }
      for &byte in &chunk[..count] {
        if byte == b'\n' {
          if let Ok(data) = serde_json::from_slice(&line) {
            state.borrow_mut().answer(data);
          }
          line.fill(0);
          line.clear();
        } else if line.len() < 16384 {
          line.push(byte);
        } else {
          quit.quit();
          return glib::ControlFlow::Break;
        }
      }
      glib::ControlFlow::Continue
    },
  );
  main.run();
  Ok(())
}
