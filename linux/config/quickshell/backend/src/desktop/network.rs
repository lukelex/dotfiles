//! Observe NetworkManager over the system bus, never request secrets. Match
//! the saved family or activation path again immediately before mutation.
use super::{available, boolean, command, interface, run, text, Result};
use gio::{
  glib::{self, Uri, UriFlags, Variant},
  prelude::*,
  Settings,
};
use serde_json::{json, Value};
use std::{
  collections::HashMap,
  net::{IpAddr, Ipv4Addr, Ipv6Addr},
  time::Instant,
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
fn profiles() -> Result<Vec<Value>> {
  // A shared GIO bus can exit the entire resident process on disconnect.
  let address = gio::dbus_address_get_for_bus_sync(gio::BusType::System, gio::Cancellable::NONE)?;
  let bus = gio::DBusConnection::for_address_sync(
    &address,
    gio::DBusConnectionFlags::AUTHENTICATION_CLIENT
      | gio::DBusConnectionFlags::MESSAGE_BUS_CONNECTION,
    None,
    gio::Cancellable::NONE,
  )?;
  let start = Instant::now();
  let call = |path: &str, iface: &str, method: &str, args: Option<&Variant>| -> Result<Variant> {
    let remaining = 5000i32.saturating_sub(start.elapsed().as_millis() as i32);
    if remaining <= 0 {
      return Err("NetworkManager timed out.".into());
    }
    let response = bus.call_sync(
      Some(NM),
      path,
      iface,
      method,
      args,
      None,
      gio::DBusCallFlags::NO_AUTO_START,
      remaining,
      None::<&gio::Cancellable>,
    )?;
    response
      .try_child_value(0)
      .ok_or_else(|| "Invalid NetworkManager reply".into())
  };
  let prop = |path: &str, iface: &str, key: &str| -> Result<Variant> {
    call(
      path,
      "org.freedesktop.DBus.Properties",
      "Get",
      Some(&(iface, key).to_variant()),
    )?
    .as_variant()
    .ok_or_else(|| "Invalid property".into())
  };
  let mut active = HashMap::new();
  for path in prop(ROOT, NM, "ActiveConnections")?.iter() {
    let path = path.str().ok_or("Invalid activation path")?;
    let fields = call(
      path,
      "org.freedesktop.DBus.Properties",
      "GetAll",
      Some(&("org.freedesktop.NetworkManager.Connection.Active",).to_variant()),
    )?
    .get::<Props>()
    .ok_or("Invalid activation")?;
    active.insert(
      string(&fields, "Uuid")?.to_owned(),
      (path.to_owned(), fields),
    );
  }
  let list = call(
    "/org/freedesktop/NetworkManager/Settings",
    "org.freedesktop.NetworkManager.Settings",
    "ListConnections",
    None,
  )?;
  let mut rows = Vec::new();
  for path in list.iter() {
    let path = path.str().ok_or("Invalid connection path")?;
    let data = call(
      path,
      "org.freedesktop.NetworkManager.Settings.Connection",
      "GetSettings",
      None,
    )?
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
          dns.extend(addresses(&prop(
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
  }
  rows.sort_by_cached_key(|row| {
    (
      row["active"] != true,
      glib::casefold(row["name"].as_str().unwrap()),
    )
  });
  Ok(rows)
}
fn dns(row: &Value, args: &Value) -> Result<()> {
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
pub fn handle(action: &str, args: &Value) -> Result<Value> {
  let mut result = json!({"editor":available("nm-connection-editor"),"profiles":[],"proxy":null});
  if let Ok(rows) = profiles() {
    result["profiles"] = Value::Array(rows);
  } else {
    result["notice"] = json!("NetworkManager profiles unavailable.");
  }
  if matches!(action, "dns" | "vpn") {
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
      let (op, key, id) = if row["active"] == true {
        ("down", "apath", text(row, "activation")?)
      } else {
        ("up", "uuid", text(row, "uuid")?)
      };
      run(
        &["nmcli", "--wait", "35", "connection", op, key, id],
        40,
        &[0],
      )?;
      return handle("read", args);
    }
    dns(row, args)?;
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
