use super::*;
use std::os::unix::fs::symlink;

#[test]
fn lock_only_extends_idle_wait_with_complete_event_coverage() {
  assert_eq!(lock_delay(true, false), Duration::from_secs(4));
  for (covered, active) in [(false, false), (true, true), (false, true)] {
    assert_eq!(lock_delay(covered, active), Duration::from_secs(1));
  }
}

#[test]
fn longer_descriptor_targets_do_not_match_camera_prefixes() -> io::Result<()> {
  let root = tempfile::tempdir()?;
  let fd = root.path().join("123/fd");
  fs::create_dir_all(&fd)?;
  symlink("/dev/video10", fd.join("1"))?;
  symlink("/dev/video1 (deleted)", fd.join("2"))?;
  let devices = Devices::from([(PathBuf::from("/dev/video1"), "Camera".into())]);
  assert!(consumers(&devices, root.path())?.is_empty());
  Ok(())
}

#[test]
fn reconcile_idle_open_close_lost_watch_and_replacement() -> io::Result<()> {
  let root = tempfile::tempdir()?;
  let proc = root.path();
  let sys = proc.join("sys");
  let device = proc.join("camera");
  fs::write(&device, "")?;
  let devices = Devices::from([(device.clone(), "Fixture".into())]);
  let mut monitor = Monitor::new();
  assert!(monitor.sample(&sys, &devices, proc, true)?);
  assert!(!monitor.wait(Duration::ZERO, &io::stdout())?.unwrap());
  assert!(!monitor.sample(&sys, &devices, proc, false)?);
  monitor.deadline = Instant::now();
  assert!(monitor.sample(&sys, &devices, proc, false)?);

  let handle = fs::File::open(&device)?;
  fs::create_dir_all(proc.join("123/fd"))?;
  symlink(&device, proc.join("123/fd/1"))?;
  assert!(monitor
    .wait(Duration::from_secs(1), &io::stdout())?
    .unwrap());
  assert!(monitor.sample(&sys, &devices, proc, true)?);
  assert_eq!(monitor.users.len(), 1);
  assert!(monitor.sample(&sys, &devices, proc, false)?);
  drop(handle);
  fs::remove_file(proc.join("123/fd/1"))?;
  assert!(monitor
    .wait(Duration::from_secs(1), &io::stdout())?
    .unwrap());
  assert!(monitor.sample(&sys, &devices, proc, true)?);
  assert!(monitor.users.is_empty());

  fs::remove_file(&device)?;
  assert!(monitor.sample(&sys, &devices, proc, false)?);
  assert!(monitor.sample(&sys, &devices, proc, false)?);
  fs::write(&device, "")?;
  assert!(monitor.sample(&sys, &devices, proc, false)?);
  assert!(!monitor.sample(&sys, &devices, proc, false)?);
  monitor.fd = None;
  assert!(monitor.sample(&sys, &devices, proc, false)?);
  assert!(monitor.sample(&sys, &devices, proc, false)?);
  Ok(())
}

#[test]
fn only_skip_idle_reconciliation_when_every_uvc_node_is_unpinned() -> io::Result<()> {
  let root = tempfile::tempdir()?;
  let sys = root.path().join("sys");
  let proc = root.path().join("proc");
  let module = sys.join("module/uvcvideo");
  let count = module.join("refcnt");
  fs::create_dir_all(&module)?;
  fs::create_dir_all(proc.join("123/fd"))?;
  let mut devices = Devices::new();
  for name in ["video0", "video2"] {
    let path = root.path().join(name);
    fs::write(&path, "")?;
    devices.insert(path, name.into());
    let driver = sys.join(name).join("device/driver");
    fs::create_dir_all(&driver)?;
    symlink(&module, driver.join("module"))?;
  }
  fs::write(&count, "0\n")?;
  let mut monitor = Monitor::new();
  assert!(monitor.sample(&sys, &devices, &proc, true)?);
  monitor.deadline = Instant::now();
  assert!(!monitor.sample(&sys, &devices, &proc, false)?);

  // No open notification: the independent four-second check must find it.
  let link = proc.join("123/fd/4");
  symlink(root.path().join("video2"), &link)?;
  fs::write(&count, "1\n")?;
  monitor.deadline = Instant::now();
  assert!(monitor.sample(&sys, &devices, &proc, false)?);
  assert_eq!(monitor.users.len(), 1);
  fs::remove_file(link)?;
  fs::write(&count, "0\n")?;
  assert!(monitor.sample(&sys, &devices, &proc, false)?);
  assert!(monitor.users.is_empty());
  assert!(monitor.sample(&sys, &devices, &proc, true)?);

  for invalid in ["", "garbage", "-1", "2"] {
    fs::write(&count, invalid)?;
    monitor.deadline = Instant::now();
    assert!(monitor.sample(&sys, &devices, &proc, false)?);
  }
  fs::remove_file(&count)?;
  assert!(!uvc_idle(&sys, &devices));
  fs::write(&count, "0")?;
  let other = sys.join("module/other");
  fs::create_dir(&other)?;
  fs::write(other.join("refcnt"), "0")?;
  let owner = sys.join("video2/device/driver/module");
  fs::remove_file(&owner)?;
  symlink(other, owner)?;
  monitor.deadline = Instant::now();
  assert!(monitor.sample(&sys, &devices, &proc, false)?);
  Ok(())
}

#[test]
fn incomplete_cgroup_trees_are_not_authoritative() -> io::Result<()> {
  let root = tempfile::tempdir()?;
  let path = root.path();
  let child = path.join("session");
  fs::create_dir(&child)?;
  fs::write(path.join("cgroup.stat"), "nr_descendants 1\n")?;
  fs::write(path.join("cgroup.procs"), "1\n")?;
  assert!(pids::live(path).is_err());
  fs::write(
    child.join("cgroup.procs"),
    format!("{}\n123\n", std::process::id()),
  )?;
  assert!(pids::live(path)?.contains(&123));
  fs::write(path.join("cgroup.procs"), "")?;
  assert!(pids::live(path).is_err());
  fs::write(path.join("cgroup.procs"), "1\n")?;
  fs::write(path.join("cgroup.stat"), "nr_descendants 2\n")?;
  assert!(pids::live(path).is_err());
  Ok(())
}

#[test]
fn partial_metadata_is_never_cached() -> io::Result<()> {
  let sys = tempfile::tempdir()?;
  let capture = sys.path().join("video0");
  let metadata = sys.path().join("video1");
  fs::create_dir(&capture)?;
  fs::create_dir(&metadata)?;
  fs::write(capture.join("index"), "0")?;
  fs::write(capture.join("name"), "Fixture")?;
  for invalid in ["", "bad"] {
    fs::write(metadata.join("index"), invalid)?;
    let (devices, complete) = inventory(sys.path())?;
    assert_eq!(devices.len(), 1);
    assert!(!complete);
  }
  fs::write(metadata.join("index"), "1")?;
  assert!(inventory(sys.path())?.1);
  fs::remove_file(capture.join("name"))?;
  assert!(!inventory(sys.path())?.1);
  Ok(())
}

#[test]
fn discovers_a_real_open_descriptor_without_camera_access() -> io::Result<()> {
  let file = tempfile::NamedTempFile::new()?;
  let devices = Devices::from([(file.path().to_owned(), "fixture".into())]);
  assert_eq!(consumers(&devices, Path::new("/proc"))?.len(), 1);
  drop(file);
  assert!(consumers(&devices, Path::new("/proc"))?.is_empty());
  Ok(())
}
