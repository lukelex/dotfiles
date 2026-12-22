use crate::server::Output;
use libpulse_binding::{
  def::BufferAttr,
  sample::{Format, Spec},
};
use serde::Deserialize;
use std::{
  ffi::{c_char, c_int, c_void},
  fs::OpenOptions,
  io::{self, BufRead, BufReader},
  os::unix::{fs::OpenOptionsExt, io::AsRawFd, net::UnixStream},
  path::Path,
  ptr::null,
  sync::{
    atomic::{AtomicU64, Ordering},
    mpsc,
  },
  thread,
};

// libsndfile's read-only SF_INFO and PulseAudio's blocking playback API.
#[repr(C)]
#[derive(Default)]
struct Info {
  frames: i64,
  rate: c_int,
  channels: c_int,
  format: c_int,
  sections: c_int,
  seekable: c_int,
}

#[link(name = "libsndfile.so.1", kind = "dylib", modifiers = "+verbatim")]
extern "C" {
  fn sf_open_fd(fd: c_int, mode: c_int, info: &mut Info, close: c_int) -> *mut c_void;
  fn sf_readf_float(file: *mut c_void, data: *mut f32, frames: i64) -> i64;
  fn sf_error(file: *mut c_void) -> c_int;
  fn sf_close(file: *mut c_void) -> c_int;
}

#[link(name = "pulse-simple")]
extern "C" {
  fn pa_simple_new(
    server: *const c_char,
    app: *const c_char,
    direction: c_int,
    device: *const c_char,
    name: *const c_char,
    spec: &Spec,
    map: *const c_void,
    attr: &BufferAttr,
    error: *mut c_int,
  ) -> *mut c_void;
  fn pa_simple_write(
    stream: *mut c_void,
    data: *const c_void,
    bytes: usize,
    error: *mut c_int,
  ) -> c_int;
  fn pa_simple_drain(stream: *mut c_void, error: *mut c_int) -> c_int;
  fn pa_simple_free(stream: *mut c_void);
}

struct Decoder(*mut c_void);
impl Drop for Decoder {
  fn drop(&mut self) {
    unsafe {
      sf_close(self.0);
    }
  }
}

struct Player(*mut c_void);
impl Drop for Player {
  fn drop(&mut self) {
    unsafe {
      pa_simple_free(self.0);
    }
  }
}

fn decode(path: &Path, preview: bool, mut write: impl FnMut(Spec, &[f32]) -> bool) -> bool {
  if !path.is_absolute() {
    return false;
  }
  let Ok(file) = OpenOptions::new()
    .read(true)
    .custom_flags(libc::O_NONBLOCK | libc::O_NOCTTY)
    .open(path)
  else {
    return false;
  };
  if !file.metadata().is_ok_and(|m| m.is_file()) {
    return false;
  }
  let mut info = Info::default();
  // SFM_READ, borrowing the descriptor until the decoder drops.
  let handle = unsafe { sf_open_fd(file.as_raw_fd(), 0x10, &mut info, 0) };
  if handle.is_null() {
    return false;
  }
  let decoder = Decoder(handle);
  let Ok(channels) = u8::try_from(info.channels) else {
    return false;
  };
  let spec = Spec {
    format: Format::FLOAT32NE,
    rate: info.rate as u32,
    channels,
  };
  if !spec.is_valid() {
    return false;
  }
  let mut remaining = if preview {
    10 * i64::from(spec.rate)
  } else {
    i64::MAX
  };
  let chunk = i64::from((spec.rate / 50).max(1));
  let mut samples = vec![0.; chunk as usize * channels as usize];
  let mut played = false;
  while remaining > 0 {
    // sf_readf_float writes interleaved samples, at most chunk frames.
    let frames = unsafe { sf_readf_float(decoder.0, samples.as_mut_ptr(), remaining.min(chunk)) };
    if frames <= 0 {
      return played && frames == 0 && unsafe { sf_error(decoder.0) == 0 };
    }
    let block = &mut samples[..frames as usize * channels as usize];
    for sample in &mut *block {
      *sample *= 0.5;
    }
    if !write(spec, block) {
      return false;
    }
    played = true;
    remaining -= frames;
  }
  true
}

fn play(path: &Path, preview: bool, current: impl Fn() -> bool) -> bool {
  let mut player = None;
  let ok = decode(path, preview, |spec, block| {
    if !current() {
      return false;
    }
    if player.is_none() {
      // Keep the queue short so mute/stop can discard pending audio promptly.
      let attr = BufferAttr {
        tlength: (spec.rate / 10).max(1) * u32::from(spec.channels) * 4,
        maxlength: u32::MAX,
        prebuf: u32::MAX,
        minreq: u32::MAX,
        fragsize: u32::MAX,
      };
      // PA_STREAM_PLAYBACK on the default device. All pointers are borrowed for the call.
      let stream = unsafe {
        pa_simple_new(
          null(),
          c"Quickshell".as_ptr(),
          1,
          null(),
          c"Notifications".as_ptr(),
          &spec,
          null(),
          &attr,
          std::ptr::null_mut(),
        )
      };
      if stream.is_null() {
        return false;
      }
      player = Some(Player(stream));
    }
    current()
      && unsafe {
        pa_simple_write(
          player.as_ref().unwrap().0,
          block.as_ptr().cast(),
          std::mem::size_of_val(block),
          std::ptr::null_mut(),
        ) == 0
      }
  });
  ok && current()
    && player.is_some_and(|p| unsafe { pa_simple_drain(p.0, std::ptr::null_mut()) == 0 })
}

#[derive(Deserialize)]
#[serde(tag = "action", rename_all = "lowercase")]
enum Request {
  Play {
    id: u64,
    preview: bool,
    path: String,
  },
  Stop {
    id: u64,
    preview: bool,
  },
}

pub fn stream(input: UnixStream, out: Output) -> io::Result<()> {
  // Alerts and explicit previews can overlap. Invalidate work before dropping
  // the senders so disconnects also stop playback and discard queued requests.
  let ids = [AtomicU64::new(0), AtomicU64::new(0)];
  thread::scope(|scope| {
    // A subscription alone needs no playback threads. In particular, the
    // preview lane is usually unused for the entire session.
    let mut senders = [None, None];
    let result = BufReader::new(input).lines().try_for_each(|line| {
      match serde_json::from_str(&line?) {
        Ok(Request::Play { id, preview, path }) if id != 0 => {
          let active = &ids[preview as usize];
          active.store(id, Ordering::Release);
          let tx = senders[preview as usize].get_or_insert_with(|| {
            let (tx, rx) = mpsc::channel::<(u64, String)>();
            scope.spawn(move || {
              for (id, path) in rx {
                let current = || active.load(Ordering::Acquire) == id;
                let ok = current() && play(Path::new(&path), preview, current);
                if active
                  .compare_exchange(id, 0, Ordering::AcqRel, Ordering::Relaxed)
                  .is_ok()
                {
                  let _ = out.data(serde_json::json!({ "id": id, "preview": preview, "ok": ok }));
                }
              }
            });
            tx
          });
          tx.send((id, path)).map_err(io::Error::other)?;
        }
        Ok(Request::Stop { id, preview }) => {
          let _ =
            ids[preview as usize].compare_exchange(id, 0, Ordering::AcqRel, Ordering::Relaxed);
        }
        _ => return Err(io::ErrorKind::InvalidInput.into()),
      }
      Ok(())
    });
    for id in &ids {
      id.store(0, Ordering::Release);
    }
    result
  })
}

#[cfg(test)]
mod tests {
  use super::*;
  use std::io::Write;

  #[test]
  fn channel_rejects_unknown_actions_and_stops_on_disconnect() {
    for invalid in [false, true] {
      let (input, mut control) = UnixStream::pair().unwrap();
      control
        .write_all(
          br#"{"action":"play","id":1,"preview":true,"path":"/dev/null"}
{"action":"stop","id":1,"preview":true}
"#,
        )
        .unwrap();
      if invalid {
        control.write_all(br#"{"action":"other"}"#).unwrap();
      }
      drop(control);
      assert_eq!(stream(input, Output::default()).is_err(), invalid);
    }
  }

  #[test]
  fn default_mp3_decodes_without_an_audio_server() {
    let path = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../../../sounds/icq-uh-oh.mp3");
    assert!(decode(&path, false, |_, _| true));
    assert!(!decode(&path, true, |_, _| false));
    assert!(!decode(
      Path::new("/dev/null"),
      false,
      |_, _| unreachable!()
    ));
  }

  #[test]
  fn only_previews_trim_and_both_use_half_volume() {
    let mut file = tempfile::NamedTempFile::new().unwrap();
    let frames = 88_000u32;
    file.write_all(b"RIFF").unwrap();
    file.write_all(&(36 + frames * 2).to_le_bytes()).unwrap();
    file
      .write_all(b"WAVEfmt \x10\0\0\0\x01\0\x01\0\x40\x1f\0\0\x80\x3e\0\0\x02\0\x10\0data")
      .unwrap();
    file.write_all(&(frames * 2).to_le_bytes()).unwrap();
    file.write_all(&[0, 64].repeat(frames as usize)).unwrap();
    for preview in [true, false] {
      let mut count = 0;
      assert!(decode(file.path(), preview, |_, block| {
        assert!(block.iter().all(|&sample| sample == 0.25));
        count += block.len();
        true
      }));
      assert_eq!(count, if preview { 80_000 } else { 88_000 });
    }
  }
}
