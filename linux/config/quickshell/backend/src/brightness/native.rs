//! Only called in a disposable process. Library initialization, I2C and even
//! sysfs driver callbacks can block. The caller owns cancellation and timeout.
use super::Device;
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};
use std::{
  ffi::c_void,
  fs,
  io::{self, BufRead, Write},
  os::fd::AsFd,
  os::unix::fs::MetadataExt,
  path::Path,
};

#[derive(Serialize, Deserialize)]
pub(super) enum Request {
  Discover(bool), // true for the panel
  Access(Device, Option<Level>),
}
#[derive(Serialize, Deserialize)]
pub(super) enum Reply {
  Devices(Vec<Device>),
  Value(Level),
  Changed,
  WriteFailed,
  Unsupported,
  Uncached,
}
#[derive(Clone, Copy, Serialize, Deserialize)]
pub(super) struct Level {
  pub value: u32,
  pub max: u32,
}
#[test]
fn panel_steps_round_trip() {
  for percent in (0..=100).step_by(5) {
    let max = 38_787;
    let value = Level::percent(percent).scale(max).unwrap();
    assert_eq!(Level { value, max }.percentage(), percent);
  }
}

impl Level {
  pub fn percent(value: u32) -> Self {
    Self { value, max: 100 }
  }
  pub fn percentage(self) -> u32 {
    self.scale(100).expect("valid brightness level")
  }
  fn scale(self, max: u32) -> Option<u32> {
    if self.max == 0 || self.value > self.max || max == 0 {
      return None;
    }
    Some(
      ((u64::from(self.value) * u64::from(max) + u64::from(self.max / 2)) / u64::from(self.max))
        as u32,
    )
  }
}

pub(super) fn run(raw: &str) -> io::Result<()> {
  let request: Request = serde_json::from_str(raw)?;
  let reply = match request {
    Request::Discover(true) | Request::Access(Device::Panel(_), _) => Some(panel_reply(request)),
    _ => ddc(request, c"libddcutil.so.5"),
  };
  println!(
    "{}",
    serde_json::to_string(&reply.unwrap_or(Reply::Unsupported))?
  );
  Ok(())
}

fn panel_reply(request: Request) -> Reply {
  let missing = match request {
    Request::Access(..) => Reply::Changed,
    _ => Reply::Unsupported,
  };
  panel(Path::new("/sys/class/backlight"), request).unwrap_or(missing)
}

fn panel(root: &Path, request: Request) -> Option<Reply> {
  // Leave ambiguous auto selection to light. Never use a supplied path.
  let mut entries = fs::read_dir(root).ok()?;
  let dir = entries.next()?.ok()?.path().canonicalize().ok()?;
  if entries.next().is_some() {
    return Some(Reply::Changed);
  }
  let file = dir.join("brightness");
  let read = |name| {
    fs::read_to_string(dir.join(name))
      .ok()?
      .trim()
      .parse::<u32>()
      .ok()
  };
  let max = read("max_brightness").filter(|n| *n > 0)?;
  let meta = fs::metadata(&file).ok()?;
  let device = Device::Panel(format!("{dir:?}:{}:{}:{max}", meta.dev(), meta.ino()));
  let Request::Access(expected, set) = request else {
    return Some(Reply::Devices(vec![device]));
  };
  if expected != device {
    return Some(Reply::Changed);
  }
  if let Some(level) = set {
    let value = level.scale(max)?;
    let mut output = match fs::OpenOptions::new().write(true).open(file) {
      Ok(output) => output,
      Err(e) if e.kind() == io::ErrorKind::PermissionDenied => return Some(Reply::Unsupported),
      Err(_) => return Some(Reply::Changed),
    };
    let opened = output.metadata().ok()?;
    if opened.dev() != meta.dev() || opened.ino() != meta.ino() {
      return Some(Reply::Changed);
    }
    // Once dispatched, a failed write may already have reached the device.
    let text = value.to_string();
    if !matches!(output.write(text.as_bytes()), Ok(n) if n == text.len()) {
      return Some(Reply::WriteFailed);
    }
    return Some(Reply::Value(level));
  }
  Some(match read("brightness").filter(|n| *n <= max) {
    Some(value) => Reply::Value(Level { value, max }),
    None => Reply::Unsupported,
  })
}

// libddcutil.so.5, ddcutil_types.h: DDCA_Display_Info_List and
// DDCA_Display_Info (original API, not Display_Info2).
type Handle = *mut c_void;
#[repr(C)]
struct Info {
  marker: [u8; 4],
  number: i32,
  mode: i32,
  bus: i32,
  usb: [i32; 2],
  strings: [u8; 32],
  product: u16,
  edid: [u8; 128],
  version: [u8; 2],
  reference: Handle,
}
#[repr(C)]
struct List {
  count: i32,
  info: [Info; 0],
}

// Include the bus mapping: a dock can reuse an I2C number after hotplug.
type Connector = (std::path::PathBuf, Vec<u8>, Option<std::path::PathBuf>);
fn topology(root: &Path) -> io::Result<Vec<Connector>> {
  let mut entries = Vec::new();
  for entry in fs::read_dir(root)? {
    let path = entry?.path();
    if !path.is_dir() || !path.join("status").try_exists()? {
      continue;
    }
    let edid = fs::read(path.join("edid"))?;
    let bus = path.join("ddc");
    let mapping = if bus.try_exists()? {
      Some(bus.canonicalize()?)
    } else {
      None
    };
    entries.push((path, edid, mapping));
  }
  entries.sort();
  Ok(entries)
}

pub(super) fn serve() -> io::Result<()> {
  let socket = std::os::unix::net::UnixStream::from(io::stdin().as_fd().try_clone_to_owned()?);
  serve_on(socket, Path::new("/sys/class/drm"), c"libddcutil.so.5")
}

fn serve_on(
  mut socket: std::os::unix::net::UnixStream,
  root: &Path,
  library: &std::ffi::CStr,
) -> io::Result<()> {
  let mut cache = Cache::default();
  let mut previous = None;
  for line in io::BufReader::new(socket.try_clone()?).lines() {
    let request = serde_json::from_str(&line?)?;
    if matches!(
      request,
      Request::Discover(true) | Request::Access(Device::Panel(_), _)
    ) {
      writeln!(socket, "{}", serde_json::to_string(&panel_reply(request))?)?;
      continue;
    }
    let reply = match topology(root) {
      Ok(current) if previous.as_ref().is_some_and(|old| old != &current) => Reply::Changed,
      Ok(current) if !current.is_empty() => {
        let result = cache.call(request, library).unwrap_or(Reply::Unsupported);
        if let Reply::Devices(devices) = &result {
          if devices.iter().any(|device| {
            !current.iter().any(|(_, edid, mapping)| {
              let Device::Ddc(bus, hash) = device else {
                return false;
              };
              mapping
                .as_ref()
                .is_some_and(|path| path.ends_with(format!("i2c-{bus}")))
                && edid
                  .get(..128)
                  .is_some_and(|bytes| format!("{:x}", Sha256::digest(bytes)) == *hash)
            })
          }) {
            writeln!(socket, "{}", serde_json::to_string(&Reply::Uncached)?)?;
            return Ok(());
          }
        }
        previous = Some(current);
        result
      }
      _ if previous.is_some() => Reply::Changed,
      _ => Reply::Uncached,
    };
    writeln!(socket, "{}", serde_json::to_string(&reply)?)?;
  }
  Ok(())
}

struct Cache {
  lib: Handle,
  displays: *mut List,
}

impl Default for Cache {
  fn default() -> Self {
    Self {
      lib: std::ptr::null_mut(),
      displays: std::ptr::null_mut(),
    }
  }
}

fn ddc(request: Request, library: &std::ffi::CStr) -> Option<Reply> {
  Cache::default().call(request, library)
}

impl Cache {
  fn call(&mut self, request: Request, library: &std::ffi::CStr) -> Option<Reply> {
    // SAFETY: pin the ABI major and resolve every symbol before opening a
    // display. The list and library remain alive until this isolated process
    // exits. No handles or library-owned memory cross the process boundary.
    unsafe {
      if self.lib.is_null() {
        self.lib = libc::dlopen(library.as_ptr(), libc::RTLD_NOW | libc::RTLD_LOCAL);
      }
      let lib = self.lib;
      if lib.is_null() {
        return None;
      }
      macro_rules! symbol {
        ($name:literal, $ty:ty) => {{
          let ptr = libc::dlsym(lib, $name.as_ptr());
          if ptr.is_null() {
            return None;
          }
          std::mem::transmute::<Handle, $ty>(ptr)
        }};
      }
      let list = symbol!(
        c"ddca_get_display_info_list2",
        unsafe extern "C" fn(bool, *mut *mut List) -> i32
      );
      let open = symbol!(
        c"ddca_open_display2",
        unsafe extern "C" fn(Handle, bool, *mut Handle) -> i32
      );
      let close = symbol!(c"ddca_close_display", unsafe extern "C" fn(Handle) -> i32);
      let get = symbol!(
        c"ddca_get_non_table_vcp_value",
        unsafe extern "C" fn(Handle, u8, *mut [u8; 4]) -> i32
      );
      let set = symbol!(
        c"ddca_set_non_table_vcp_value",
        unsafe extern "C" fn(Handle, u8, u8, u8) -> i32
      );
      if self.displays.is_null() {
        let mut displays = std::ptr::null_mut();
        if list(false, &mut displays) != 0 || displays.is_null() {
          return Some(Reply::Changed);
        }
        self.displays = displays;
      }
      let displays = self.displays;
      let count = (*displays).count;
      if !(0..=256).contains(&count) {
        return Some(Reply::Changed);
      }
      let infos = std::slice::from_raw_parts(
        std::ptr::addr_of!((*displays).info).cast::<Info>(),
        count as usize,
      );
      let mut devices = Vec::new();
      for info in infos {
        if info.marker != *b"DDIN" {
          return Some(Reply::Changed);
        }
        if info.mode != 0 || info.number <= 0 || info.bus < 0 {
          continue;
        }
        let device = Device::Ddc(info.bus as u32, format!("{:x}", Sha256::digest(info.edid)));
        if let Request::Access(expected, level) = &request {
          if expected != &device {
            continue;
          }
          let mut handle = std::ptr::null_mut();
          if info.reference.is_null()
            || open(info.reference, false, &mut handle) != 0
            || handle.is_null()
          {
            return None;
          }
          let mut bytes = [0; 4];
          let result = (|| {
            if get(handle, 0x10, &mut bytes) != 0 {
              return None;
            }
            let [mh, ml, sh, sl] = bytes;
            let max = u32::from(u16::from_be_bytes([mh, ml]));
            let value = u32::from(u16::from_be_bytes([sh, sl]));
            if max == 0 || value > max {
              return None;
            }
            if let Some(level) = level {
              let [hi, lo] = (level.scale(max)? as u16).to_be_bytes();
              if set(handle, 0x10, hi, lo) != 0 {
                return Some(Reply::WriteFailed);
              }
              return Some(Reply::Value(*level));
            }
            Some(Reply::Value(Level { value, max }))
          })();
          close(handle);
          return result;
        }
        devices.push(device);
      }
      Some(if matches!(request, Request::Discover(_)) {
        Reply::Devices(devices)
      } else {
        Reply::Changed
      })
    }
  }
}

#[test]
fn panel_scales_and_restores_exact_level_and_rejects_replacement() {
  let tmp = tempfile::tempdir().unwrap();
  let root = tmp.path();
  let dir = root.join("panel");
  fs::create_dir(&dir).unwrap();
  fs::write(dir.join("max_brightness"), "4095\n").unwrap();
  let file = dir.join("brightness");
  fs::write(&file, "2051\n").unwrap();
  let Some(Reply::Devices(devices)) = panel(root, Request::Discover(true)) else {
    panic!()
  };
  let access = |level| panel(root, Request::Access(devices[0].clone(), level)).unwrap();
  let Reply::Value(saved) = access(None) else {
    panic!()
  };
  assert_eq!(saved.percentage(), 50);
  access(Some(Level::percent(25)));
  assert_eq!(fs::read_to_string(&file).unwrap().trim(), "1024");
  access(Some(saved));
  assert_eq!(fs::read_to_string(&file).unwrap().trim(), "2051");
  fs::create_dir(root.join("another")).unwrap();
  assert!(matches!(access(Some(Level::percent(0))), Reply::Changed));
  fs::remove_dir(root.join("another")).unwrap();
  fs::rename(&file, dir.join("old")).unwrap();
  fs::write(&file, "42").unwrap();
  assert!(matches!(access(Some(saved)), Reply::Changed));
  assert_eq!(fs::read_to_string(&file).unwrap(), "42");
}

#[test]
fn fake_ddc_library_checks_abi_scaling_and_reused_bus() {
  // Development headers are optional, just like the runtime library.
  if !Path::new("/usr/include/ddcutil_c_api.h").exists() {
    return;
  }
  let tmp = tempfile::tempdir().unwrap();
  let source = tmp.path().join("fake.c");
  let library = tmp.path().join("fake.so");
  fs::write(&source, r#"
#include <ddcutil_c_api.h>
static DDCA_Display_Info_List displays = { .ct=1, .info={{
  .marker="DDIN", .dispno=1, .path.path.i2c_busno=7, .edid_bytes={1}, .dref=(void*)1
}} };
static unsigned level = 500, scans = 0;
int ddca_get_display_info_list2(bool invalid, DDCA_Display_Info_List **out) { *out=&displays; return invalid || ++scans>1; }
int ddca_open_display2(void *ref, bool wait, void **handle) { *handle=ref; return wait; }
int ddca_close_display(void *handle) { return 0; }
int ddca_get_non_table_vcp_value(void *h, unsigned char code, DDCA_Non_Table_Vcp_Value *v) {
  *v=(DDCA_Non_Table_Vcp_Value){3,232,level>>8,level}; return code!=16;
}
int ddca_set_non_table_vcp_value(void *h, unsigned char code, unsigned char hi, unsigned char lo) {
  level=hi*256+lo; return code!=16 || level==600;
}
"#).unwrap();
  assert!(std::process::Command::new("cc")
    .args(["-shared", "-fPIC", "-o"])
    .arg(&library)
    .arg(source)
    .status()
    .unwrap()
    .success());
  let lib = std::ffi::CString::new(library.as_os_str().as_encoded_bytes()).unwrap();
  let connector = tmp.path().join("card0-DP-1");
  fs::create_dir(&connector).unwrap();
  fs::write(connector.join("status"), "connected").unwrap();
  fs::create_dir(tmp.path().join("i2c-7")).unwrap();
  std::os::unix::fs::symlink("../i2c-7", connector.join("ddc")).unwrap();
  let mut edid = [0u8; 128];
  edid[0] = 1;
  fs::write(connector.join("edid"), edid).unwrap();
  let (mut client, peer) = std::os::unix::net::UnixStream::pair().unwrap();
  client
    .set_read_timeout(Some(std::time::Duration::from_secs(2)))
    .unwrap();
  let root = tmp.path().to_owned();
  let worker = std::thread::spawn(move || serve_on(peer, &root, &lib).unwrap());
  let mut call = |req: Request| {
    writeln!(client, "{}", serde_json::to_string(&req).unwrap()).unwrap();
    let mut reply = String::new();
    io::BufReader::new(&client).read_line(&mut reply).unwrap();
    serde_json::from_str::<Reply>(&reply).unwrap()
  };
  let Reply::Devices(devices) = call(Request::Discover(false)) else {
    panic!()
  };
  let access = |level| Request::Access(devices[0].clone(), level);
  let Reply::Value(before) = call(access(None)) else {
    panic!()
  };
  assert_eq!(before.percentage(), 50);
  call(access(Some(Level::percent(75))));
  assert!(matches!(
    call(Request::Access(
      Device::Ddc(7, "different".into()),
      Some(before)
    )),
    Reply::Changed
  ));
  let Reply::Value(after) = call(access(None)) else {
    panic!()
  };
  assert_eq!(after.value, 750);
  assert!(matches!(
    call(access(Some(Level::percent(60)))),
    Reply::WriteFailed
  ));
  assert!(matches!(
    call(access(None)),
    Reply::Value(Level { value: 600, .. })
  ));
  fs::write(connector.join("edid"), [9; 128]).unwrap();
  assert!(matches!(call(access(Some(before))), Reply::Changed));
  drop(client);
  worker.join().unwrap();
}
