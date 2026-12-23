use dbus::{
  arg::{PropMap, Variant},
  channel::{MatchingReceiver, Sender},
  message::MatchRule,
  Message, Path,
};
use std::{
  collections::HashMap,
  fs,
  io::{BufRead, BufReader},
  process::{Child, Command, Stdio},
  sync::{Arc, Mutex},
  thread,
  time::Duration,
};

const SERVICE: &str = "org.freedesktop.UDisks2";
const ROOT: &str = "/org/freedesktop/UDisks2";
const DEVICE: &str = "/org/freedesktop/UDisks2/block_devices/fixture1";
const DRIVE: &str = "/org/freedesktop/UDisks2/drives/fixture";
type Objects = HashMap<Path<'static>, HashMap<String, PropMap>>;

#[derive(Default)]
struct State {
  present: bool,
  mounted: bool,
  system: bool,
  mounts: usize,
  reads: usize,
  manual: Vec<String>,
  deny: bool,
}

fn objects(state: &State) -> Objects {
  let mut result = Objects::new();
  if !state.present {
    return result;
  }
  let mut drive = PropMap::new();
  drive.insert("ConnectionBus".into(), Variant(Box::new("usb".to_owned())));
  drive.insert("TimeMediaDetected".into(), Variant(Box::new(123u64)));
  result.insert(
    DRIVE.into(),
    HashMap::from([(format!("{SERVICE}.Drive"), drive)]),
  );
  let mut block = PropMap::new();
  block.insert("Device".into(), Variant(Box::new(b"/dev/mock1\0".to_vec())));
  block.insert("Drive".into(), Variant(Box::new(Path::new(DRIVE).unwrap())));
  block.insert("HintIgnore".into(), Variant(Box::new(false)));
  block.insert("HintSystem".into(), Variant(Box::new(state.system)));
  block.insert("HintAuto".into(), Variant(Box::new(true)));
  block.insert("IdUsage".into(), Variant(Box::new("filesystem".to_owned())));
  block.insert("IdUUID".into(), Variant(Box::new("fixture".to_owned())));
  let mut filesystem = PropMap::new();
  let points: Vec<Vec<u8>> = if state.mounted {
    vec![b"/fixture\0".to_vec()]
  } else {
    vec![]
  };
  filesystem.insert("MountPoints".into(), Variant(Box::new(points)));
  result.insert(
    DEVICE.into(),
    HashMap::from([
      (format!("{SERVICE}.Block"), block),
      (format!("{SERVICE}.Partition"), PropMap::new()),
      (format!("{SERVICE}.Filesystem"), filesystem),
    ]),
  );
  result
}

struct Daemon(Child);
impl Drop for Daemon {
  fn drop(&mut self) {
    let _ = self.0.kill();
    let _ = self.0.wait();
  }
}

fn measure(pid: u32) {
  let ticks = || {
    fs::read_to_string(format!("/proc/{pid}/stat"))
      .unwrap()
      .split_whitespace()
      .skip(13)
      .take(2)
      .map(|v| v.parse::<u64>().unwrap())
      .sum::<u64>()
  };
  thread::sleep(Duration::from_millis(500));
  let before = ticks();
  thread::sleep(Duration::from_secs(2));
  let stats = fs::read_to_string(format!("/proc/{pid}/smaps_rollup")).unwrap();
  eprintln!(
    "idle ticks/2s: {}; {}",
    ticks() - before,
    stats
      .lines()
      .filter(|v| v.starts_with("Pss:") || v.starts_with("Rss:"))
      .collect::<Vec<_>>()
      .join(", ")
  );
}

#[test]
fn private_udisks() {
  let dir = tempfile::tempdir().unwrap();
  let root = dir.path();
  let prefs = root.join("preferences.json");
  fs::copy("../../system-settings/preferences.json", &prefs).unwrap();
  let config = root.join("bus.conf");
  fs::write(
    &config,
    format!(
      r#"<busconfig><listen>unix:path={}/bus</listen>
    <policy context="default"><allow user="*"/><allow own="*"/><allow send_destination="*"/>
    <allow receive_sender="*"/></policy></busconfig>"#,
      root.display()
    ),
  )
  .unwrap();
  let mut daemon = Daemon(
    Command::new("dbus-daemon")
      .arg(format!("--config-file={}", config.display()))
      .args(["--nofork", "--print-address=1"])
      .stdout(Stdio::piped())
      .spawn()
      .unwrap(),
  );
  let address = BufReader::new(daemon.0.stdout.take().unwrap())
    .lines()
    .next()
    .unwrap()
    .unwrap();
  let bus = Arc::new(dbus::blocking::SyncConnection::new_address(&address).unwrap());
  bus.request_name(SERVICE, false, false, true).unwrap();
  let state = Arc::new(Mutex::new(State::default()));
  let mock = state.clone();
  bus.start_receive(
    MatchRule::new_method_call(),
    Box::new(move |msg, conn| {
      let mut s = mock.lock().unwrap();
      let reply = match msg.member().as_deref() {
        Some("GetManagedObjects") => {
          s.reads += 1;
          msg.method_return().append1(objects(&s))
        }
        Some("Get") => msg.method_return().append1(Variant("2.10.1")),
        Some(op @ ("Mount" | "Unmount")) => {
          assert_eq!(&*msg.path().unwrap(), DEVICE);
          assert_eq!(&*msg.destination().unwrap(), &*conn.unique_name());
          let options: PropMap = msg.read1().unwrap();
          if options.is_empty() {
            s.manual.push(op.into());
          } else {
            assert_eq!(
              dbus::arg::prop_cast::<bool>(&options, "auth.no_user_interaction"),
              Some(&true)
            );
            s.mounts += 1;
          }
          if s.deny {
            msg.error(
              &"org.freedesktop.UDisks2.Error.NotAuthorized".into(),
              c"Denied",
            )
          } else if op == "Unmount" {
            msg.method_return()
          } else {
            msg.method_return().append1("/fixture")
          }
        }
        _ => msg.method_return(),
      };
      conn.send(reply).unwrap();
      true
    }),
  );
  let server = bus.clone();
  thread::spawn(move || while server.process(Duration::from_millis(25)).is_ok() {});
  let command = |program: &str| {
    let mut cmd = Command::new(program);
    cmd
      .env_clear()
      .env("HOME", root)
      .env("XDG_RUNTIME_DIR", root)
      .env("PATH", "/usr/bin")
      .env("DOTFILES_PREFERENCES", &prefs)
      .env("DBUS_SYSTEM_BUS_ADDRESS", &address)
      .env("DBUS_SESSION_BUS_ADDRESS", &address);
    cmd
  };
  let run = |args: &[&str]| {
    assert!(command(env!("CARGO_BIN_EXE_qs-backend"))
      .arg("usb-storage")
      .args(args)
      .status()
      .unwrap()
      .success());
  };
  let pidfile = root.join(format!(
    "dotfiles-usb-storage-{}.pid",
    rustix::process::getuid().as_raw()
  ));
  let pid = || {
    fs::read_to_string(&pidfile)
      .unwrap()
      .trim()
      .parse::<u32>()
      .unwrap()
  };
  if std::env::var_os("QS_MEASURE_AUTOMOUNT").is_some() {
    let legacy = Daemon(command("udiskie").arg("-a").spawn().unwrap());
    measure(legacy.0.id());
    drop(legacy);
    run(&["startup"]);
    measure(pid());
    run(&["automount", "off"]);
    return;
  }
  state.lock().unwrap().present = true;
  {
    use std::os::unix::fs::PermissionsExt;
    for (name, body) in [
      (
        "lsblk",
        r#"echo '{"blockdevices":[{"type":"disk","tran":"usb","disk-seq":9007199254740993,"children":[{"type":"part","path":"/dev/mock1"}]}]}'"#,
      ),
      ("udisksctl", r#"echo "$@" >> "$HOME/fallback""#),
    ] {
      let file = root.join(name);
      fs::write(&file, format!("#!/bin/sh\n{body}\n")).unwrap();
      fs::set_permissions(file, fs::Permissions::from_mode(0o755)).unwrap();
    }
    let manual = |op: &str, path: &str, seq: &str| {
      command(env!("CARGO_BIN_EXE_qs-backend"))
        .env("PATH", root)
        .env("QS_STORAGE_UTIL_LINUX", "1")
        .args(["usb-storage", op, path, seq])
        .output()
        .unwrap()
    };
    let seq = "9007199254740993";
    if let Ok(binary) = std::env::var("QS_MEASURE_USB") {
      for _ in 0..50 {
        assert!(command(&binary)
          .env("PATH", root)
          .env("QS_STORAGE_UTIL_LINUX", "1")
          .args(["usb-storage", "mount", "/dev/mock1", seq])
          .output()
          .unwrap()
          .status
          .success());
      }
      let mut usage = std::mem::MaybeUninit::uninit();
      // SAFETY: getrusage initializes the output on success.
      let usage = unsafe {
        assert_eq!(
          libc::getrusage(libc::RUSAGE_CHILDREN, usage.as_mut_ptr()),
          0
        );
        usage.assume_init()
      };
      let micros = |t: libc::timeval| t.tv_sec * 1_000_000 + t.tv_usec;
      eprintln!(
        "50 mounts: {} us CPU, {} KiB max RSS, {} native calls",
        micros(usage.ru_utime) + micros(usage.ru_stime),
        usage.ru_maxrss,
        state.lock().unwrap().manual.len()
      );
      return;
    }
    assert!(!manual("mount", "/dev/mock1", "9007199254740992")
      .status
      .success());
    assert!(!manual("mount", "/dev/other", seq).status.success());
    assert_eq!(
      manual("mount", "/dev/mock1", seq).stdout,
      b"Mounted /dev/mock1 at /fixture\n"
    );
    assert_eq!(
      manual("unmount", "/dev/mock1", seq).stdout,
      b"Unmounted /dev/mock1\n"
    );
    state.lock().unwrap().deny = true;
    let denied = manual("mount", "/dev/mock1", seq);
    assert!(!denied.status.success());
    assert!(String::from_utf8_lossy(&denied.stderr).contains("Denied"));
    assert!(!root.join("fallback").exists());
    let mut s = state.lock().unwrap();
    assert_eq!(s.manual, ["Mount", "Unmount", "Mount"]);
    s.deny = false;
    s.reads = 0;
  }
  thread::scope(|scope| {
    scope.spawn(|| run(&["startup"]));
    run(&["startup"]);
  });
  let first = pid();
  run(&["startup"]);
  assert_eq!(first, pid());
  assert_eq!(state.lock().unwrap().reads, 1);
  assert_eq!(state.lock().unwrap().mounts, 0);
  run(&["automount", "on"]);
  assert_eq!(state.lock().unwrap().mounts, 1);
  let change = |present, mounted, system, expected| {
    let reads = {
      let mut s = state.lock().unwrap();
      s.present = present;
      s.mounted = mounted;
      s.system = system;
      s.reads
    };
    bus
      .send(
        Message::new_signal(
          ROOT,
          "org.freedesktop.DBus.ObjectManager",
          if present {
            "InterfacesAdded"
          } else {
            "InterfacesRemoved"
          },
        )
        .unwrap(),
      )
      .unwrap();
    for _ in 0..100 {
      thread::sleep(Duration::from_millis(10));
      let s = state.lock().unwrap();
      if s.reads > reads && s.mounts == expected {
        return;
      }
    }
    panic!(
      "expected {expected} mounts, got {}",
      state.lock().unwrap().mounts
    );
  };
  change(true, true, false, 1);
  change(true, false, false, 1);
  change(false, false, false, 1);
  change(true, false, true, 1);
  change(true, false, false, 2);
  run(&["automount", "off"]);
  assert!(!pidfile.exists());
  run(&["startup"]);
  assert!(!pidfile.exists());
  run(&["automount", "on"]);
  use rustix::{
    event::{poll, PollFd, PollFlags},
    process::{pidfd_open, Pid, PidfdFlags},
  };
  let worker = pidfd_open(Pid::from_raw(pid() as i32).unwrap(), PidfdFlags::empty()).unwrap();
  assert!(command("python3")
    .args([
      "-B",
      "../../system-settings/usb-storage.py",
      "automount",
      "off"
    ])
    .status()
    .unwrap()
    .success());
  assert!(!pidfile.exists());
  assert_eq!(
    poll(
      &mut [PollFd::new(&worker, PollFlags::IN)],
      Some(&Duration::from_secs(2).try_into().unwrap()),
    )
    .unwrap(),
    1
  );
}
