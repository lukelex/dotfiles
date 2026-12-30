use super::*;

const SETTINGS: &str = "/org/freedesktop/NetworkManager/Settings";
const API: &str = "org.freedesktop.NetworkManager.Settings";
const WIFI: &str = "802-11-wireless";

fn profile(args: &Value, uuid: &str) -> Result<Profile> {
  let name = text(args, "ssid")?;
  if !(1..=32).contains(&name.len()) || name.contains('\0') {
    return Err("Enter a network name of 1–32 bytes.".into());
  }
  let mut data = Profile::from([
    (
      "connection".into(),
      Props::from([
        ("type".into(), WIFI.to_variant()),
        ("id".into(), name.to_variant()),
        ("uuid".into(), uuid.to_variant()),
        (
          "permissions".into(),
          vec![format!("user:{}:", glib::user_name().to_string_lossy())].to_variant(),
        ),
      ]),
    ),
    (
      WIFI.into(),
      Props::from([
        ("ssid".into(), name.as_bytes().to_variant()),
        ("hidden".into(), boolean(args, "hidden")?.to_variant()),
      ]),
    ),
  ]);
  let mode = text(args, "mode")?;
  let mut security = Props::new();
  let key = match mode {
    "open" => return Ok(data),
    "owe" => "owe",
    "wpa-psk" | "sae" => {
      let password = text(args, "password")?;
      if !(8..=63).contains(&password.len()) || password.contains('\0') {
        return Err("Enter a password of 8–63 bytes.".into());
      }
      security.insert("psk".into(), password.to_variant());
      mode
    }
    "peap" | "ttls" | "tls" => {
      let mut auth = Props::from([("eap".into(), vec![mode].to_variant())]);
      for field in ["identity", "domain-suffix-match"] {
        let value = text(args, field)?.trim();
        if value.is_empty() || value.contains('\0') {
          return Err("Enter the identity and authentication server domain.".into());
        }
        auth.insert(field.into(), value.to_variant());
      }
      let domain = string(&auth, "domain-suffix-match")?;
      if !domain.contains('.')
        || !domain
          .split('.')
          .all(|s| !s.is_empty() && s.bytes().all(|b| b.is_ascii_alphanumeric() || b == b'-'))
      {
        return Err("Enter a server domain such as radius.example.org.".into());
      }
      for field in ["ca-cert", "client-cert", "private-key"] {
        if mode != "tls" && field != "ca-cert" {
          continue;
        }
        let path = text(args, field)?.trim();
        if path.is_empty() && field == "ca-cert" {
          auth.insert("system-ca-certs".into(), true.to_variant());
        } else {
          if !path.starts_with('/') || !std::path::Path::new(path).is_file() {
            return Err(format!("Enter an absolute file path for {field}.").into());
          }
          auth.insert(
            field.into(),
            format!("file://{path}\0").as_bytes().to_variant(),
          );
        }
      }
      let password = text(args, "password")?;
      if password.contains('\0') || (mode != "tls" && password.is_empty()) {
        return Err("Enter a valid password.".into());
      }
      if mode != "tls" {
        auth.insert("phase2-auth".into(), "mschapv2".to_variant());
        auth.insert("password".into(), password.to_variant());
      } else if !password.is_empty() {
        auth.insert("private-key-password".into(), password.to_variant());
      }
      data.insert("802-1x".into(), auth);
      "wpa-eap"
    }
    _ => return Err("Unsupported Wi-Fi security.".into()),
  };
  security.insert("key-mgmt".into(), key.to_variant());
  data.insert("802-11-wireless-security".into(), security);
  Ok(data)
}

fn rows(nm: &Manager) -> Result<Vec<Value>> {
  let paths = nm
    .call(SETTINGS, API, "ListConnections", None)?
    .get::<Vec<ObjectPath>>()
    .ok_or("Invalid profiles")?;
  let mut rows = vec![];
  for path in paths {
    let data = nm
      .call(&path, PROFILE, "GetSettings", None)?
      .get::<Profile>()
      .ok_or("Invalid profile")?;
    let Some(wifi) = data.get(WIFI) else { continue };
    let id = data.get("connection").ok_or("Missing identity")?;
    if string(id, "type")? != WIFI {
      continue;
    }
    let uuid = string(id, "uuid")?;
    rows.push(json!({
      "uuid":uuid, "label":format!("{} · {}",string(id,"id")?,uuid.chars().take(8).collect::<String>()),
      "auto":id.get("autoconnect").and_then(Variant::get::<bool>).unwrap_or(true),
      "hidden":wifi.get("hidden").and_then(Variant::get::<bool>).unwrap_or(false),
    }));
  }
  Ok(rows)
}

pub(in crate::desktop) fn handle(action: &str, args: &Value) -> Result<Value> {
  let mut nm = Manager::open()?;
  if action == "join" {
    let uuid = glib::uuid_string_random();
    let data = profile(args, &uuid)?;
    let path = nm
      .call(SETTINGS, API, "AddConnection", Some(&(data,).to_variant()))
      .map_err(|_| "Could not save the network. Check permissions and security settings.")?
      .get::<ObjectPath>()
      .ok_or("Invalid saved profile path.")?;
    // Activation is separate: a failed join still leaves an editable saved profile.
    let connected = switch_profile(&mut nm, path, &json!({"uuid":uuid.as_str()})).is_ok();
    return Ok(
      json!({"saved":true,"notice":if connected {"Connected."} else {"Saved, but connection failed. Check the credentials and signal before reconnecting."}}),
    );
  }
  let profiles = rows(&nm)?;
  match action {
    "read" => Ok(json!({"profiles":profiles})),
    "edit" => {
      let previous = &args["previous"];
      if !profiles.contains(previous) {
        return Err("Profile changed. Refresh and try again.".into());
      }
      let uuid = text(previous, "uuid")?;
      let mut changes = vec![
        "nmcli",
        "connection",
        "modify",
        "uuid",
        uuid,
        "connection.autoconnect",
        if boolean(args, "auto")? { "yes" } else { "no" },
        "802-11-wireless.hidden",
        if boolean(args, "hidden")? {
          "yes"
        } else {
          "no"
        },
      ];
      let address = text(args, "address")?.trim();
      let gateway = text(args, "gateway")?.trim();
      match text(args, "ip")? {
        "keep" => (),
        "auto" => changes.extend([
          "ipv4.method",
          "auto",
          "ipv4.addresses",
          "",
          "ipv4.gateway",
          "",
        ]),
        "manual" => {
          let (host, bits) = address
            .split_once('/')
            .ok_or("Use an IPv4 address with prefix, e.g. 192.168.1.20/24.")?;
          if host.parse::<Ipv4Addr>().is_err()
            || !matches!(bits.parse::<u8>(), Ok(1..=32))
            || (!gateway.is_empty() && gateway.parse::<Ipv4Addr>().is_err())
          {
            return Err("Invalid IPv4 address, prefix or gateway.".into());
          }
          changes.extend([
            "ipv4.method",
            "manual",
            "ipv4.addresses",
            address,
            "ipv4.gateway",
            gateway,
          ]);
        }
        _ => return Err("Invalid IPv4 method.".into()),
      }
      command(&changes)?;
      Ok(json!({"saved":true,"notice":"Profile saved. Reconnect to apply IP changes."}))
    }
    _ => Err("Invalid Wi-Fi action.".into()),
  }
}

#[cfg(test)]
mod tests {
  use super::*;
  #[test]
  fn hidden_profile() {
    let mut args = json!({"ssid":" Café ", "hidden":true,"mode":"open"});
    let data = profile(&args, "id").unwrap();
    assert_eq!(
      data[WIFI]["ssid"].get::<Vec<u8>>().unwrap(),
      " Café ".as_bytes()
    );
    assert_eq!(data[WIFI]["hidden"].get::<bool>(), Some(true));
    assert!(!data.contains_key("802-11-wireless-security"));
    args["mode"] = json!("sae");
    args["password"] = json!("short");
    assert!(profile(&args, "id").is_err());
    args["password"] = json!("test-only");
    assert_eq!(
      profile(&args, "id").unwrap().to_variant().type_().as_str(),
      "a{sa{sv}}"
    );
    args["ssid"] = json!("é".repeat(17));
    assert!(profile(&args, "id").is_err());
  }
  #[test]
  fn enterprise_requires_server_validation() {
    let mut args = json!({"ssid":"test","hidden":false,"mode":"peap","password":"example","identity":"user","ca-cert":"","domain-suffix-match":""});
    assert!(profile(&args, "id").is_err());
    args["domain-suffix-match"] = json!("radius.example.org");
    let data = profile(&args, "id").unwrap();
    assert_eq!(data["802-1x"]["system-ca-certs"].get::<bool>(), Some(true));
    assert_eq!(data["802-1x"]["phase2-auth"].str(), Some("mschapv2"));
  }
}
