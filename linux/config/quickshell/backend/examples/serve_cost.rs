//! Run from backend/: cargo run --release --example serve_cost -- OLD NEW ...
use serde_json::{json, Value};
use std::{
  fs,
  io::{BufRead, BufReader, Write},
  process::{Command, Stdio},
};

fn sample(exe: &str, mode: &str) -> [u64; 4] {
  let dir = tempfile::tempdir().unwrap();
  let file = dir.path().join("preferences.json");
  fs::copy("../../system-settings/preferences.json", &file).unwrap();
  let mut prefs: Value = serde_json::from_slice(&fs::read(&file).unwrap()).unwrap();
  let mut child = Command::new(exe)
    .arg("serve")
    .env_clear()
    .env("HOME", dir.path())
    .env("XDG_RUNTIME_DIR", dir.path())
    .env("DOTFILES_PREFERENCES", &file)
    .stdin(Stdio::piped())
    .stdout(Stdio::piped())
    .spawn()
    .unwrap();
  let mut input = child.stdin.take().unwrap();
  let mut output = BufReader::new(child.stdout.take().unwrap());
  let mut line = String::new();
  output.read_line(&mut line).unwrap();
  assert!(line.contains("ready"));
  let root = format!("/proc/{}", child.id());
  let cpu = || {
    fs::read_dir(format!("{root}/task"))
      .unwrap()
      .map(|t| {
        fs::read_to_string(t.unwrap().path().join("schedstat"))
          .unwrap()
          .split_whitespace()
          .next()
          .unwrap()
          .parse::<u64>()
          .unwrap()
      })
      .sum::<u64>()
  };
  writeln!(
    input,
    r#"{{"module":"preferences","generation":1,"op":"start"}}"#
  )
  .unwrap();
  let mut previous = 0;
  let mut start = 0;
  let mut bytes = 0;
  for id in 1..=520 {
    if id == 21 {
      start = cpu();
    }
    if mode == "changed" {
      prefs["input"]["repeatRate"] = json!(22 + id % 2);
      fs::write(&file, serde_json::to_vec_pretty(&prefs).unwrap()).unwrap();
    }
    let command = if mode == "small" {
      json!(["invalid"])
    } else {
      json!(["describe"])
    };
    let request = json!({"module":"preferences","generation":1,"op":"request","data":{
      "id":id,"command":command,"previous":previous}});
    writeln!(input, "{request}").unwrap();
    line.clear();
    let n = output.read_line(&mut line).unwrap();
    if id > 20 {
      bytes += n;
    }
    let reply: Value = serde_json::from_str(&line).unwrap();
    let data = &reply["data"];
    assert_eq!(data["id"], id);
    assert_eq!(data["error"] == "", mode != "small");
    if mode == "changed" {
      assert_ne!(data["unchanged"], true);
    }
    if mode != "small" && data["unchanged"] != true {
      let state: Value = serde_json::from_str(data["text"].as_str().unwrap()).unwrap();
      assert_eq!(state["data"]["version"], 1);
      if mode == "changed" {
        assert_eq!(state["data"]["input"]["repeatRate"], 22 + id % 2);
      }
      if previous == 0 {
        assert!(state["fields"].is_array());
      }
    }
    if mode == "changed" || mode == "repeat" {
      previous = id;
    }
  }
  let elapsed = cpu() - start;
  let stat = fs::read_to_string(format!("{root}/smaps_rollup")).unwrap();
  let kib = |key: &str| {
    stat
      .lines()
      .find(|l| l.starts_with(key))
      .unwrap()
      .split_whitespace()
      .nth(1)
      .unwrap()
      .parse()
      .unwrap()
  };
  drop(input);
  assert!(child.wait().unwrap().success());
  [
    elapsed / 500,
    bytes as u64 / 500,
    kib("Anonymous:"),
    kib("Pss:"),
  ]
}

fn main() {
  let bins: Vec<_> = std::env::args().skip(1).collect();
  assert!(!bins.is_empty());
  for mode in ["small", "full", "changed", "repeat"] {
    let mut rows = vec![Vec::new(); bins.len()];
    for round in 0..9 {
      for j in 0..bins.len() {
        let i = (round + j) % bins.len();
        rows[i].push(sample(&bins[i], mode));
      }
    }
    for (bin, r) in bins.iter().zip(rows) {
      let stats: [u64; 4] = std::array::from_fn(|i| {
        let mut v: Vec<_> = r.iter().map(|row| row[i]).collect();
        v.sort_unstable();
        v[4]
      });
      println!("{mode} {bin} ns bytes anon_KiB PSS_KiB {stats:?}");
    }
  }
}
