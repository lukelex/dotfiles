use std::process::Command;

#[test]
#[ignore = "requires Quickshell and a session bus daemon"]
fn quickshell_connectors() {
  let status = Command::new("dbus-run-session")
    .args([
      "--",
      "python3",
      "-B",
      "tests/connectors.py",
      env!("CARGO_BIN_EXE_qs-backend"),
    ])
    .env("PYTHONPATH", env!("CARGO_MANIFEST_DIR"))
    .status()
    .unwrap();
  assert!(status.success());
}

#[test]
fn combined_server_lifecycle() {
  let status = Command::new("dbus-run-session")
    .args([
      "--",
      "python3",
      "-B",
      "tests/server.py",
      env!("CARGO_BIN_EXE_qs-backend"),
    ])
    .env("PYTHONPATH", env!("CARGO_MANIFEST_DIR"))
    .status()
    .unwrap();
  assert!(status.success());
}

#[test]
fn webcam_stream_parity() {
  let status = Command::new("python3")
    .args([
      "-B",
      "tests/webcam_stream.py",
      env!("CARGO_BIN_EXE_qs-backend"),
    ])
    .env("PYTHONPATH", env!("CARGO_MANIFEST_DIR"))
    .status()
    .unwrap();
  assert!(status.success());
}

#[test]
#[ignore = "requires Xvfb and xinput"]
fn x11_virtual_devices() {
  let status = Command::new("python3")
    .args(["-B", "tests/x11_watch.py", env!("CARGO_BIN_EXE_qs-backend")])
    .status()
    .unwrap();
  assert!(status.success());
}

#[test]
#[ignore = "requires unprivileged user and mount namespaces"]
fn storage_mount_namespace() {
  let home = tempfile::tempdir().unwrap();
  let status = Command::new("unshare")
    .env("XDG_DATA_HOME", home.path())
    .env(
      "PARENT_MOUNT_NS",
      std::fs::read_link("/proc/self/ns/mnt").unwrap(),
    )
    .args([
      "--user",
      "--map-root-user",
      "--mount",
      "--propagation",
      "private",
      "dbus-run-session",
      "--",
      "python3",
      "-B",
      "tests/storage_watch.py",
      env!("CARGO_BIN_EXE_qs-backend"),
      "--private-mount",
    ])
    .status()
    .unwrap();
  assert!(status.success());
}

#[test]
fn storage_changes_on_private_bus() {
  let status = Command::new("dbus-run-session")
    .args([
      "--",
      "python3",
      "-B",
      "tests/storage_watch.py",
      env!("CARGO_BIN_EXE_qs-backend"),
    ])
    .status()
    .unwrap();
  assert!(status.success());
}

#[test]
fn usb_storage_fixtures() {
  let status = Command::new("node")
    .args(["--test", "../tests/usb-storage.test.cjs"])
    .env("QS_TEST_RUST_BACKEND", env!("CARGO_BIN_EXE_qs-backend"))
    .status()
    .unwrap();
  assert!(status.success());
}

#[test]
fn bluetooth_private_bus() {
  let status = Command::new("python3")
    .args(["-B", "../tests/bluetooth-agent.test.py", "PrivateBusTests"])
    .env("QS_TEST_RUST_BACKEND", env!("CARGO_BIN_EXE_qs-backend"))
    .status()
    .unwrap();
  assert!(status.success());
}

#[test]
fn input_watcher_rejects_wayland_and_missing_display() {
  for session in ["wayland", "x11"] {
    let result = Command::new(env!("CARGO_BIN_EXE_qs-backend"))
      .arg("x11-input")
      .env("XDG_SESSION_TYPE", session)
      .env_remove("DISPLAY")
      .output()
      .unwrap();
    assert!(!result.status.success());
    assert!(result.stdout.is_empty());
    assert_eq!(
      String::from_utf8_lossy(&result.stderr).contains("X11 session required"),
      session == "wayland"
    );
  }
}

#[test]
fn webcam_snapshots_match_python() {
  let status = Command::new("node")
    .args([
      "--test",
      "--test-name-pattern=direct access scanner",
      "../tests/webcam-service.test.cjs",
    ])
    .env("QS_TEST_RUST_BACKEND", env!("CARGO_BIN_EXE_qs-backend"))
    .status()
    .unwrap();
  assert!(status.success());
}
