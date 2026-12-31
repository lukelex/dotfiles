//! Hyprlock reloads every second. Compute the four visible rows in memory;
//! never touch the PNG or invoke ImageMagick while their SVG is unchanged.
use super::widgets::state;
use crate::settings::{file, home};
use qs_backend::query;
use serde::de::{IgnoredAny, SeqAccess, Visitor};
use serde::Deserializer;
use serde_json::Value;
use std::{
  fmt::Write as _,
  fs,
  io::{self, Write},
  path::Path,
  process::Command,
  time::{SystemTime, UNIX_EPOCH},
};

fn plain(raw: &str, limit: usize) -> String {
  let mut text = raw.split_whitespace().collect::<Vec<_>>().join(" ");
  if text.chars().count() > limit {
    text = text.chars().take(limit - 3).collect();
    text.push_str("...");
  }
  text.retain(|c| !c.is_control());
  text
}

fn clean(raw: &str, limit: usize) -> String {
  plain(raw, limit)
    .replace('&', "&amp;")
    .replace('<', "&lt;")
    .replace('>', "&gt;")
    .replace('"', "&quot;")
    .replace('\'', "&apos;")
}
fn age(time: &Value, now: f64) -> String {
  let seconds = (now
    - time
      .as_f64()
      .or_else(|| time.as_str()?.parse().ok())
      .unwrap_or(0.)) as u64;
  for (unit, suffix) in [(604800, "w"), (86400, "d"), (3600, "h"), (60, "m")] {
    if seconds >= unit {
      return format!("{}{suffix}", seconds / unit);
    }
  }
  "now".into()
}
// Validate the entire array, but stop allocating records once the four
// visible cards have been found. Malformed tails must still clear the image.
fn visible(text: &str) -> serde_json::Result<Vec<Value>> {
  struct Cards;
  impl<'de> Visitor<'de> for Cards {
    type Value = Vec<Value>;
    fn expecting(&self, f: &mut std::fmt::Formatter) -> std::fmt::Result {
      f.write_str("a notification history array")
    }
    fn visit_seq<A: SeqAccess<'de>>(self, mut rows: A) -> Result<Self::Value, A::Error> {
      let mut cards = Vec::with_capacity(4);
      while cards.len() < 4 {
        let Some(row) = rows.next_element::<Value>()? else {
          return Ok(cards);
        };
        if row.is_object() && (row["summary"].is_null() || row["summary"].is_string()) {
          cards.push(row);
        }
      }
      while rows.next_element::<IgnoredAny>()?.is_some() {}
      Ok(cards)
    }
  }
  let mut parser = serde_json::Deserializer::from_str(text);
  let cards = parser.deserialize_seq(Cards)?;
  parser.end()?;
  Ok(cards)
}

#[test]
fn history_keeps_four_eligible_rows_and_rejects_truncated_tails() {
  let prefix = r#"[null,{"summary":false},{"summary":"first"},{},{},{"summary":"fourth"}"#;
  let cards = visible(&format!("{prefix},{{\"summary\":\"fifth\"}}]")).unwrap();
  assert_eq!(cards.len(), 4);
  assert_eq!(cards[0]["summary"], "first");
  assert_eq!(cards[3]["summary"], "fourth");
  for suffix in [",", ",{]", "] trailing"] {
    assert!(visible(&format!("{prefix}{suffix}")).is_err());
  }
}

pub(super) fn summary(conf: &str, privacy: &str) -> Option<String> {
  if !matches!(privacy, "show" | "redact") {
    return None;
  }
  let raw = conf
    .lines()
    .find_map(|line| line.strip_prefix("historyJson="))?;
  let text: String = serde_json::from_str(raw).ok()?;
  match visible(&text).ok()?.len() {
    0 => None,
    1 => Some("1 notification".into()),
    4 => Some("4+ notifications".into()),
    n => Some(format!("{n} notifications")),
  }
}

pub(super) fn previews(conf: &str, privacy: &str) -> Vec<String> {
  if !matches!(privacy, "show" | "redact") {
    return vec![];
  }
  let rows = conf
    .lines()
    .find_map(|s| s.strip_prefix("historyJson="))
    .and_then(|s| serde_json::from_str::<String>(s).ok())
    .and_then(|s| visible(&s).ok())
    .unwrap_or_default();
  rows
    .iter()
    .take(2)
    .map(|row| {
      let app = plain(row["appName"].as_str().unwrap_or("Notification"), 28);
      let title = if privacy == "show" {
        plain(row["summary"].as_str().unwrap_or_default(), 72)
      } else {
        "Content hidden".into()
      };
      format!("{app} · {title}")
    })
    .collect()
}

#[test]
fn previews_respect_privacy_before_serialization() {
  let conf = r#"historyJson="[{\"appName\":\"Mail\",\"summary\":\"A & B\",\"body\":\"secret\"}]""#;
  assert_eq!(previews(conf, "show"), ["Mail · A & B"]);
  assert_eq!(previews(conf, "redact"), ["Mail · Content hidden"]);
  for policy in ["hide", "", "other"] {
    assert!(previews(conf, policy).is_empty());
  }
}

#[test]
fn lock_summary_never_discloses_content() {
  let conf = r#"historyJson="[{\"summary\":\"private\"}]""#;
  for policy in ["hide", "", "unknown"] {
    assert_eq!(summary(conf, policy), None);
  }
  for policy in ["show", "redact"] {
    assert_eq!(summary(conf, policy).as_deref(), Some("1 notification"));
    assert_eq!(summary("historyJson=invalid", policy), None);
  }
}

fn render(conf: &str, light: bool, privacy: &str) -> String {
  if !matches!(privacy, "show" | "redact") {
    return "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"600\" height=\"600\"></svg>\n"
      .into();
  }
  let cards = conf
    .lines()
    .find_map(|line| line.strip_prefix("historyJson="))
    .and_then(|raw| serde_json::from_str::<String>(raw).ok())
    .and_then(|text| visible(&text).ok())
    .unwrap_or_default();
  let (surface, border, active, primary, secondary) = if light {
    ("#E8EBEF", "#D7DCE3", "#C9E1F7", "#20242A", "#59616D")
  } else {
    ("#2B303A", "#33404D", "#3E5978", "#F8F9FB", "#B7BEC9")
  };
  let count = cards.len();
  let plural = if count == 1 { "" } else { "s" };
  let mut svg = format!(
    r#"<svg xmlns="http://www.w3.org/2000/svg" width="600" height="600" viewBox="0 0 600 600" font-family="Hack Nerd Font Mono, Hack, monospace"><text x="24" y="28" fill="{primary}" font-size="16" font-weight="bold">Notifications</text><text x="576" y="28" text-anchor="end" fill="{secondary}" font-size="12">{count} message{plural}</text>"#
  );
  let now = SystemTime::now()
    .duration_since(UNIX_EPOCH)
    .unwrap_or_default()
    .as_secs() as f64;
  for (i, row) in cards.iter().enumerate() {
    let y = 64 + i * 74;
    let app = clean(row["appName"].as_str().unwrap_or("Notification"), 32);
    let title = if privacy == "redact" {
      "Content hidden".into()
    } else {
      clean(row["summary"].as_str().unwrap_or(""), 58)
    };
    let time = age(&row["time"], now);
    let low = privacy == "show"
      && (row["tag"] == "battery-low"
        || (row["tag"] == "battery" && row["value"].as_u64().is_some_and(|v| v < 20))
        || (app == "Bluetooth" && row["summary"] == "Bluetooth battery low"));
    let critical = !low && row["urgency"] == "critical";
    let (color, ink) = if low {
      ("#F0C674", "#20242A")
    } else if critical {
      ("#DA4939", primary)
    } else {
      (active, primary)
    };
    write!(svg,r#"<g transform="translate(0 {y})"><rect x="24" y="0" width="552" height="64" rx="18" fill="{surface}"/>"#).unwrap();
    if critical {
      svg.push_str(r##"<rect x="25" y="1" width="550" height="62" rx="17" fill="#DA4939" fill-opacity="0.12"/>"##);
    }
    write!(
      svg,
      r#"<rect x="36" y="12" width="40" height="40" rx="12" fill="{color}"/>"#
    )
    .unwrap();
    if app.to_ascii_lowercase().contains("microsoft teams") {
      svg.push_str(r##"<g transform="translate(46 22) scale(0.3125)"><circle cx="49" cy="19" r="10" fill="#7b83eb"/><circle cx="51" cy="46" r="13" fill="#5059c9"/><path fill="#7b83eb" d="M19 18h26a7 7 0 0 1 7 7v21a7 7 0 0 1-7 7H19z"/><rect x="7" y="20" width="34" height="32" rx="6" fill="#5059c9"/><path fill="#fff" d="M14 27h20v5h-7v14h-6V32h-7z"/></g>"##);
    } else {
      write!(svg,r#"<path d="M10.268 21a2 2 0 0 0 3.464 0M3.262 15.326A1 1 0 0 0 4 17h16a1 1 0 0 0 .74-1.673C19.41 13.956 18 12.499 18 8A6 6 0 0 0 6 8c0 4.499-1.411 5.956-2.738 7.326" transform="translate(46 22) scale(0.833333)" fill="none" stroke="{ink}" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"/>"#).unwrap();
    }
    write!(svg,r#"<text x="88" y="27" fill="{secondary}" font-size="10">{app}</text><text x="562" y="27" text-anchor="end" fill="{secondary}" font-size="10">{time}</text>"#).unwrap();
    if !title.is_empty() {
      write!(
        svg,
        r#"<text x="88" y="48" fill="{primary}" font-size="12">{title}</text>"#
      )
      .unwrap();
    }
    write!(svg,r#"<rect x="24" y="0" width="552" height="64" rx="18" fill="none" stroke="{border}" stroke-width="1"/></g>"#).unwrap();
  }
  svg.push_str("</svg>\n");
  svg
}

fn write_image(dir: &Path, source: &Path, png: &Path) -> io::Result<()> {
  let settings = state()?;
  let history = std::cell::OnceCell::new();
  let conf = || {
    history
      .get_or_init(|| fs::read_to_string(settings.join("notifications.conf")).unwrap_or_default())
  };
  let theme = fs::read_to_string(settings.join("color-scheme")).unwrap_or_default();
  let prefs = file()?;
  let privacy = if prefs.try_exists()? {
    #[derive(serde::Deserialize)]
    struct Preferences {
      notifications: Notifications,
    }
    #[derive(serde::Deserialize)]
    struct Notifications {
      #[serde(rename = "lockScreenPrivacy")]
      privacy: String,
    }
    serde_json::from_slice::<Preferences>(&fs::read(prefs)?)
      .map(|prefs| prefs.notifications.privacy)
      .unwrap_or_else(|_| "hide".into())
  } else {
    let mut values = conf()
      .lines()
      .filter_map(|s| s.strip_prefix("lockScreenPrivacy="));
    let value = values.next().unwrap_or_default().trim_matches('"');
    if values.next().is_some() {
      "hide"
    } else if value.is_empty() {
      "show"
    } else {
      value
    }
    .to_owned()
  };
  let conf = if matches!(privacy.as_str(), "show" | "redact") {
    conf().as_str()
  } else {
    ""
  };
  let svg = render(conf, theme.trim() == "light", &privacy);
  if fs::metadata(png).is_ok_and(|m| m.len() > 0)
    && fs::read_to_string(source).is_ok_and(|s| s == svg)
  {
    return Ok(());
  }
  // A failed conversion must not leave a previously visible title on disk.
  if png.try_exists()? {
    fs::remove_file(png)?;
  }
  if source.try_exists()? {
    fs::remove_file(source)?;
  }
  let mut tmp = tempfile::NamedTempFile::new_in(dir)?;
  tmp.write_all(svg.as_bytes())?;
  let image = tempfile::NamedTempFile::new_in(dir)?;
  let convert = |name: &str| {
    query::run(
      Command::new(name)
        .args(["-background", "none"])
        .arg(tmp.path())
        .arg(format!("PNG32:{}", image.path().display())),
      2,
      None,
    )
  };
  let out = match convert("magick") {
    Err(e) if e.kind() == io::ErrorKind::NotFound => convert("convert")?,
    result => result?,
  };
  if !out.status.success() || image.as_file().metadata()?.len() == 0 {
    return Err(io::Error::other("Lock notification rendering failed"));
  }
  tmp.persist(source).map_err(|e| e.error)?;
  image.persist(png).map_err(|e| e.error)?;
  Ok(())
}
pub(super) fn update() -> io::Result<()> {
  let dir = home()?.join(".cache/dotfiles");
  fs::create_dir_all(&dir)?;
  let source = dir.join("lock-notifications.svg");
  let png = dir.join("lock-notifications.png");
  if let Err(err) = write_image(&dir, &source, &png) {
    let _ = fs::remove_file(&png);
    let _ = fs::remove_file(&source);
    return Err(err);
  }
  println!("{}", png.display());
  Ok(())
}
