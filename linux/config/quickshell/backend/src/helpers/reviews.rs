use super::{actions::installed, checked, home};
use rustix::fs::{flock, FlockOperation};
use serde_json::Value;
use std::{
  collections::HashSet,
  env, fs,
  io::{self, Write},
  path::PathBuf,
  process::Command,
};

fn api(url: &str) -> io::Result<Value> {
  let raw = checked(Command::new("gh").args(["api", "--method", "GET", url]), 12)?;
  Ok(serde_json::from_str(&raw)?)
}
fn text(value: &Value) -> String {
  value
    .as_str()
    .unwrap_or_default()
    .replace(['\n', '\r', '\t'], " ")
}
pub fn check() -> io::Result<()> {
  if !installed("gh") || !installed("notify-send") {
    return Ok(());
  }
  let dir = env::var_os("XDG_STATE_HOME")
    .filter(|s| !s.is_empty())
    .map(PathBuf::from)
    .unwrap_or(home()?.join(".local/state"))
    .join("github-review-notify");
  fs::create_dir_all(&dir)?;
  let lock = fs::File::create(dir.join("lock"))?;
  match flock(&lock, FlockOperation::NonBlockingLockExclusive) {
    Err(rustix::io::Errno::WOULDBLOCK) => return Ok(()),
    result => result?,
  }
  let path = dir.join("reviews");
  let mut file = fs::OpenOptions::new()
    .create(true)
    .append(true)
    .open(&path)?;
  let mut seen = fs::read_to_string(path)?
    .lines()
    .filter_map(|s| s.parse::<u64>().ok())
    .collect::<HashSet<_>>();
  let bootstrap = seen.is_empty();
  let updates = api("/notifications?participating=true&per_page=50")?;
  for item in updates.as_array().into_iter().flatten() {
    let subject = &item["subject"];
    if subject["type"] != "PullRequest" {
      continue;
    }
    let Some(url) = subject["url"]
      .as_str()
      .and_then(|s| s.strip_prefix("https://api.github.com/repos/"))
    else {
      continue;
    };
    let parts = url.split('/').collect::<Vec<_>>();
    let [owner, repo, "pulls", number] = parts.as_slice() else {
      continue;
    };
    if number.parse::<u64>().is_err()
      || [owner, repo].iter().any(|s| {
        s.is_empty()
          || !s
            .bytes()
            .all(|c| c.is_ascii_alphanumeric() || b"._-".contains(&c))
      })
    {
      continue;
    }
    let endpoint = format!("/repos/{url}");
    let Ok(reviews) = api(&format!("{endpoint}/reviews?per_page=100")) else {
      continue;
    };
    let mut meta = None;
    for review in reviews.as_array().into_iter().flatten() {
      let Some(id) = review["id"].as_u64() else {
        continue;
      };
      if review["submitted_at"].is_null() || !seen.insert(id) {
        continue;
      }
      if !bootstrap {
        if meta.is_none() {
          meta = Some(api(&endpoint)?);
        }
        let pr = meta.as_ref().unwrap();
        let status = if pr["merged"] == true {
          "merged"
        } else if pr["state"] == "closed" {
          "closed"
        } else if pr["draft"] == true {
          "draft"
        } else {
          "open"
        };
        let title = text(&pr["title"]);
        let author = text(&review["user"]["login"]);
        let state = text(&review["state"]);
        let mut summary = text(&review["body"]).chars().take(240).collect::<String>();
        if summary.is_empty() {
          summary = format!("Review submitted: {state}")
        }
        let repo = format!("{owner}/{repo}");
        let link = format!("https://github.com/{repo}/pull/{number}");
        let mut send = Command::new("notify-send");
        send
          .args(["--app-name=GitHub", "--expire-time=0", "-i"])
          .arg(home()?.join("dotfiles/linux/config/lucide/svg/message-square-quote.svg"));
        for (key, value) in [
          ("url", link.as_str()),
          ("repository", &repo),
          ("number", *number),
          ("title", &title),
          ("status", status),
          ("author", &author),
          ("state", &state),
        ] {
          send.arg(format!("--hint=string:x-github-review-{key}:{value}"));
        }
        checked(
          send.args([
            "--",
            &format!("{repo}#{number}: review by {author}"),
            &format!("{title}: {summary}"),
          ]),
          4,
        )?;
      }
      writeln!(file, "{id}")?;
    }
  }
  Ok(())
}
