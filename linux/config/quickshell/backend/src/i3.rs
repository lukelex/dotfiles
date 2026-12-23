use serde_json::Value;
use std::{
  env,
  io::{self, Read, Write},
  os::unix::net::UnixStream,
  time::Duration,
};

const TIMEOUT: Duration = Duration::from_secs(2);

pub fn i3_request(kind: u32, payload: &str) -> io::Result<UnixStream> {
  let path = match env::var_os("I3SOCK").filter(|s| !s.is_empty()) {
    Some(path) => path,
    None => {
      let result = crate::query::run(
        std::process::Command::new("i3").arg("--get-socketpath"),
        2,
        None,
      )?;
      if !result.status.success() {
        return Err(io::Error::other("No i3 socket"));
      }
      String::from_utf8_lossy(&result.stdout).trim().into()
    }
  };
  let mut socket = UnixStream::connect(path)?;
  socket.set_read_timeout(Some(TIMEOUT))?;
  socket.set_write_timeout(Some(TIMEOUT))?;
  let mut header = [0u8; 14];
  header[..6].copy_from_slice(b"i3-ipc");
  header[6..10].copy_from_slice(&(payload.len() as u32).to_ne_bytes());
  header[10..].copy_from_slice(&kind.to_ne_bytes());
  socket.write_all(&header)?;
  socket.write_all(payload.as_bytes())?;
  Ok(socket)
}

pub fn i3_reply(socket: &mut UnixStream, kind: u32) -> io::Result<Value> {
  i3_decode(socket, kind)
}

pub fn i3_decode<T: serde::de::DeserializeOwned>(
  socket: &mut UnixStream,
  kind: u32,
) -> io::Result<T> {
  let mut header = [0u8; 14];
  socket.read_exact(&mut header)?;
  let size = u32::from_ne_bytes(header[6..10].try_into().unwrap()) as usize;
  if &header[..6] != b"i3-ipc" || header[10..] != kind.to_ne_bytes() || size > 16 * 1024 * 1024 {
    return Err(io::Error::other("Invalid i3 reply"));
  }
  let mut bytes = vec![0; size];
  socket.read_exact(&mut bytes)?;
  Ok(serde_json::from_slice(&bytes)?)
}
