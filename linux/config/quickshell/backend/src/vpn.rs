//! A single worker serializes mutations and observations. Only samples started
//! after a successful command may confirm its destination.
use crate::{bus::Bus, server::Output};
use dbus::channel::BusType;
use qs_backend::query;
use rustix::event::{poll, PollFd, PollFlags};
use serde_json::json;
use std::{
  env,
  io::{self, Read},
  os::unix::net::UnixStream,
  process::Command,
  time::{Duration, Instant},
};

#[derive(serde::Deserialize, Default)]
#[serde(deny_unknown_fields)]
struct Request {
  id: u64,
  #[serde(default)]
  fast: bool,
  #[serde(default)]
  action: String,
  #[serde(default)]
  location: String,
  #[serde(default)]
  countries: bool,
}

fn clean(text: &str) -> String {
  let mut chars = text.chars().peekable();
  let mut result = String::new();
  while let Some(c) = chars.next() {
    if c == '\x1b' && chars.next_if_eq(&'[').is_some() {
      chars.find(|c| ('@'..='~').contains(c));
    } else if c != '\r' {
      result.push(c);
    }
  }
  result.trim().to_owned()
}

fn valid(name: &str) -> bool {
  name.starts_with(|c: char| c.is_ascii_alphabetic())
    && name
      .bytes()
      .all(|c| c.is_ascii_alphabetic() || b" _-".contains(&c))
}

fn countries(text: &str) -> Vec<String> {
  let mut names = Vec::new();
  for line in clean(text).lines().map(str::trim) {
    if valid(line) && line != "Available countries" {
      let name = line.split_whitespace().collect::<Vec<_>>().join("_");
      if !names.contains(&name) {
        names.push(name);
      }
    }
  }
  names
}

#[derive(Default)]
struct Sample {
  code: i32,
  text: String,
  error: String,
}
impl Sample {
  fn status(&self) -> Option<(String, String, String)> {
    if self.code != 0 {
      return None;
    }
    let text = clean(&self.text);
    let field = |key: &str| {
      let mut matches = text
        .lines()
        .filter_map(|line| line.split_once(':'))
        .filter(|(k, _)| k.eq_ignore_ascii_case(key));
      let value = matches.next().map_or("", |(_, v)| v.trim());
      matches.next().is_none().then_some(value)
    };
    let state = field("Status")?.to_ascii_lowercase();
    let (country, city) = match state.as_str() {
      "connected" => (field("Country")?, field("City")?),
      "disconnected" | "connecting" | "disconnecting" => ("", ""),
      _ => return None,
    };
    Some((state, country.into(), city.into()))
  }
  fn failure(&self) -> String {
    let text = clean(&format!("{}\n{}", self.text, self.error));
    let lower = text.to_ascii_lowercase();
    let has = |words: &[&str]| words.iter().any(|word| lower.contains(word));
    if matches!(self.code, 124 | 137) {
      "NordVPN timed out. Check its daemon and try again.".into()
    } else if has(&[
      "login",
      "log in",
      "log-in",
      "authenticat",
      "logged in",
      "logged out",
    ]) {
      "NordVPN authentication is required. Run nordvpn login.".into()
    } else if has(&["permission", "access denied", "not permitted"]) {
      "NordVPN permission denied. Check access to its daemon.".into()
    } else if has(&["daemon", "socket"])
      || lower.contains("service") && has(&["unavailable", "not running"])
    {
      "NordVPN daemon is unavailable. Check the nordvpnd service.".into()
    } else if text.is_empty() {
      "NordVPN request failed. Try again.".into()
    } else {
      text.chars().take(300).collect()
    }
  }
}

fn run(input: &UnixStream, args: &[&str], deadline: Instant) -> Sample {
  match query::run_until(
    Command::new("nordvpn").env("LC_ALL", "C").args(args),
    deadline,
    Some(input),
  ) {
    Ok(out) => Sample {
      code: out.status.code().unwrap_or(1),
      text: String::from_utf8_lossy(&out.stdout).trim().into(),
      error: String::from_utf8_lossy(&out.stderr).trim().into(),
    },
    Err(e) => Sample {
      code: if e.kind() == io::ErrorKind::TimedOut {
        124
      } else {
        1
      },
      error: e.to_string(),
      ..Sample::default()
    },
  }
}

impl Request {
  fn command(&self) -> io::Result<Vec<&str>> {
    match (self.action.as_str(), self.location.as_str()) {
      ("" | "status", "") => Ok(vec![]),
      ("connect" | "disconnect", "") => Ok(vec![&self.action]),
      ("connect", name) if valid(name) => Ok(vec!["connect", name]),
      _ => Err(io::Error::other("Invalid VPN request")),
    }
  }
  fn confirmed(&self, state: &str, country: &str) -> bool {
    match self.action.as_str() {
      "connect" => {
        state == "connected"
          && (self.location.is_empty()
            || country
              .replace('_', " ")
              .eq_ignore_ascii_case(&self.location.replace('_', " ")))
      }
      "disconnect" => state == "disconnected",
      _ => false,
    }
  }
}

fn after(seconds: u64) -> Instant {
  Instant::now() + Duration::from_secs(seconds)
}

pub fn stream(mut input: UnixStream, out: Output) -> io::Result<()> {
  let bus = Bus::connect(BusType::System,&[
    "type='signal',sender='org.freedesktop.NetworkManager',interface='org.freedesktop.NetworkManager',member='StateChanged'",
    "type='signal',sender='org.freedesktop.NetworkManager',interface='org.freedesktop.NetworkManager',member='DeviceAdded'",
    "type='signal',sender='org.freedesktop.NetworkManager',interface='org.freedesktop.NetworkManager',member='DeviceRemoved'",
    "type='signal',sender='org.freedesktop.NetworkManager',interface='org.freedesktop.NetworkManager.Connection.Active',member='StateChanged'",
  ]).ok();
  let installed = env::split_paths(&env::var_os("PATH").unwrap_or_default()).any(|dir| {
    let path = dir.join("nordvpn");
    path.is_file() && rustix::fs::access(&path, rustix::fs::Access::EXEC_OK).is_ok()
  });
  let mut cache = Vec::new();
  let mut req = Request::default();
  let mut buffer = Vec::new();
  let mut due: Option<Instant> = None;
  let mut confirmation = None;
  let mut action_error = String::new();
  loop {
    let mut fds = vec![PollFd::new(&input, PollFlags::IN)];
    if let Some(bus) = &bus {
      fds.push(PollFd::new(bus, PollFlags::IN));
    }
    let timeout = due.map(|t| {
      t.saturating_duration_since(Instant::now())
        .try_into()
        .unwrap()
    });
    poll(&mut fds, timeout.as_ref())?;
    if fds[0].revents().intersects(PollFlags::HUP | PollFlags::ERR) {
      return Ok(());
    }
    if let Some(bus) = &bus {
      if bus.signals()? && due.is_some() {
        due = due.map(|t| t.min(Instant::now() + Duration::from_millis(150)));
      }
    }
    if fds[0].revents().contains(PollFlags::IN) {
      let mut bytes = [0; 1024];
      let n = input.read(&mut bytes)?;
      if n == 0 {
        return Ok(());
      }
      for &byte in &bytes[..n] {
        if byte != b'\n' {
          if buffer.len() >= 1024 {
            return Err(io::Error::other("Invalid VPN request"));
          }
          buffer.push(byte);
          continue;
        }
        let next: Request = serde_json::from_slice(&buffer)?;
        buffer.clear();
        if (due.is_some() && next.id <= req.id) || confirmation.is_some() {
          continue;
        }
        let args = next.command()?;
        action_error.clear();
        if !args.is_empty() {
          let end = after(60);
          let result = run(&input, &args, after(45));
          if result.code == 0 {
            confirmation = Some(end)
          } else {
            action_error = result.failure()
          }
        }
        req = next;
        due = Some(Instant::now());
      }
    }
    if !due.is_some_and(|t| t <= Instant::now()) {
      continue;
    }
    let deadline = after(10);
    let sample = if installed {
      run(
        &input,
        &["status"],
        confirmation.unwrap_or(deadline).min(deadline),
      )
    } else {
      Sample {
        code: 1,
        ..Sample::default()
      }
    };
    let id = req.id;
    if req.action.is_empty() {
      out.data(json!({"id":id,"text":sample.text,"error":sample.error,"code":sample.code}))?;
    } else {
      let parsed = sample.status();
      let status_error = if installed && parsed.is_none() {
        sample.failure()
      } else {
        String::new()
      };
      let (state, country, city) =
        parsed.unwrap_or_else(|| ("unknown".into(), String::new(), String::new()));
      if let Some(end) = confirmation {
        if Instant::now() >= end {
          confirmation = None;
          action_error =
            "NordVPN did not confirm the requested connection. Refresh status before retrying."
              .into();
        } else if req.confirmed(&state, &country) {
          confirmation = None;
        }
      }
      out.data(json!({"id":id,"installed":installed,"state":state,"country":country,"city":city,"statusError":status_error,"pending":confirmation.is_some(),"error":action_error}))?;
      if installed && std::mem::take(&mut req.countries) {
        let mut error = String::new();
        if cache.is_empty() {
          let result = run(&input, &["countries"], after(10));
          if result.code != 0 {
            error = result.failure()
          } else {
            cache = countries(&result.text);
            if cache.is_empty() {
              error = "No VPN locations were returned.".into()
            }
          }
        }
        out.data(json!({"id":id,"locations":cache,"locationsError":error}))?;
      }
    }
    let fast = req.fast || confirmation.is_some();
    let next = after(if fast { 2 } else { 10 });
    due = (installed || confirmation.is_some()).then_some(confirmation.unwrap_or(next).min(next));
  }
}

#[cfg(test)]
mod tests {
  use super::*;

  #[test]
  fn only_unambiguous_successful_stdout_can_confirm() {
    let mut sample = Sample {
      error: "Status: Connected\nCountry: Sweden".into(),
      ..Sample::default()
    };
    for text in [
      "",
      "Status:\nConnected",
      "Status: Connected\nStatus: Disconnected",
      "Status: Connected\nCountry: Sweden\nCountry: Denmark",
    ] {
      sample.text = text.into();
      assert!(sample.status().is_none());
    }
    sample.text = "\x1b[32mStatus: Connected\x1b[0m\r\nCountry: \nCity: Stockholm".into();
    assert_eq!(
      sample.status().unwrap(),
      ("connected".into(), String::new(), "Stockholm".into())
    );
    sample.code = 124;
    assert!(sample.status().is_none());
    assert!(sample.failure().contains("timed out"));
  }

  #[test]
  fn targets_are_validated_and_matched_by_country() {
    let mut req = Request {
      action: "connect".into(),
      location: "United_States".into(),
      ..Request::default()
    };
    assert!(req.confirmed("connected", "United States"));
    assert!(!req.confirmed("connected", "Denmark"));
    assert!(!req.confirmed("connecting", "United States"));
    req.location = "--help".into();
    assert!(req.command().is_err());
    req.action = "disconnect".into();
    assert!(req.command().is_err());
    req.location.clear();
    assert!(!req.confirmed("disconnecting", ""));
    assert!(req.confirmed("disconnected", ""));
    assert_eq!(
      countries("Available countries\nSweden\nUnited States\n--help\nSweden"),
      ["Sweden", "United_States"]
    );
  }
}
