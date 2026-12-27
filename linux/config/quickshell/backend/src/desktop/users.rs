use super::{available, fs, json, run, text, Result, Value};
use std::path::Path;

fn valid(name: &str) -> bool {
  name.len() <= 32
    && name.starts_with(|c: char| c.is_ascii_lowercase() || c == '_')
    && name
      .bytes()
      .all(|c| c.is_ascii_lowercase() || c.is_ascii_digit() || b"_-".contains(&c))
}

fn accounts(passwd: &str, groups: &str, current: u32) -> Vec<Value> {
  let wheel = groups.lines().find_map(|line| {
    let mut fields = line.split(':');
    (fields.next()? == "wheel").then_some(())?;
    Some((fields.nth(1)?.parse::<u32>().ok()?, fields.next()?))
  });
  passwd
    .lines()
    .filter_map(|line| {
      let [name, _, uid, gid, info, home, shell] = &line.split(':').collect::<Vec<_>>()[..] else {
        return None;
      };
      let uid = uid.parse::<u32>().ok()?;
      let gid = gid.parse::<u32>().ok()?;
      if !(1000..=60000).contains(&uid)
        || matches!(shell.rsplit('/').next(), Some("false" | "nologin"))
      {
        return None;
      }
      Some(json!({
        "name": name, "uid": uid, "current": uid == current,
        "fullName": info.split(',').next(), "home": home, "supported": valid(name),
        "wheel": wheel.map(|(id, members)| gid == id || members.split(',').any(|m| m == *name)),
        "primary": wheel.is_some_and(|(id, _)| id == gid)
      }))
    })
    .collect()
}

fn read() -> Result<Vec<Value>> {
  Ok(accounts(
    &fs::read_to_string("/etc/passwd")?,
    &fs::read_to_string("/etc/group")?,
    rustix::process::getuid().as_raw(),
  ))
}

fn operation<'a>(action: &str, args: &'a Value, users: &[Value]) -> Result<Vec<&'a str>> {
  let name = text(args, "name")?;
  if !valid(name) {
    return Err("Invalid username.".into());
  }
  let user = users.iter().find(|u| u["name"] == name);
  if action == "create" {
    if user.is_some() {
      return Err("That account already exists.".into());
    }
    return Ok(vec!["/usr/bin/useradd", "-m", "-s", "/bin/bash", name]);
  }
  let user = user
    .filter(|u| u["uid"] == args["uid"] && u["current"] == false)
    .ok_or("Account unavailable or changed. Refresh and try again.")?;
  match action {
    "remove" => Ok(vec!["/usr/bin/userdel", name]),
    "grant" if user["wheel"] == false => Ok(vec!["/usr/bin/gpasswd", "-a", name, "wheel"]),
    "revoke" if user["wheel"] == true && user["primary"] == false => {
      Ok(vec!["/usr/bin/gpasswd", "-d", name, "wheel"])
    }
    _ => Err("Unsupported account change. Refresh and try again.".into()),
  }
}

fn profile_target<'a>(args: &Value, users: &'a [Value]) -> Result<&'a Value> {
  let name = text(args, "name")?;
  let display = text(args, "display")?;
  if display.len() > 128 || display.contains([',', ':']) || display.chars().any(char::is_control) {
    return Err("Use up to 128 bytes without commas, colons or control characters.".into());
  }
  users
    .iter()
    .find(|u| valid(name) && u["name"] == name && u["uid"] == args["uid"])
    .ok_or_else(|| "Account changed. Refresh and try again.".into())
}

fn save_profile(args: &Value, users: &[Value]) -> Result<()> {
  use super::{Connection, Duration, Properties};
  let picture = text(args, "picture")?;
  let staged = match picture {
    "keep" | "clear" => None,
    file
      if file.starts_with("qs-avatar-")
        && file.ends_with(".png")
        && !file.contains('/')
        && file.len() < 100 =>
    {
      let dir = std::env::var_os("XDG_RUNTIME_DIR").ok_or("Missing runtime directory")?;
      Some(tempfile::TempPath::try_from_path(
        Path::new(&dir).join(file),
      )?)
    }
    _ => return Err("Invalid picture.".into()),
  };
  let user = profile_target(args, users)?;
  let bus = Connection::new_system()?;
  let service = "org.freedesktop.Accounts";
  let iface = "org.freedesktop.Accounts.User";
  let (path,): (dbus::Path<'static>,) = bus
    .with_proxy(service, "/org/freedesktop/Accounts", Duration::from_secs(5))
    .method_call(service, "FindUserById", (user["uid"].as_i64().unwrap(),))
    .map_err(|e| match e.name() {
      Some("org.freedesktop.DBus.Error.ServiceUnknown") => {
        "Install accountsservice to edit profiles.".to_owned()
      }
      _ => e.to_string(),
    })?;
  let account = bus.with_proxy(service, path, Duration::from_secs(60));
  let login: String = account.get(iface, "UserName")?;
  if login != user["name"] {
    return Err("Account changed. Refresh and try again.".into());
  }
  let display = text(args, "display")?.trim();
  let renamed = display != user["fullName"];
  if renamed {
    let (): () = account.method_call(iface, "SetRealName", (display,))?;
  }
  if picture != "keep" {
    let file = staged.as_ref().and_then(|p| p.to_str()).unwrap_or("");
    let result: std::result::Result<(), _> = account.method_call(iface, "SetIconFile", (file,));
    if let Err(e) = result {
      let status = if renamed { "Name saved. " } else { "" };
      return Err(format!("{status}Picture not saved: {e}").into());
    }
  }
  Ok(())
}

pub(super) fn handle(action: &str, args: &Value) -> Result<Value> {
  let mut users = read()?;
  let mut notice = "";
  if action == "profile" {
    save_profile(args, &users)?;
    users = read()?;
    notice = "Profile saved.";
  } else if action != "read" {
    let command = operation(action, args, &users)?;
    if action == "create" {
      let home = Path::new("/home").join(text(args, "name")?);
      match home.symlink_metadata() {
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => (),
        _ => return Err("Home directory already exists or is inaccessible.".into()),
      }
    }
    run(&[&["/usr/bin/pkexec"][..], &command].concat(), 60, &[0])?;
    users = read()?;
    let user = users.iter().find(|u| u["name"] == args["name"]);
    notice = match action {
      "create" if user.is_some() => "Account created. Set a password to enable password login.",
      "remove" if user.is_none() => "Account removed. Home directory kept.",
      "grant" | "revoke"
        if user.is_some_and(|u| u["uid"] == args["uid"] && u["wheel"] == (action == "grant")) =>
      {
        "Group updated. Sign out and back in for changes to take effect."
      }
      _ => return Err("Could not verify the change. Refresh to check the account.".into()),
    };
  }
  for user in &mut users {
    let login = text(user, "name")?;
    let icon = Path::new("/var/lib/AccountsService/icons").join(login);
    if valid(login) && icon.is_file() {
      user["avatar"] = json!(format!("file://{}", icon.display()));
    }
  }
  Ok(json!({"users": users, "notice": notice,
    "manage": available("/usr/bin/pkexec"),
    "password": available("/usr/bin/kitty") && available("/usr/bin/passwd"),
    "sudo": available("/usr/bin/sudo")}))
}

#[cfg(test)]
mod tests {
  use super::*;

  #[test]
  fn profiles_allow_self_but_reject_stale_identity_and_gecos_separators() {
    let users = accounts("me:x:1000:1000::/home/me:/bin/bash", "", 1000);
    let mut args = json!({"name":"me","uid":1000,"display":"Renée"});
    assert!(profile_target(&args, &users).is_ok());
    args["uid"] = json!(1001);
    assert!(profile_target(&args, &users).is_err());
    args["uid"] = json!(1000);
    for name in ["a,b", "a:b", "a\nb"] {
      args["display"] = json!(name);
      assert!(profile_target(&args, &users).is_err());
    }
  }

  #[test]
  fn protects_system_current_and_replaced_accounts() {
    let users = accounts("root:x:0:0::/:/bin/bash\nme:x:1000:1000::/home/me:/bin/bash\nsvc:x:1002:10::/:/usr/bin/nologin\nother:x:1001:100::/home/other:/bin/bash", "wheel:x:10:me", 1000);
    assert_eq!(users.len(), 2);
    assert_eq!(users[0]["wheel"], true);
    for (name, uid) in [("root", 0), ("me", 1000), ("other", 1002), ("svc", 1002)] {
      assert!(operation("remove", &json!({"name":name,"uid":uid}), &users).is_err());
    }
    let args = json!({"name":"other","uid":1001});
    assert_eq!(
      operation("remove", &args, &users).unwrap(),
      ["/usr/bin/userdel", "other"]
    );
    assert_eq!(
      operation("grant", &args, &users).unwrap(),
      ["/usr/bin/gpasswd", "-a", "other", "wheel"]
    );
    assert!(operation("revoke", &args, &users).is_err());
  }

  #[test]
  fn validates_creation() {
    for name in ["", "-r", "a/b", "a:b", "a b", "123", &"a".repeat(33)] {
      assert!(operation("create", &json!({"name":name}), &[]).is_err());
    }
    assert!(operation("create", &json!({"name":"test_1"}), &[]).is_ok());
  }
}
