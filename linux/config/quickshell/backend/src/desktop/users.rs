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

pub(super) fn handle(action: &str, args: &Value) -> Result<Value> {
  let mut users = read()?;
  let mut notice = "";
  if action != "read" {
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
  Ok(json!({"users": users, "notice": notice,
    "manage": available("/usr/bin/pkexec"),
    "password": available("/usr/bin/kitty") && available("/usr/bin/passwd"),
    "sudo": available("/usr/bin/sudo")}))
}

#[cfg(test)]
mod tests {
  use super::*;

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
