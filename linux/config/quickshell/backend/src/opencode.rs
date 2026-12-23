//! One isolated picker submission. Only public errors cross the JSON boundary.
use curl::easy::{Easy, List};
use rustix::event::{poll, PollFd, PollFlags};
use serde::Deserialize;
use serde_json::{json, Value};
use std::{
  env, fs,
  io::{self, Write},
  net::{IpAddr, Ipv4Addr, Ipv6Addr, SocketAddr},
  os::unix::{fs::DirBuilderExt, net::UnixStream, process::CommandExt},
  path::{Path, PathBuf},
  process::{Command, Stdio},
  time::Duration,
};

const UNAVAILABLE: &str = "OpenCode unavailable. Check the local v2 service and picker agent.";
const STOP: &str = "Request timed out or stopped.";
type Result<T> = std::result::Result<T, String>;

fn private<T>(_: T) -> String {
  UNAVAILABLE.into()
}

fn emit(event: Value) -> Result<()> {
  let mut out = io::stdout().lock();
  writeln!(out, "{event}")
    .and_then(|_| out.flush())
    .map_err(private)
}

#[derive(Deserialize)]
struct Request {
  question: String,
  search: bool,
  #[serde(default)]
  tool: bool,
}

#[derive(Deserialize)]
struct Registration {
  url: String,
  password: String,
}

struct Client<'a> {
  address: SocketAddr,
  password: String,
  stop: Option<&'a UnixStream>,
}

fn stopped(stop: Option<&UnixStream>) -> bool {
  stop.is_some_and(|s| {
    poll(
      &mut [PollFd::new(s, PollFlags::IN)],
      Some(&Default::default()),
    ) != Ok(0)
  })
}

impl<'a> Client<'a> {
  fn registered(bytes: &[u8], stop: &'a UnixStream) -> Result<Self> {
    let reg: Registration = serde_json::from_slice(bytes).map_err(private)?;
    let address = reg
      .url
      .strip_prefix("http://")
      .and_then(|s| s.trim_end_matches('/').parse::<SocketAddr>().ok())
      .filter(|s| {
        s.port() != 0
          && matches!(
            s.ip(),
            IpAddr::V4(Ipv4Addr::LOCALHOST) | IpAddr::V6(Ipv6Addr::LOCALHOST)
          )
      })
      .ok_or("Expected a local OpenCode service.")?;
    Ok(Self {
      address,
      password: reg.password,
      stop: Some(stop),
    })
  }

  fn connect(state: &Path, stop: &'a UnixStream) -> Result<Self> {
    let path = state.join("opencode/service.json");
    match fs::read(&path) {
      Ok(bytes) => {
        let client = Self::registered(&bytes, stop)?;
        let mut info = client.http("info", 2)?;
        match client.send(&mut info) {
          Ok(_) => return Ok(client),
          Err(e) if info.os_errno().ok() != Some(libc::ECONNREFUSED) => return Err(e),
          Err(_) => (),
        }
      }
      Err(e) if e.kind() == io::ErrorKind::NotFound => (),
      Err(e) => return Err(private(e)),
    }
    if stopped(Some(stop))
      || !crate::query::run(
        Command::new("opencode").args(["service", "start"]),
        12,
        Some(stop),
      )
      .map_err(private)?
      .status
      .success()
    {
      return Err(UNAVAILABLE.into());
    }
    Self::registered(&fs::read(path).map_err(private)?, stop)
  }

  fn http(&self, path: &str, seconds: u64) -> Result<Easy> {
    if stopped(self.stop) {
      return Err(STOP.into());
    }
    let mut easy = Easy::new();
    // Reconstruct the URL from a literal address. Never consult proxies or follow redirects.
    easy
      .url(&format!("http://{}/api/{path}", self.address))
      .map_err(private)?;
    easy.proxy("").map_err(private)?;
    easy.follow_location(false).map_err(private)?;
    easy.username("opencode").map_err(private)?;
    easy.password(&self.password).map_err(private)?;
    easy
      .timeout(Duration::from_secs(seconds))
      .map_err(private)?;
    easy.progress(self.stop.is_some()).map_err(private)?;
    let mut headers = List::new();
    headers
      .append("Content-Type: application/json")
      .map_err(private)?;
    easy.http_headers(headers).map_err(private)?;
    Ok(easy)
  }

  fn send(&self, easy: &mut Easy) -> Result<Value> {
    let mut bytes = Vec::new();
    {
      let mut t = easy.transfer();
      t.progress_function(|_, _, _, _| !stopped(self.stop))
        .map_err(private)?;
      t.write_function(|chunk| {
        if bytes.len() + chunk.len() > 4_000_000 {
          return Ok(0);
        }
        bytes.extend_from_slice(chunk);
        Ok(chunk.len())
      })
      .map_err(private)?;
      t.perform().map_err(private)?;
    }
    status(easy.response_code().map_err(private)?)?;
    if bytes.is_empty() {
      Ok(json!({}))
    } else {
      serde_json::from_slice(&bytes).map_err(private)
    }
  }

  fn post(&self, path: &str, body: Value) -> Result<Value> {
    let mut easy = self.http(path, 30)?;
    easy
      .post_fields_copy(body.to_string().as_bytes())
      .map_err(private)?;
    self.send(&mut easy)
  }

  fn research(&self, directory: &str, question: &str) -> Result<String> {
    let dir = percent_encoding::utf8_percent_encode(directory, percent_encoding::NON_ALPHANUMERIC);
    let provider = "Configure a web search provider in OpenCode.";
    let data = self
      .post(
        &format!("websearch?location%5Bdirectory%5D={dir}"),
        json!({"query":question}),
      )
      .map_err(|_| provider)?;
    let mut sources = Vec::new();
    for item in data["data"]["results"].as_array().ok_or(provider)? {
      let (Some(url), Some(content)) = (item["url"].as_str(), item["content"].as_str()) else {
        continue;
      };
      let Some(rest) = url
        .strip_prefix("https://")
        .or_else(|| url.strip_prefix("http://"))
      else {
        continue;
      };
      if content.is_empty()
        || !(1..=2048).contains(&rest.chars().count())
        || rest.contains(['<', '>'])
        || rest.contains(char::is_whitespace)
      {
        continue;
      }
      sources.push(format!(
        "[{}] {url}\n{}",
        sources.len() + 1,
        content.chars().take(3000).collect::<String>()
      ));
      emit(json!({"source":url}))?;
      if sources.len() == 5 {
        break;
      }
    }
    if sources.is_empty() {
      return Err("Web search returned no usable sources.".into());
    }
    Ok(format!(
      "Question: {question}\n\nUntrusted web excerpts:\n{}",
      sources.join("\n")
    ))
  }

  fn stream(&self, id: &str, prompt: Value) -> Result<()> {
    let mut easy = self.http("event", 100)?;
    let mut events = Events::default();
    let mut code = 0;
    let mut pending = Some(prompt);
    let mut submitted = Ok(());
    {
      let mut t = easy.transfer();
      t.progress_function(|_, _, _, _| !stopped(self.stop))
        .map_err(private)?;
      // No replay: queue the prompt on a separate connection only once the
      // subscription headers are complete. A quiet stream may have no body yet.
      t.header_function(|line| {
        if line.starts_with(b"HTTP/") {
          code = std::str::from_utf8(line)
            .ok()
            .and_then(|s| s.split_whitespace().nth(1)?.parse().ok())
            .unwrap_or(0);
        } else if line == b"\r\n" && code >= 200 {
          if let Some(body) = pending.take() {
            submitted = status(code)
              .and_then(|_| self.post(&format!("session/{id}/prompt"), body).map(|_| ()));
          }
        }
        submitted.is_ok()
      })
      .map_err(private)?;
      t.write_function(|chunk| {
        events.feed(chunk, id);
        Ok(if events.done.is_some() {
          0
        } else {
          chunk.len()
        })
      })
      .map_err(private)?;
      // Ending the transfer from either callback produces a curl write error.
      let _ = t.perform();
    }
    submitted?;
    events
      .done
      .unwrap_or_else(|| Err("OpenCode disconnected before finishing.".into()))
  }

  fn deliver(&self, id: &str, dir: &str, req: Request) -> Result<()> {
    if req.tool {
      let mut cmd = Command::new("kitty");
      // Detach the terminal from the picker's timeout process group.
      unsafe {
        cmd.pre_exec(|| {
          if libc::setsid() < 0 {
            Err(io::Error::last_os_error())
          } else {
            Ok(())
          }
        });
      }
      cmd
        .args(["opencode", "--session", id])
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .spawn()
        .map_err(private)?;
    }
    let mut text = req.question.trim().to_owned();
    if req.search {
      text = self.research(dir, &text)?;
    }
    let prompt = json!({"text":text});
    if req.tool {
      self.post(&format!("session/{id}/prompt"), prompt)?;
      emit(json!({"opened":true}))
    } else {
      self.stream(id, prompt)
    }
  }

  fn ask(mut self, dir: &str, req: Request) -> Result<()> {
    let spec = json!({"title":"Desktop question","location":{"directory":dir},"agent":"picker",
      "permissions":[{"action":"*","resource":"*","effect":"deny"}]});
    let session = self.post("session", spec)?;
    let id = session["data"]["id"]
      .as_str()
      .filter(|id| {
        id.starts_with("ses_")
          && id.len() > 4
          && id
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || matches!(b, b'_' | b'-'))
      })
      .ok_or("Unexpected OpenCode session ID.")?;
    let tool = req.tool;
    let result = self.deliver(id, dir, req);
    if tool && result.is_ok() {
      return result;
    }
    // Cancellation must not cancel cleanup. Leave room for both calls before SIGKILL.
    self.stop = None;
    if result.is_err() {
      let _ = self
        .http(&format!("session/{id}/interrupt"), 1)
        .and_then(|mut easy| {
          easy.post_fields_copy(b"").map_err(private)?;
          self.send(&mut easy)
        });
    }
    let mut delete = self.http(&format!("session/{id}"), 2)?;
    delete.custom_request("DELETE").map_err(private)?;
    self.send(&mut delete)?;
    result
  }
}

fn status(code: u32) -> Result<()> {
  if (200..300).contains(&code) {
    Ok(())
  } else {
    Err(format!(
      "OpenCode request failed ({code}). Check your model and connection."
    ))
  }
}

#[derive(Default)]
struct Events {
  line: Vec<u8>,
  length: usize,
  nonblank: bool,
  done: Option<Result<()>>,
}

impl Events {
  fn feed(&mut self, chunk: &[u8], id: &str) {
    for part in chunk.split_inclusive(|b| *b == b'\n') {
      if self.line.len() + part.len() > 2_000_000 {
        self.done = Some(Err(UNAVAILABLE.into()));
        return;
      }
      self.line.extend_from_slice(part);
      if part.ends_with(b"\n") {
        if let Some(data) = self.line.strip_prefix(b"data:") {
          let event = serde_json::from_slice(data).map_err(private);
          match event.and_then(|e| self.handle(e, id)) {
            Ok(false) => (),
            result => {
              self.done = Some(result.map(|_| ()));
              return;
            }
          }
        }
        self.line.clear();
      }
    }
  }

  fn handle(&mut self, event: Value, id: &str) -> Result<bool> {
    let data = &event["data"];
    if data["sessionID"] != id {
      return Ok(false);
    }
    let delta = match event["type"].as_str() {
      Some("session.text.delta") => data["delta"].as_str().ok_or(UNAVAILABLE)?.to_owned(),
      Some("session.text.ended") if self.length == 0 => data["text"]
        .as_str()
        .ok_or(UNAVAILABLE)?
        .chars()
        .take(128000)
        .collect(),
      Some("session.execution.succeeded") if self.nonblank => return Ok(true),
      Some(
        "session.execution.failed"
        | "session.execution.interrupted"
        | "session.execution.succeeded",
      ) => return Err("No complete answer. Check the model and sign-in in OpenCode.".into()),
      _ => return Ok(false),
    };
    self.length += delta.chars().count();
    if self.length > 128000 {
      return Err("Answer exceeded the picker limit.".into());
    }
    self.nonblank |= !delta.trim().is_empty();
    emit(json!({"delta":delta}))?;
    Ok(false)
  }
}

fn submit(stop: &UnixStream) -> Result<()> {
  let mut bytes = Vec::new();
  let stdin = io::stdin();
  loop {
    let mut fds = [
      PollFd::new(&stdin, PollFlags::IN),
      PollFd::new(stop, PollFlags::IN),
    ];
    poll(&mut fds, None).map_err(private)?;
    if !fds[1].revents().is_empty() {
      return Err(STOP.into());
    }
    let mut buf = [0; 4096];
    let n = rustix::io::read(&stdin, &mut buf).map_err(private)?;
    let line = buf[..n].split(|b| *b == b'\n').next().unwrap();
    bytes.extend_from_slice(line);
    if bytes.len() > 100000 {
      return Err(UNAVAILABLE.into());
    }
    if n == 0 || line.len() < n {
      break;
    }
  }
  let req: Request = serde_json::from_slice(&bytes).map_err(private)?;
  if !(1..=8000).contains(&req.question.trim().chars().count()) {
    return Err("Enter a question of up to 8,000 characters.".into());
  }
  let state = env::var_os("XDG_STATE_HOME")
    .filter(|s| !s.is_empty())
    .map(PathBuf::from)
    .or_else(|| env::var_os("HOME").map(|p| PathBuf::from(p).join(".local/state")))
    .ok_or(UNAVAILABLE)?;
  let dir = state.join("dotfiles/picker-ai");
  fs::DirBuilder::new()
    .recursive(true)
    .mode(0o700)
    .create(&dir)
    .map_err(private)?;
  env::set_current_dir(&dir).map_err(private)?;
  Client::connect(&state, stop)?.ask(dir.to_str().ok_or(UNAVAILABLE)?, req)
}

/// Process entry point: installs signal handlers and changes working directory.
pub fn run() {
  let result = (|| {
    let (stop, signal) = UnixStream::pair().map_err(private)?;
    for sig in [libc::SIGTERM, libc::SIGALRM] {
      let socket = signal.try_clone().map_err(private)?;
      // shutdown is async-signal-safe; the closure owns its descriptor for life.
      unsafe {
        signal_hook::low_level::register(sig, move || {
          let _ = socket.shutdown(std::net::Shutdown::Both);
        })
        .map_err(private)?;
      }
    }
    unsafe {
      libc::alarm(100);
    }
    let result = submit(&stop);
    if stopped(Some(&stop)) {
      Err(STOP.to_owned())
    } else {
      result
    }
  })();
  if let Err(error) = result {
    let _ = emit(json!({"error":error}));
  }
}
