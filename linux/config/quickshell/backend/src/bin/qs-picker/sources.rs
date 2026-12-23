use gio::{glib, Subprocess, SubprocessFlags};
use serde_json::Value;
use std::{
  env, fs, io,
  time::{Duration, Instant},
};

async fn command(args: &[&str]) -> io::Result<glib::Bytes> {
  let argv: Vec<_> = args.iter().map(std::ffi::OsStr::new).collect();
  let child = Subprocess::newv(
    &argv,
    SubprocessFlags::STDOUT_PIPE | SubprocessFlags::STDERR_SILENCE,
  )
  .map_err(io::Error::other)?;
  let result =
    glib::future_with_timeout(Duration::from_secs(3), child.communicate_future(None)).await;
  match result {
    Ok(Ok((Some(data), _))) if child.is_successful() && !data.is_empty() => Ok(data),
    _ => {
      child.force_exit();
      Err(io::Error::other("Picker query failed"))
    }
  }
}

pub async fn query(kind: &str) -> io::Result<Vec<Value>> {
  let end = Instant::now() + Duration::from_secs(3);
  let name = kind.to_owned();
  let rows: Vec<Value> = gio::spawn_blocking(move || qs_backend::hypr::json_until(&name, end))
    .await
    .map_err(|_| io::Error::other("Picker query failed"))??;
  if rows.iter().any(|row| {
    if kind == "clients" {
      address(row).is_none()
    } else {
      row["name"].as_str().is_none()
    }
  }) {
    return Err(io::Error::other("Invalid Hyprland response"));
  }
  Ok(rows)
}

fn address(client: &Value) -> Option<u64> {
  let value = client["address"].as_str()?;
  u64::from_str_radix(value.trim_start_matches("0x"), 16).ok()
}

pub async fn thumbnail(flag: &str, id: &str, expanded: bool) -> Option<glib::Bytes> {
  let start = Instant::now();
  for attempt in 1..=2 {
    if let Ok(data) = command(&[
      "grim",
      flag,
      id,
      "-s",
      if expanded { "0.5" } else { "0.25" },
      "-",
    ])
    .await
    {
      eprintln!(
        r#"{{"component":"share-picker","event":"capture","outcome":"ok","attempt":{attempt},"milliseconds":{}}}"#,
        start.elapsed().as_millis()
      );
      return Some(data);
    }
  }
  eprintln!(
    r#"{{"component":"share-picker","event":"capture","outcome":"unavailable","milliseconds":{}}}"#,
    start.elapsed().as_millis()
  );
  None
}

pub struct Source {
  pub handle: String,
  pub app: String,
  pub address: Option<u64>,
  pub capture: String,
}

impl Source {
  pub fn current<'a>(&self, rows: &'a [Value]) -> Option<&'a Value> {
    rows.iter().find(|row| match self.address {
      Some(addr) => {
        address(row) == Some(addr)
          && !self.capture.is_empty()
          && row["stableId"] == self.capture
          && row.get("mapped").map_or(true, |v| v == true)
      }
      None => row["name"] == self.capture,
    })
  }

  pub fn title<'a>(&'a self, row: &'a Value, fallback: &'a str) -> &'a str {
    row[if self.address.is_some() {
      "title"
    } else {
      "description"
    }]
    .as_str()
    .filter(|s| !s.is_empty())
    .unwrap_or(if fallback.is_empty() {
      &self.app
    } else {
      fallback
    })
  }
}

pub fn workspace(row: &Value) -> &str {
  row["workspace"]["name"].as_str().unwrap_or("Unknown")
}

pub fn order<'a>(name: &'a str, current: &str) -> (bool, Result<i64, &'a str>) {
  (name != current, name.parse().map_err(|_| name))
}

pub fn offered(
  clients: &[Value],
  monitors: &[Value],
  current: &str,
) -> Vec<(Source, String, String)> {
  let mut sources = Vec::new();
  let list = env::var("XDPH_WINDOW_SHARING_LIST").unwrap_or_default();
  let mut windows: Vec<_> = super::windows(&list)
    .into_iter()
    .filter_map(|w| {
      let row = clients.iter().find(|c| address(c) == Some(w.address))?;
      let source = Source {
        handle: format!("[SELECTION]r/window:{}", w.id),
        app: w.app.into(),
        address: Some(w.address),
        capture: row["stableId"].as_str()?.into(),
      };
      source.current(clients)?;
      Some((source, row, w.title))
    })
    .collect();
  windows.sort_by_key(|(_, row, _)| {
    (
      order(workspace(row), current),
      row["focusHistoryID"].as_u64().unwrap_or(u64::MAX),
    )
  });
  for (source, row, title) in windows {
    let title = source.title(row, title).to_owned();
    sources.push((source, title, workspace(row).to_owned()));
  }
  for name in super::screens(&env::var("XDPH_OUTPUT_SHARING_LIST").unwrap_or_default()) {
    let source = Source {
      handle: format!("[SELECTION]r/screen:{name}"),
      app: name.into(),
      address: None,
      capture: name.into(),
    };
    if let Some(row) = source.current(monitors) {
      let title = source.title(row, name).to_owned();
      sources.push((source, title, "Screens".into()));
    }
  }
  sources
}

pub fn check() -> io::Result<()> {
  let result = dependencies();
  match &result {
    Ok(()) => eprintln!(r#"{{"component":"share-picker","event":"check","outcome":"ok"}}"#),
    Err(e) => eprintln!(
      "{}",
      serde_json::json!({"component":"share-picker","event":"check","outcome":"failed","reason":e.to_string()})
    ),
  }
  result
}

fn dependencies() -> io::Result<()> {
  let home =
    std::path::PathBuf::from(env::var_os("HOME").ok_or_else(|| io::Error::other("Missing HOME"))?);
  let installed = glib::find_program_in_path("u_hypr-share-picker.py")
    .ok_or_else(|| io::Error::other("Missing picker"))?;
  if installed.canonicalize()?
    != home
      .join("dotfiles/linux/config/hypr/share-picker.py")
      .canonicalize()?
  {
    return Err(io::Error::other("Configured picker link points elsewhere"));
  }
  let config = env::var_os("XDG_CONFIG_HOME")
    .filter(|p| !p.is_empty())
    .map(std::path::PathBuf::from)
    .unwrap_or_else(|| home.join(".config"));
  if !fs::read_to_string(config.join("hypr/xdph.conf"))?
    .lines()
    .any(|line| {
      line.split_once('=').is_some_and(|(k, v)| {
        k.trim() == "custom_picker_binary" && v.trim() == "u_hypr-share-picker.py"
      })
    })
  {
    return Err(io::Error::other("xdph.conf does not select this picker"));
  }
  for name in ["grim", "hyprland-share-picker"] {
    if glib::find_program_in_path(name).is_none() {
      return Err(io::Error::other(format!("Missing command: {name}")));
    }
  }
  gtk::init().map_err(io::Error::other)?;
  let help = qs_backend::query::run(std::process::Command::new("grim").arg("-h"), 3, None)?;
  if ![help.stdout, help.stderr]
    .iter()
    .any(|s| s.windows(2).any(|w| w == b"-T"))
  {
    return Err(io::Error::other("grim lacks direct window capture (-T)"));
  }
  glib::MainContext::default().block_on(async {
    let monitors = query("monitors").await?;
    let name = monitors
      .first()
      .and_then(|m| m["name"].as_str())
      .ok_or_else(|| io::Error::other("No monitors"))?;
    thumbnail("-o", name, false)
      .await
      .ok_or_else(|| io::Error::other("Monitor capture unavailable"))?;
    let clients = query("clients").await?;
    let mut attempted = false;
    for id in clients
      .iter()
      .filter_map(|c| c["stableId"].as_str())
      .filter(|s| !s.is_empty())
      .take(2)
    {
      attempted = true;
      if thumbnail("-T", id, false).await.is_some() {
        return Ok(());
      }
    }
    if attempted {
      return Err(io::Error::other("Window capture unavailable"));
    }
    Ok(())
  })
}

#[test]
fn stable_identity_is_required() {
  let mut source = Source {
    handle: String::new(),
    app: String::new(),
    address: Some(456),
    capture: "abc".into(),
  };
  let mut rows = [serde_json::json!({"address":"0x1c8","stableId":"abc"})];
  assert!(source.current(&rows).is_some());
  rows[0]["mapped"] = false.into();
  assert!(source.current(&rows).is_none());
  rows[0]["mapped"] = true.into();
  rows[0]["stableId"] = "replacement".into();
  assert!(source.current(&rows).is_none());
  source.capture.clear();
  rows[0]["stableId"] = "".into();
  assert!(source.current(&rows).is_none());
}
