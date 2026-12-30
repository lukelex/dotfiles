//! Observe NetworkManager over the system bus, never request secrets. Match
//! the saved family or activation path again immediately before mutation.
use super::{boolean, command, interface, text, Result};
pub(super) mod wifi;
use gio::{
  glib::{self, variant::ObjectPath, Uri, UriFlags, Variant},
  prelude::*,
  Settings,
};
use serde_json::{json, Value};
use std::{
  collections::HashMap,
  net::{IpAddr, Ipv4Addr, Ipv6Addr},
  time::{Duration, Instant},
};

const NM: &str = "org.freedesktop.NetworkManager";
const ROOT: &str = "/org/freedesktop/NetworkManager";
type Props = HashMap<String, Variant>;
fn string<'a>(props: &'a Props, key: &str) -> Result<&'a str> {
  props
    .get(key)
    .and_then(Variant::str)
    .ok_or_else(|| format!("Missing network property {key}").into())
}
fn addresses(value: &Variant) -> Result<Vec<String>> {
  match value.type_().as_str() {
    "as" => Ok(value.get().ok_or("Invalid DNS data")?),
    "au" => Ok(
      value
        .get::<Vec<u32>>()
        .unwrap()
        .into_iter()
        .map(|v| Ipv4Addr::from(v.to_ne_bytes()).to_string())
        .collect(),
    ),
    "aay" => value
      .get::<Vec<Vec<u8>>>()
      .unwrap()
      .into_iter()
      .map(|octets| {
        let bytes: [u8; 16] = octets.try_into().map_err(|_| "Invalid IPv6 DNS address")?;
        Ok(Ipv6Addr::from(bytes).to_string())
      })
      .collect(),
    _ => Err("Unsupported DNS configuration".into()),
  }
}
const PROFILE: &str = "org.freedesktop.NetworkManager.Settings.Connection";
const ACTIVE: &str = "org.freedesktop.NetworkManager.Connection.Active";
const PROPERTIES: &str = "org.freedesktop.DBus.Properties";
type Profile = HashMap<String, Props>;

struct Manager {
  bus: gio::DBusConnection,
  owner: String,
  deadline: Instant,
}
impl Manager {
  fn open() -> Result<Self> {
    // A shared GIO bus can exit the entire resident process on disconnect.
    let address = gio::dbus_address_get_for_bus_sync(gio::BusType::System, gio::Cancellable::NONE)?;
    Self::connect(&address)
  }
  fn connect(address: &str) -> Result<Self> {
    let bus = gio::DBusConnection::for_address_sync(
      address,
      gio::DBusConnectionFlags::AUTHENTICATION_CLIENT
        | gio::DBusConnectionFlags::MESSAGE_BUS_CONNECTION,
      None,
      gio::Cancellable::NONE,
    )?;
    // Object paths can be reused after a daemon restart.
    let deadline = Instant::now() + Duration::from_secs(5);
    let (owner,) = bus
      .call_sync(
        Some("org.freedesktop.DBus"),
        "/org/freedesktop/DBus",
        "org.freedesktop.DBus",
        "GetNameOwner",
        Some(&(NM,).to_variant()),
        None,
        gio::DBusCallFlags::NO_AUTO_START,
        5000,
        gio::Cancellable::NONE,
      )?
      .get::<(String,)>()
      .ok_or("Missing NetworkManager owner")?;
    Ok(Self {
      bus,
      owner,
      deadline,
    })
  }
  fn request(
    &self,
    path: &str,
    iface: &str,
    method: &str,
    args: Option<&Variant>,
  ) -> Result<Variant> {
    let remaining = self
      .deadline
      .saturating_duration_since(Instant::now())
      .as_millis() as i32;
    if remaining <= 0 {
      return Err("NetworkManager timed out.".into());
    }
    Ok(self.bus.call_sync(
      Some(&self.owner),
      path,
      iface,
      method,
      args,
      None,
      gio::DBusCallFlags::NO_AUTO_START,
      remaining,
      None::<&gio::Cancellable>,
    )?)
  }
  fn call(&self, path: &str, iface: &str, method: &str, args: Option<&Variant>) -> Result<Variant> {
    self
      .request(path, iface, method, args)?
      .try_child_value(0)
      .ok_or_else(|| "Invalid NetworkManager reply".into())
  }
  fn prop(&self, path: &str, iface: &str, key: &str) -> Result<Variant> {
    self
      .call(
        path,
        "org.freedesktop.DBus.Properties",
        "Get",
        Some(&(iface, key).to_variant()),
      )?
      .as_variant()
      .ok_or_else(|| "Invalid property".into())
  }
}
struct Target {
  path: ObjectPath,
  data: Profile,
  revision: Option<u64>,
}
fn profiles(nm: &Manager, args: &Value, action: &str) -> Result<(Vec<Value>, Option<Target>)> {
  let mut target = None;
  let mut ambiguous = false;
  let mut active = HashMap::new();
  for path in nm
    .prop(ROOT, NM, "ActiveConnections")?
    .get::<Vec<ObjectPath>>()
    .ok_or("Invalid activations")?
  {
    let fields = nm
      .call(
        &path,
        "org.freedesktop.DBus.Properties",
        "GetAll",
        Some(&(ACTIVE,).to_variant()),
      )?
      .get::<Props>()
      .ok_or("Invalid activation")?;
    let uuid = string(&fields, "Uuid")?.to_owned();
    let selected = args["uuid"] == uuid;
    if active.insert(uuid, (path.to_string(), fields)).is_some() && selected {
      ambiguous = true;
    }
  }
  let list = nm.call(
    "/org/freedesktop/NetworkManager/Settings",
    "org.freedesktop.NetworkManager.Settings",
    "ListConnections",
    None,
  )?;
  let mut rows = Vec::new();
  for path in list.get::<Vec<ObjectPath>>().ok_or("Invalid profiles")? {
    let data = nm
      .call(&path, PROFILE, "GetSettings", None)?
      .get::<HashMap<String, Props>>()
      .ok_or("Invalid profile")?;
    let identity = data.get("connection").ok_or("Missing network identity")?;
    let kind = string(identity, "type")?;
    let vpn = matches!(kind, "vpn" | "wireguard");
    if !vpn && !matches!(kind, "802-3-ethernet" | "802-11-wireless") {
      continue;
    }
    let uuid = string(identity, "uuid")?;
    let connection = active.get(uuid);
    if !vpn && connection.is_none() {
      continue;
    }
    let mut dns = Vec::new();
    let mut families = Vec::new();
    for version in [4, 6] {
      if let Some((_, fields)) = connection {
        if let Some(ip) = fields
          .get(&format!("Ip{version}Config"))
          .and_then(Variant::str)
          .filter(|s| *s != "/")
        {
          dns.extend(addresses(&nm.prop(
            ip,
            &format!("{NM}.IP{version}Config"),
            "Nameservers",
          )?)?);
        }
      }
      if let Some(ip) = data.get(&format!("ipv{version}")) {
        if matches!(
          ip.get("method").and_then(Variant::str),
          Some("auto" | "manual" | "dhcp")
        ) {
          let servers = ip
            .get("dns-data")
            .or_else(|| ip.get("dns"))
            .map(addresses)
            .transpose()?
            .unwrap_or_default();
          let ignore = ip
            .get("ignore-auto-dns")
            .and_then(Variant::get::<bool>)
            .unwrap_or(false);
          families.push(json!({"version":version,"servers":servers.join(", "),"ignore":ignore}));
        }
      }
    }
    let pending = connection
      .is_some_and(|(_, fields)| fields.get("State").and_then(Variant::get::<u32>) != Some(2));
    rows.push(json!({"name":string(identity,"id")?,"uuid":uuid,"active":connection.is_some(),"pending":pending,
      "activation":connection.map(|(p,_)|p.as_str()).unwrap_or_default(),"vpn":vpn,"families":families,"dns":dns}));
    if matches!(action, "dns" | "vpn") && args["uuid"] == uuid {
      if ambiguous
        || target.is_some()
        || connection.is_some_and(|(_, fields)| {
          fields.get("Connection").and_then(Variant::str) != Some(path.as_str())
        })
      {
        return Err("Ambiguous network profile.".into());
      }
      let revision = if action == "dns" && plain(&data) && !legacy() {
        let fields = nm
          .call(&path, PROPERTIES, "GetAll", Some(&(PROFILE,).to_variant()))?
          .get::<Props>()
          .ok_or("Invalid profile properties")?;
        fields
          .get("VersionId")
          .and_then(Variant::get::<u64>)
          .filter(|v| *v > 0 && fields.get("Flags").and_then(Variant::get::<u32>) == Some(0))
      } else {
        None
      };
      target = Some(Target {
        path,
        data,
        revision,
      });
    }
  }
  rows.sort_by_cached_key(|row| {
    (
      row["active"] != true,
      glib::casefold(row["name"].as_str().unwrap()),
    )
  });
  Ok((rows, target))
}
// GetSettings omits secrets. Never replace a profile with potentially secret-bearing sections.
fn plain(data: &Profile) -> bool {
  data.keys().all(|key| {
    matches!(
      key.as_str(),
      "connection"
        | "802-3-ethernet"
        | "802-11-wireless"
        | "ipv4"
        | "ipv6"
        | "proxy"
        | "match"
        | "ethtool"
    )
  })
}
fn dns(nm: &mut Manager, mut target: Target, row: &Value, args: &Value) -> Result<()> {
  let previous = &args["previous"];
  if row["active"] != true
    || !row["families"]
      .as_array()
      .is_some_and(|rows| rows.contains(previous))
  {
    return Err("DNS settings changed. Refresh and try again.".into());
  }
  let version = previous["version"].as_u64().ok_or("Invalid family")?;
  let mut servers = Vec::new();
  for token in text(args, "servers")?
    .split(|c: char| c == ',' || c.is_whitespace())
    .filter(|s| !s.is_empty())
  {
    let addr = token
      .parse::<IpAddr>()
      .map_err(|_| format!("Enter valid IPv{version} addresses separated by commas."))?;
    if (version == 4) != addr.is_ipv4() || addr.is_unspecified() || addr.is_multicast() {
      return Err(format!("Choose an IPv{version} unicast DNS server.").into());
    }
    let server = addr.to_string();
    if !servers.contains(&server) {
      servers.push(server);
    }
  }
  let ignore = boolean(args, "ignore")?;
  if ignore && servers.is_empty() {
    return Err("Enter a server or allow automatic DNS.".into());
  }
  if let Some(revision) = target.revision {
    nm.deadline = Instant::now() + Duration::from_secs(10);
    // VersionId was read after enumeration; recheck the full snapshot under that revision.
    if nm
      .call(&target.path, PROFILE, "GetSettings", None)?
      .get::<Profile>()
      .as_ref()
      != Some(&target.data)
    {
      return Err("DNS settings changed. Refresh and try again.".into());
    }
    // NetworkManager prefers deprecated, lossy arrays when both representations
    // are supplied. Keep attributes on routes and addresses in either family.
    for family in ["ipv4", "ipv6"] {
      if let Some(ip) = target.data.get_mut(family) {
        for (old, modern) in [
          ("addresses", "address-data"),
          ("routes", "route-data"),
          ("dns", "dns-data"),
        ] {
          if ip.contains_key(modern) {
            ip.remove(old);
          }
        }
      }
    }
    let ip = target
      .data
      .get_mut(&format!("ipv{version}"))
      .ok_or("Missing IP settings")?;
    ip.remove("dns");
    ip.insert("dns-data".into(), servers.to_variant());
    ip.insert("ignore-auto-dns".into(), ignore.to_variant());
    let options = Props::from([("version-id".into(), revision.to_variant())]);
    nm.request(
      &target.path,
      PROFILE,
      "Update2",
      Some(&(target.data, 1u32, options).to_variant()),
    )?
    .get::<(Props,)>()
    .ok_or("Invalid DNS update reply")?;
    return Ok(());
  }
  command(&[
    "nmcli",
    "connection",
    "modify",
    "uuid",
    text(row, "uuid")?,
    &format!("ipv{version}.dns"),
    &servers.join(","),
    &format!("ipv{version}.ignore-auto-dns"),
    if ignore { "yes" } else { "no" },
  ])?;
  Ok(())
}
const PROTOCOLS: [&str; 4] = ["http", "https", "socks", "ftp"];
fn state(settings: &Settings) -> Value {
  let endpoints = PROTOCOLS.map(|protocol| {
    let child = settings.child(protocol);
    json!({"protocol":protocol,"host":child.string("host").as_str(),"port":child.int("port")})
  });
  json!({"mode":settings.string("mode").as_str(),"writable":settings.is_writable("mode"),"endpoints":endpoints,
    "bypass":settings.get::<Vec<String>>("ignore-hosts").join(", "),"authenticated":settings.child("http").boolean("use-authentication")})
}
fn endpoint(entry: &Value) -> Result<(&str, i32)> {
  let host = text(entry, "host")?.trim();
  if host.is_empty() {
    return Ok(("", 0));
  }
  if host.parse::<IpAddr>().is_err()
    && (host.len() > 253
      || !host.trim_end_matches('.').split('.').all(|part| {
        (1..=63).contains(&part.len())
          && !part.starts_with('-')
          && !part.ends_with('-')
          && part.bytes().all(|b| b.is_ascii_alphanumeric() || b == b'-')
      }))
  {
    return Err("Enter just a proxy hostname or IP address, without credentials.".into());
  }
  let raw = entry["port"]
    .as_str()
    .map(str::to_owned)
    .unwrap_or_else(|| entry["port"].to_string());
  let port = raw
    .parse::<u16>()
    .ok()
    .filter(|v| *v != 0 && raw.len() <= 5 && raw.bytes().all(|c| c.is_ascii_digit()))
    .ok_or("Use an unscoped host and a port from 1 to 65535.")?;
  Ok((host, i32::from(port)))
}
fn proxy(settings: &Settings, args: &Value) -> Result<()> {
  if args["previous"] != state(settings) {
    return Err("Proxy settings changed. Refresh before saving.".into());
  }
  let mode = text(args, "mode")?;
  if !settings.is_writable("mode") {
    return Err("Proxy mode unavailable.".into());
  }
  let mut changes = Vec::new();
  match mode {
    "auto" => {
      let raw = text(args, "url")?;
      let valid = !raw.chars().any(char::is_whitespace)
        && !raw.contains('\0')
        && Uri::parse(raw, UriFlags::NONE).is_ok_and(|url| {
          matches!(url.scheme().as_str(), "http" | "https")
            && url.host().is_some_and(|h| !h.is_empty())
            && url.userinfo().is_none()
            && url.port() != 0
        });
      if !valid {
        return Err("Enter an HTTP or HTTPS configuration URL without credentials.".into());
      }
      changes.push((None, "autoconfig-url", raw.to_variant()));
    }
    "manual" => {
      if settings.child("http").boolean("use-authentication") {
        return Err("Manage authenticated HTTP proxies in the native proxy settings.".into());
      }
      let mut any = false;
      for protocol in PROTOCOLS {
        let (host, port) = endpoint(&args["endpoints"][protocol])?;
        changes.push((Some(protocol), "host", host.to_variant()));
        if !host.is_empty() {
          any = true;
          changes.push((Some(protocol), "port", port.to_variant()));
        }
      }
      if !any {
        return Err("Enter at least one proxy host and port.".into());
      }
      let bypass = text(args, "bypass")?
        .split(',')
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .collect::<Vec<_>>();
      changes.push((None, "ignore-hosts", bypass.to_variant()));
    }
    "none" => {}
    _ => return Err("Proxy mode unavailable.".into()),
  }
  changes.push((None, "mode", mode.to_variant()));
  settings.delay();
  for (protocol, key, value) in changes {
    let target = protocol
      .map(|s| settings.child(s))
      .unwrap_or_else(|| settings.clone());
    if !target.is_writable(key) || target.set_value(key, &value).is_err() {
      settings.revert();
      return Err("A proxy setting is locked.".into());
    }
  }
  settings.apply();
  Settings::sync();
  Ok(())
}
fn legacy() -> bool {
  std::env::var_os("QS_NETWORK_NMCLI").as_deref() == Some(std::ffi::OsStr::new("1"))
}
fn vpn(nm: &mut Manager, target: Target, row: &Value) -> Result<()> {
  switch_profile(nm, target.path, row)
}
fn switch_profile(nm: &mut Manager, profile: ObjectPath, row: &Value) -> Result<()> {
  nm.deadline = Instant::now() + Duration::from_secs(35);
  let down = row["active"] == true;
  let activation = if down {
    let path = ObjectPath::try_from(text(row, "activation")?)?;
    nm.request(
      ROOT,
      NM,
      "DeactivateConnection",
      Some(&(path.clone(),).to_variant()),
    )?
    .get::<()>()
    .ok_or("Invalid deactivation reply")?;
    path
  } else {
    let any = ObjectPath::try_from("/")?;
    nm.call(
      ROOT,
      NM,
      "ActivateConnection",
      Some(&(profile.clone(), any.clone(), any).to_variant()),
    )?
    .get::<ObjectPath>()
    .ok_or("Invalid activation reply")?
  };
  // Activation returns before authentication. Check only during the bounded
  // operation (five reads/sec, zero idle work), including the exact profile.
  loop {
    if down {
      if !nm
        .prop(ROOT, NM, "ActiveConnections")?
        .get::<Vec<ObjectPath>>()
        .ok_or("Invalid activations")?
        .contains(&activation)
      {
        return Ok(());
      }
    } else {
      let fields = nm
        .call(
          &activation,
          PROPERTIES,
          "GetAll",
          Some(&(ACTIVE,).to_variant()),
        )?
        .get::<Props>()
        .ok_or("Invalid activation")?;
      if string(&fields, "Connection")? != profile.as_str()
        || string(&fields, "Uuid")? != text(row, "uuid")?
      {
        return Err("Connection target changed.".into());
      }
      match fields.get("State").and_then(Variant::get::<u32>) {
        Some(2) => return Ok(()),
        Some(1) => (),
        _ => return Err("Connection activation failed.".into()),
      }
    }
    std::thread::sleep(Duration::from_millis(200));
  }
}
pub fn handle(action: &str, args: &Value) -> Result<Value> {
  let mut result = json!({"profiles":[],"proxy":null});
  let mut selected = None;
  if let Ok((nm, rows, target)) = Manager::open().and_then(|nm| {
    let (rows, target) = profiles(&nm, args, action)?;
    Ok((nm, rows, target))
  }) {
    selected = target.map(|target| (nm, target));
    result["profiles"] = Value::Array(rows);
  } else {
    result["notice"] = json!("NetworkManager profiles unavailable.");
  }
  if matches!(action, "dns" | "vpn") {
    let (mut nm, target) = selected.ok_or("Connection unavailable. Refresh and try again.")?;
    let row = result["profiles"]
      .as_array()
      .unwrap()
      .iter()
      .find(|r| r["uuid"] == args["uuid"])
      .ok_or("Connection unavailable. Refresh and try again.")?;
    if action == "vpn" {
      if row["vpn"] != true || row["pending"] != false || row["activation"] != args["activation"] {
        return Err("VPN state changed. Refresh before switching.".into());
      }
      if legacy() {
        let (op, key, id) = if row["active"] == true {
          ("down", "apath", text(row, "activation")?)
        } else {
          ("up", "uuid", text(row, "uuid")?)
        };
        super::run(
          &["nmcli", "--wait", "35", "connection", op, key, id],
          40,
          &[0],
        )?;
      } else {
        vpn(&mut nm, target, row)?;
      }
      return handle("read", args);
    }
    dns(&mut nm, target, row, args)?;
    let mut next = handle("read", args)?;
    next["notice"] = json!("DNS saved. Reconnect to use the new servers.");
    return Ok(next);
  }
  if let Some((_, settings)) = interface::settings("org.gnome.system.proxy") {
    if action == "proxy" {
      proxy(&settings, args)?;
      result["notice"] = json!("Proxy settings saved.");
    }
    result["proxy"] = state(&settings);
  } else if action == "proxy" {
    return Err("GNOME proxy settings unavailable.".into());
  }
  Ok(result)
}

#[cfg(test)]
mod tests {
  use super::*;
  use std::{
    io::{BufRead, BufReader},
    process::{Child, Command, Stdio},
    sync::{Arc, Mutex},
  };

  struct Bus(Child);
  impl Drop for Bus {
    fn drop(&mut self) {
      let _ = self.0.kill();
      let _ = self.0.wait();
    }
  }
  fn path(s: &str) -> ObjectPath {
    ObjectPath::try_from(s).unwrap()
  }
  fn mock(
    reply: impl Fn(&str) -> Option<Variant> + Send + Sync + 'static,
    test: impl FnOnce(&mut Manager, &Mutex<Vec<(String, Option<Variant>)>>),
  ) {
    let mut bus = Bus(
      Command::new("dbus-daemon")
        .args(["--session", "--nofork", "--print-address=1"])
        .stdout(Stdio::piped())
        .spawn()
        .unwrap(),
    );
    let address = BufReader::new(bus.0.stdout.take().unwrap())
      .lines()
      .next()
      .unwrap()
      .unwrap();
    let server = gio::DBusConnection::for_address_sync(
      &address,
      gio::DBusConnectionFlags::AUTHENTICATION_CLIENT
        | gio::DBusConnectionFlags::MESSAGE_BUS_CONNECTION,
      None,
      gio::Cancellable::NONE,
    )
    .unwrap();
    server
      .call_sync(
        Some("org.freedesktop.DBus"),
        "/org/freedesktop/DBus",
        "org.freedesktop.DBus",
        "RequestName",
        Some(&(NM, 0u32).to_variant()),
        None,
        gio::DBusCallFlags::NONE,
        1000,
        gio::Cancellable::NONE,
      )
      .unwrap();
    let log = Arc::new(Mutex::new(Vec::new()));
    let calls = log.clone();
    server.add_filter(move |conn, msg, incoming| {
      if !incoming || msg.message_type() != gio::DBusMessageType::MethodCall {
        return Some(msg.clone());
      }
      let method = msg.member()?.to_string();
      calls.lock().ok()?.push((method.clone(), msg.body()));
      let response = if let Some(body) = reply(&method) {
        let response = msg.new_method_reply();
        response.set_body(&body);
        response
      } else {
        msg.new_method_error_literal("org.example.Denied", "Denied")
      };
      let _ = conn.send_message(&response, gio::DBusSendMessageFlags::NONE);
      None
    });
    test(&mut Manager::connect(&address).unwrap(), &log);
  }
  fn target() -> Target {
    Target {
      path: path("/saved"),
      data: Profile::from([(
        "ipv4".into(),
        Props::from([
          ("method".into(), "auto".to_variant()),
          ("dns".into(), vec![1u32].to_variant()),
        ]),
      )]),
      revision: Some(7),
    }
  }
  #[test]
  fn profile_selection_rejects_replacements_and_stale_dns() {
    for replaced in [true, false] {
      mock(
        move |method| match method {
          "Get" => Some((vec![path("/active")].to_variant(),).to_variant()),
          "GetAll" => Some(
            (Props::from([
              (
                "Connection".into(),
                path(if replaced { "/other" } else { "/saved" }).to_variant(),
              ),
              ("Uuid".into(), "uuid".to_variant()),
              ("State".into(), 2u32.to_variant()),
              ("VersionId".into(), 7u64.to_variant()),
              ("Flags".into(), 0u32.to_variant()),
            ]),)
              .to_variant(),
          ),
          "ListConnections" => Some((vec![path("/saved")],).to_variant()),
          "GetSettings" => {
            let mut data = target().data;
            data.insert(
              "connection".into(),
              Props::from([
                ("type".into(), "802-3-ethernet".to_variant()),
                ("id".into(), "example".to_variant()),
                ("uuid".into(), "uuid".to_variant()),
              ]),
            );
            Some((data,).to_variant())
          }
          _ => None,
        },
        |nm, calls| {
          let mut args = json!({"uuid":"uuid","servers":"192.0.2.2","ignore":true});
          let result = profiles(nm, &args, "dns");
          if replaced {
            assert!(result.is_err());
            return;
          }
          let (rows, selected) = result.unwrap();
          let mut selected = selected.unwrap();
          assert_eq!(selected.revision, Some(7));
          args["previous"] = rows[0]["families"][0].clone();
          selected.data.remove("ipv4");
          assert!(dns(nm, selected, &rows[0], &args)
            .unwrap_err()
            .to_string()
            .contains("changed"));
          assert!(!calls
            .lock()
            .unwrap()
            .iter()
            .any(|(method, _)| method == "Update2"));
        },
      );
    }
  }
  #[test]
  fn dns_preserves_settings_and_guards_revision() {
    for key in [
      "vpn",
      "wireguard",
      "802-1x",
      "802-11-wireless-security",
      "unknown",
    ] {
      assert!(!plain(&Profile::from([(key.into(), Props::new())])));
    }
    mock(
      |method| match method {
        "GetSettings" => Some((target().data,).to_variant()),
        "Update2" => Some((Props::new(),).to_variant()),
        _ => None,
      },
      |nm, calls| {
        let row = json!({"active":true,"families":[{"version":4}]});
        let args = json!({"previous":{"version":4},"servers":"192.0.2.1,192.0.2.1","ignore":true});
        assert!(dns(nm, target(), &row, &json!({"previous":{"version":6}})).is_err());
        dns(nm, target(), &row, &args).unwrap();
        let log = calls.lock().unwrap();
        assert_eq!(log.len(), 2);
        let (data, flags, opts) = log[1]
          .1
          .as_ref()
          .unwrap()
          .get::<(Profile, u32, Props)>()
          .unwrap();
        assert_eq!(flags, 1);
        assert_eq!(opts["version-id"], 7u64.to_variant());
        assert_eq!(data["ipv4"]["method"], "auto".to_variant());
        assert_eq!(data["ipv4"]["dns-data"], vec!["192.0.2.1"].to_variant());
        assert!(!data["ipv4"].contains_key("dns"));
      },
    );
  }
  #[test]
  #[ignore = "isolated dispatch benchmark"]
  fn benchmark_disconnect() {
    let child = std::env::var_os("BENCH_CHILD").is_some();
    mock(
      |method| match method {
        "DeactivateConnection" => Some(().to_variant()),
        "Get" => Some((Vec::<ObjectPath>::new().to_variant(),).to_variant()),
        _ => None,
      },
      |nm, calls| {
        let row = json!({"active":true,"activation":"/active"});
        for _ in 0..500 {
          if child {
            super::super::run(
              &[
                "/usr/bin/true",
                "--wait",
                "35",
                "connection",
                "down",
                "apath",
                "/active",
              ],
              40,
              &[0],
            )
            .unwrap();
          } else {
            vpn(nm, target(), &row).unwrap();
            calls.lock().unwrap().clear();
          }
        }
      },
    );
  }
  #[test]
  fn vpn_confirms_identity_and_never_retries() {
    for state in [None, Some(2u32), Some(4)] {
      mock(
        move |method| match method {
          "ActivateConnection" => state.map(|_| (path("/active"),).to_variant()),
          "GetAll" => Some(
            (Props::from([
              ("Connection".into(), path("/saved").to_variant()),
              ("Uuid".into(), "uuid".to_variant()),
              ("State".into(), state?.to_variant()),
            ]),)
              .to_variant(),
          ),
          _ => None,
        },
        |nm, calls| {
          assert_eq!(
            vpn(nm, target(), &json!({"active":false,"uuid":"uuid"})).is_ok(),
            state == Some(2)
          );
          let log = calls.lock().unwrap();
          assert_eq!(log.len(), if state.is_some() { 2 } else { 1 });
          assert_eq!(
            log[0].1,
            Some((path("/saved"), path("/"), path("/")).to_variant())
          );
        },
      );
    }
    mock(
      |method| match method {
        "DeactivateConnection" => Some(().to_variant()),
        "Get" => Some((vec![path("/other")].to_variant(),).to_variant()),
        _ => None,
      },
      |nm, calls| {
        vpn(nm, target(), &json!({"active":true,"activation":"/active"})).unwrap();
        assert_eq!(
          calls.lock().unwrap()[0].1,
          Some((path("/active"),).to_variant())
        );
        nm.deadline = Instant::now();
        assert!(nm.request(ROOT, NM, "ActivateConnection", None).is_err());
        assert_eq!(calls.lock().unwrap().len(), 2);
      },
    );
  }
}
