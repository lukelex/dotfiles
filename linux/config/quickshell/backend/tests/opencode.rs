use serde_json::{json, Value};
use std::{
  fs,
  io::{BufRead, BufReader, Read, Write},
  net::{TcpListener, TcpStream},
  process::{Child, Command, Stdio},
  time::Duration,
};

struct Mock {
  _home: tempfile::TempDir,
  listener: TcpListener,
  child: Child,
  reaped: bool,
}

impl Drop for Mock {
  fn drop(&mut self) {
    if self.reaped {
      return;
    }
    let _ = self.child.kill();
    let _ = self.child.wait();
  }
}

impl Mock {
  fn start(url: Option<&str>, reference: bool) -> Self {
    Self::launch(url, reference, false)
  }

  fn launch(url: Option<&str>, reference: bool, tool: bool) -> Self {
    let home = tempfile::tempdir_in(env!("CARGO_TARGET_TMPDIR")).unwrap();
    if tool {
      std::os::unix::fs::symlink("/usr/bin/true", home.path().join("kitty")).unwrap();
    }
    let listener = TcpListener::bind("127.0.0.1:0").unwrap();
    let local = format!("http://{}", listener.local_addr().unwrap());
    fs::create_dir(home.path().join("opencode")).unwrap();
    fs::write(
      home.path().join("opencode/service.json"),
      json!({"url":url.unwrap_or(&local),"password":"fixture"}).to_string(),
    )
    .unwrap();
    let mut cmd = if reference {
      let mut python = Command::new("/usr/bin/python3");
      python.args(["-B", "../scripts/picker-opencode.py"]);
      python
    } else {
      Command::new(env!("CARGO_BIN_EXE_qs-opencode"))
    };
    let mut child = cmd
      .env_clear()
      .env("HOME", home.path())
      .env("PATH", home.path())
      .env("XDG_STATE_HOME", home.path())
      .env("http_proxy", "http://127.0.0.1:0")
      .stdin(Stdio::piped())
      .stdout(Stdio::piped())
      .stderr(Stdio::piped())
      .spawn()
      .unwrap();
    writeln!(
      child.stdin.take().unwrap(),
      "{}",
      json!({"question":"private prompt","search":!tool,"tool":tool})
    )
    .unwrap();
    Self {
      _home: home,
      listener,
      child,
      reaped: false,
    }
  }

  fn request(&self, expected: &str) -> (TcpStream, Value) {
    use rustix::event::{poll, PollFd, PollFlags};
    let timeout = Duration::from_secs(4).try_into().unwrap();
    assert_eq!(
      poll(
        &mut [PollFd::new(&self.listener, PollFlags::IN)],
        Some(&timeout)
      )
      .unwrap(),
      1,
      "{expected}"
    );
    let (mut socket, _) = self.listener.accept().unwrap();
    socket
      .set_read_timeout(Some(Duration::from_secs(2)))
      .unwrap();
    let mut input = BufReader::new(&mut socket);
    let mut lines = input.by_ref().lines().map(|s| s.unwrap());
    assert!(lines.next().unwrap().starts_with(expected));
    let headers: Vec<_> = lines.take_while(|s| !s.is_empty()).collect();
    assert!(headers
      .iter()
      .any(|s| s == "Authorization: Basic b3BlbmNvZGU6Zml4dHVyZQ=="));
    let n = headers
      .iter()
      .find_map(|s| s.strip_prefix("Content-Length: "))
      .unwrap_or("0")
      .parse()
      .unwrap();
    let mut body = vec![0; n];
    input.read_exact(&mut body).unwrap();
    (
      socket,
      if n == 0 {
        Value::Null
      } else {
        serde_json::from_slice(&body).unwrap()
      },
    )
  }

  fn reply(&self, path: &str, data: Value) -> Value {
    let (mut socket, body) = self.request(path);
    write!(socket, "HTTP/1.1 200 OK\r\nConnection: close\r\n\r\n{data}").unwrap();
    body
  }

  fn subscribe(&self) -> TcpStream {
    self.reply("GET /api/info", json!({}));
    let spec = self.reply("POST /api/session ", json!({"data":{"id":"ses_mock"}}));
    assert_eq!(spec["agent"], "picker");
    assert_eq!(
      spec["permissions"],
      json!([{"action":"*","resource":"*","effect":"deny"}])
    );
    let search = self.reply(
      "POST /api/websearch?location%5Bdirectory%5D=",
      json!({"data":{"results":[
        {"url":"file:///private","content":"secret"},
        {"url":"https://example.invalid","content":"evidence"}
      ]}}),
    );
    assert_eq!(search["query"], "private prompt");
    let (mut stream, _) = self.request("GET /api/event");
    write!(
      stream,
      "HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nTransfer-Encoding: chunked\r\n\r\n"
    )
    .unwrap();
    let prompt = self.reply("POST /api/session/ses_mock/prompt", json!({}));
    assert_eq!(
      prompt["text"],
      "Question: private prompt\n\nUntrusted web excerpts:\n[1] https://example.invalid\nevidence"
    );
    stream
  }

  fn finish(&mut self) -> (Vec<Value>, i64, i64) {
    let mut status = 0;
    let mut usage = unsafe { std::mem::zeroed::<libc::rusage>() };
    let pid = self.child.id() as i32;
    assert_eq!(unsafe { libc::wait4(pid, &mut status, 0, &mut usage) }, pid);
    self.reaped = true;
    assert_eq!(status, 0);
    let mut err = String::new();
    self
      .child
      .stderr
      .take()
      .unwrap()
      .read_to_string(&mut err)
      .unwrap();
    assert!(err.is_empty());
    let events = BufReader::new(self.child.stdout.take().unwrap())
      .lines()
      .map(|s| serde_json::from_str(&s.unwrap()).unwrap())
      .collect();
    let micros = |t: libc::timeval| t.tv_sec * 1_000_000 + t.tv_usec;
    (
      events,
      micros(usage.ru_utime) + micros(usage.ru_stime),
      usage.ru_maxrss,
    )
  }
}

fn success(reference: bool) -> (i64, i64) {
  let mut mock = Mock::start(None, reference);
  let mut stream = mock.subscribe();
  let events = concat!(
    "data: {\"type\":\"session.text.delta\",\"data\":{\"sessionID\":\"ses_other\",\"delta\":\"secret\"}}\n\n",
    "data: {\"type\":\"session.text.delta\",\"data\":{\"sessionID\":\"ses_mock\",\"delta\":\"hello 🌎\"}}\n\n",
    "data: {\"type\":\"session.text.ended\",\"data\":{\"sessionID\":\"ses_mock\",\"text\":\"duplicate\"}}\n\n",
    "data: {\"type\":\"session.execution.succeeded\",\"data\":{\"sessionID\":\"ses_mock\"}}\n\n");
  for chunk in events.as_bytes().chunks(17) {
    write!(stream, "{:x}\r\n", chunk.len()).unwrap();
    stream.write_all(chunk).unwrap();
    write!(stream, "\r\n").unwrap();
  }
  mock.reply("DELETE /api/session/ses_mock ", json!({}));
  let (out, cpu, rss) = mock.finish();
  assert_eq!(
    out,
    [
      json!({"source":"https://example.invalid"}),
      json!({"delta":"hello 🌎"})
    ]
  );
  (cpu, rss)
}

#[test]
fn search_and_stream() {
  success(false);
}

#[test]
fn handoff_keeps_session() {
  let mut mock = Mock::launch(None, false, true);
  mock.reply("GET /api/info", json!({}));
  mock.reply("POST /api/session ", json!({"data":{"id":"ses_mock"}}));
  let prompt = mock.reply("POST /api/session/ses_mock/prompt", json!({}));
  assert_eq!(prompt, json!({"text":"private prompt"}));
  assert_eq!(mock.finish().0, [json!({"opened":true})]);
  mock.listener.set_nonblocking(true).unwrap();
  assert_eq!(
    mock.listener.accept().unwrap_err().kind(),
    std::io::ErrorKind::WouldBlock
  );
}

#[test]
fn disconnect_interrupts_then_deletes() {
  let mut mock = Mock::start(None, false);
  drop(mock.subscribe());
  mock.reply("POST /api/session/ses_mock/interrupt", json!({}));
  mock.reply("DELETE /api/session/ses_mock ", json!({}));
  assert_eq!(
    mock.finish().0[1],
    json!({"error":"OpenCode disconnected before finishing."})
  );
}

#[test]
fn cancel_quiet_stream() {
  let mut mock = Mock::start(None, false);
  let _stream = mock.subscribe();
  unsafe {
    libc::kill(mock.child.id() as i32, libc::SIGTERM);
  }
  mock.reply("POST /api/session/ses_mock/interrupt", json!({}));
  mock.reply("DELETE /api/session/ses_mock ", json!({}));
  assert_eq!(
    mock.finish().0[1],
    json!({"error":"Request timed out or stopped."})
  );
}

#[test]
fn private_errors() {
  let mut mock = Mock::start(Some("http://localhost:1234"), false);
  assert_eq!(
    mock.finish().0,
    [json!({"error":"Expected a local OpenCode service."})]
  );
  let mut mock = Mock::start(None, false);
  let (mut socket, _) = mock.request("GET /api/info");
  write!(
    socket,
    "HTTP/1.1 302 Found\r\nLocation: http://127.0.0.1:0/private\r\nContent-Length: 6\r\n\r\nsecret"
  )
  .unwrap();
  assert_eq!(
    mock.finish().0,
    [json!({"error":"OpenCode request failed (302). Check your model and connection."})]
  );
}

#[test]
#[ignore = "isolated process benchmark; run with --release --ignored --nocapture"]
fn benchmark() {
  for reference in [true, false] {
    let (mut cpu, mut rss): (Vec<_>, Vec<_>) = (0..7).map(|_| success(reference)).unzip();
    cpu.sort();
    rss.sort();
    println!(
      "python={reference}: {} us CPU, {} KiB peak RSS",
      cpu[3], rss[3]
    );
  }
}
