//! Only previews and status cross the shell pipe. Keep SQLite reads independent
//! of clipboard owners, thumbnail decoding and serialized history mutations.
mod formats;
pub(crate) use formats::uri;
mod history;
mod native;
pub mod share;
mod transfer;

use history::History;
use serde::Deserialize;
use serde_json::{json, Value};
use std::{
  env, fs,
  io::{self, BufRead, Read, Write},
  path::PathBuf,
  sync::{
    atomic::{AtomicU64, Ordering::SeqCst},
    mpsc,
  },
  thread,
};

type Result<T> = std::result::Result<T, Box<dyn std::error::Error>>;
const MIB: usize = 1024 * 1024;
const TEXT: &str = "text/plain;charset=utf-8";
const URI: &str = "text/uri-list";
const IMAGES: &[&str] = &[
  "image/png",
  "image/jpeg",
  "image/webp",
  "image/gif",
  "image/bmp",
];

#[derive(Deserialize, Default)]
#[serde(default)]
struct Request {
  offer: u64,
  #[serde(skip)]
  incoming: Option<native::wayland::Incoming>,
  action: String,
  key: String,
  id: u64,
  count: usize,
  mib: usize,
}

fn send(reply: Value) -> io::Result<()> {
  let mut line = serde_json::to_vec(&reply)?;
  line.push(b'\n');
  io::stdout().lock().write_all(&line)
}

fn mutate(
  store: &mut History,
  wayland: bool,
  request: &mut Request,
  current: impl Fn() -> bool,
) -> Result<bool> {
  let key = &request.key;
  match request.action.as_str() {
    "capture" => {
      if !current() {
        return Ok(false);
      }
      let result = match request.incoming.take() {
        Some(input) => input.read(store.budget),
        None => transfer::capture(wayland, store.budget),
      };
      let Ok((mime, data)) = result else {
        return Ok(false);
      };
      if !current() {
        return Ok(false);
      }
      store.put(mime, data, current)?;
    }
    "configure" => store.configure(request.count, request.mib)?,
    "restore" => transfer::restore(wayland, store.payload(key)?)?,
    "copyFile" => {
      let paths = formats::files(key.as_bytes())?;
      if paths.len() != 1 || !paths[0].exists() {
        return Err("invalid file".into());
      }
      transfer::restore(wayland, (URI.into(), formats::uris(&paths)))?;
    }
    action => store.change(action, key)?,
  }
  Ok(true)
}

fn history_root() -> Result<PathBuf> {
  let state = env::var_os("XDG_STATE_HOME")
    .filter(|v| !v.is_empty())
    .map(PathBuf::from)
    .or_else(|| env::var_os("HOME").map(|h| PathBuf::from(h).join(".local/state")))
    .ok_or("missing state directory")?;
  Ok(state.join("dotfiles/clipboard"))
}

pub fn run() -> Result<()> {
  if let Some(mode @ ("receive" | "own" | "watch")) = env::args().nth(1).as_deref() {
    return native::run(mode);
  }
  let root = history_root()?;
  fs::create_dir_all(&root)?;
  let wayland = env::var("XDG_SESSION_TYPE").as_deref() == Ok("wayland");
  let reader = History::open(&root)?;
  if env::args().nth(1).as_deref() == Some("fallback") {
    return transfer::fallback(wayland, &reader);
  }
  let mut store = History::open(&root)?;
  let generation = AtomicU64::new(0);
  let (tx, rx) = mpsc::sync_channel::<(Request, u64)>(32);
  thread::scope(|scope| -> Result<()> {
    let epoch = &generation;
    scope.spawn(move || {
      for (mut req, serial) in rx {
        let response = match mutate(&mut store, wayland, &mut req, || {
          epoch.load(SeqCst) == serial
        }) {
          Ok(false) => continue,
          Ok(true) => store.status(),
          Err(e) => Err(e),
        };
        let mut reply = response.unwrap_or_else(|_| json!({"failed":true}));
        if req.action == "configure" && wayland {
          reply["nativeWatch"] = json!(true);
          reply["sharedWatch"] = json!(true);
        }
        reply["action"] = Value::String(req.action);
        if send(reply).is_err() {
          break;
        }
      }
    });
    let mut input = io::stdin().lock();
    let mut line = Vec::new();
    // Move the sender into the read loop so every exit closes the worker.
    let sender = tx;
    let mut watch = None;
    loop {
      line.clear();
      if input.by_ref().take(65537).read_until(b'\n', &mut line)? == 0 {
        break;
      }
      if line.len() > 65536 {
        return Err("request too long".into());
      }
      let mut req: Request = serde_json::from_slice(&line)?;
      if wayland && req.action == "watch" {
        watch = native::wayland::Watch::start(req.id).ok();
        if watch.is_none() {
          send(json!({"action":"watch","id":req.id,"fallback":true}))?;
        }
        continue;
      }
      if req.action == "pause" {
        watch = None;
      }
      if req.action == "capture" && req.offer != 0 {
        let Some(input) = watch.as_ref().and_then(|w| w.capture(req.offer).ok()) else {
          continue;
        };
        req.incoming = Some(input);
      }
      if req.action == "list" {
        let mut reply = json!({"action":"list","id":req.id});
        match reader.rows() {
          Ok(rows) => reply["rows"] = Value::Array(rows),
          Err(_) => reply["failed"] = json!(true),
        }
        send(reply)?;
        continue;
      }
      if matches!(
        req.action.as_str(),
        "pause" | "capture" | "clear" | "invalidate"
      ) {
        generation.fetch_add(1, SeqCst);
      }
      if !matches!(req.action.as_str(), "pause" | "invalidate") {
        sender
          .send((req, generation.load(SeqCst)))
          .map_err(|_| "worker stopped")?;
      }
    }
    Ok(())
  })
}
