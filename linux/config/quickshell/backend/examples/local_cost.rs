//! Compare the existing backend action with fresh qs-lookup processes.
use serde_json::{json, Value};
use std::{
  fs,
  io::{BufRead, BufReader, Write},
  process::{Command, Stdio},
};

fn cpu() -> i64 {
  let mut r = std::mem::MaybeUninit::uninit();
  // SAFETY: getrusage initializes the output on success.
  let r = unsafe {
    assert_eq!(libc::getrusage(libc::RUSAGE_CHILDREN, r.as_mut_ptr()), 0);
    r.assume_init()
  };
  [r.ru_utime, r.ru_stime]
    .iter()
    .map(|t| t.tv_sec * 1000000 + t.tv_usec)
    .sum()
}
fn main() {
  let root = tempfile::tempdir().unwrap();
  let dir = std::env::current_exe()
    .unwrap()
    .parent()
    .unwrap()
    .parent()
    .unwrap()
    .to_owned();
  let cmd = |name: &str| {
    let mut c = Command::new(dir.join(name));
    c.env_clear()
      .env("HOME", root.path())
      .env("TZ", "UTC")
      .stdin(Stdio::piped())
      .stdout(Stdio::piped());
    c
  };
  for (mode, text) in [("base64", "hello"), ("tz", "12:30 utc to london")] {
    let mut rows = Vec::new();
    for round in 0..7 {
      let mut times = [0; 2];
      let mut ram = 0;
      let mut expected = None;
      for idx in [round % 2, 1 - round % 2] {
        let start = cpu();
        let mut backend = cmd("qs-backend").arg("serve").spawn().unwrap();
        let mut output = BufReader::new(backend.stdout.take().unwrap()).lines();
        let mut input = backend.stdin.take().unwrap();
        assert!(output.next().unwrap().unwrap().contains("ready"));
        let anon = || {
          fs::read_to_string(format!("/proc/{}/smaps_rollup", backend.id()))
            .unwrap()
            .lines()
            .find(|l| l.starts_with("Anonymous:"))
            .unwrap()
            .split_whitespace()
            .nth(1)
            .unwrap()
            .parse::<i64>()
            .unwrap()
        };
        let before = anon();
        for id in 1..=32 {
          let result: Value = if idx == 0 {
            let mut child = cmd("qs-lookup").arg(mode).spawn().unwrap();
            writeln!(child.stdin.take().unwrap(), "{}", json!(text)).unwrap();
            let out = child.wait_with_output().unwrap();
            assert!(out.status.success());
            serde_json::from_slice(&out.stdout).unwrap()
          } else {
            writeln!(input,"{}",json!({"module":"action","op":"start","generation":id,"data":{"args":["lookup",mode],"payload":text}})).unwrap();
            let reply: Value = serde_json::from_str(&output.next().unwrap().unwrap()).unwrap();
            assert_eq!(reply["data"]["code"], 0);
            assert!(output.next().unwrap().unwrap().contains("stopped"));
            serde_json::from_str(reply["data"]["text"].as_str().unwrap()).unwrap()
          };
          assert_eq!(expected.get_or_insert(result.clone()), &result);
        }
        if idx == 1 {
          ram = anon() - before;
        }
        drop(input);
        assert!(backend.wait().unwrap().success());
        times[idx] = (cpu() - start) / 32;
      }
      rows.push([times[0], times[1], ram]);
    }
    println!("{mode} fresh_us action_us extra_anon_KiB {rows:?}");
  }
}
