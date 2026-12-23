use std::process::Command;

#[test]
fn concurrent_desktop_actions() {
  assert!(Command::new("python3")
    .args([
      "-B",
      "tests/bench_actions.py",
      env!("CARGO_BIN_EXE_qs-backend")
    ])
    .status()
    .unwrap()
    .success());
}

#[test]
fn wallpaper_and_battery_fixtures() {
  assert!(Command::new("dbus-run-session")
    // Use the fixture monitor geometry even on a workstation running X11.
    .env_remove("DISPLAY")
    .env_remove("HYPRLAND_INSTANCE_SIGNATURE")
    .args([
      "--",
      "sh",
      "-c",
      r#"export DBUS_SYSTEM_BUS_ADDRESS="$DBUS_SESSION_BUS_ADDRESS"
      exec node --test ../tests/wallpaper-power.test.cjs"#
    ])
    .env("QS_TEST_RUST_BACKEND", env!("CARGO_BIN_EXE_qs-backend"))
    .status()
    .unwrap()
    .success());
}

#[test]
fn brightness_fixtures() {
  assert!(Command::new("node")
    .env("DBUS_SESSION_BUS_ADDRESS", "unix:path=/nonexistent")
    .env_remove("DISPLAY")
    .env_remove("HYPRLAND_INSTANCE_SIGNATURE")
    .args([
      "--test",
      "../tests/brightness-routing.test.cjs",
      "../tests/audio-brightness-preferences.test.cjs"
    ])
    .env("QS_TEST_RUST_BACKEND", env!("CARGO_BIN_EXE_qs-backend"))
    .status()
    .unwrap()
    .success());
}

#[test]
fn desktop_helpers() {
  assert!(Command::new("dbus-run-session")
    .args([
      "--",
      "python3",
      "-B",
      "tests/helpers.py",
      env!("CARGO_BIN_EXE_qs-backend"),
      env!("CARGO_BIN_EXE_qs-desktop")
    ])
    .env("PYTHONPATH", env!("CARGO_MANIFEST_DIR"))
    .status()
    .unwrap()
    .success());
}

#[test]
fn weather_fixtures() {
  assert!(Command::new("node")
    .args(["--test", "../tests/weather.test.cjs"])
    .env("QS_TEST_RUST_BACKEND", env!("CARGO_BIN_EXE_qs-backend"))
    .status()
    .unwrap()
    .success());
}

#[test]
fn desktop_pages() {
  assert!(Command::new("dbus-run-session")
    .args(["--", "python3", "-B", "tests/pages.py"])
    .env("QS_TEST_DESKTOP", env!("CARGO_BIN_EXE_qs-desktop"))
    .env("PYTHONPATH", env!("CARGO_MANIFEST_DIR"))
    .status()
    .unwrap()
    .success());
}

#[test]
fn settings_fixtures() {
  assert!(Command::new("node")
    .env_remove("DISPLAY")
    .env_remove("HYPRLAND_INSTANCE_SIGNATURE")
    .args(["--test", "../tests/system-preferences.test.cjs"])
    .env("QS_TEST_RUST_BACKEND", env!("CARGO_BIN_EXE_qs-backend"))
    .status()
    .unwrap()
    .success());
}

#[test]
fn lock_media() {
  assert!(Command::new("dbus-run-session")
    .args([
      "--",
      "python3",
      "-B",
      "tests/lock_media.py",
      env!("CARGO_BIN_EXE_qs-backend")
    ])
    .env("PYTHONPATH", env!("CARGO_MANIFEST_DIR"))
    .status()
    .unwrap()
    .success());
}

#[test]
fn lock_widgets() {
  assert!(Command::new("dbus-run-session")
    .args([
      "--",
      "python3",
      "-B",
      "tests/service_benchmark.py",
      "--widgets",
      "--runs",
      "0"
    ])
    .env("QS_TEST_RUST_BACKEND", env!("CARGO_BIN_EXE_qs-backend"))
    .env("PYTHONPATH", env!("CARGO_MANIFEST_DIR"))
    .status()
    .unwrap()
    .success());
  assert!(Command::new("node")
    .args([
      "--test",
      "../tests/lock-screen-preferences.test.cjs",
      "../tests/lock-notifications.test.cjs"
    ])
    .env("QS_TEST_RUST_BACKEND", env!("CARGO_BIN_EXE_qs-backend"))
    .status()
    .unwrap()
    .success());
}

#[test]
fn idle_policy_and_backdrop() {
  assert!(Command::new("python3")
    .args([
      "-B",
      "tests/service_benchmark.py",
      "--locking",
      "--runs",
      "0"
    ])
    .env("QS_TEST_RUST_BACKEND", env!("CARGO_BIN_EXE_qs-backend"))
    .env("PYTHONPATH", env!("CARGO_MANIFEST_DIR"))
    .status()
    .unwrap()
    .success());
}

#[test]
fn lock_supervision() {
  assert!(Command::new("dbus-run-session")
    .args([
      "--",
      "python3",
      "-B",
      "tests/lock.py",
      env!("CARGO_BIN_EXE_qs-backend")
    ])
    .env("PYTHONPATH", env!("CARGO_MANIFEST_DIR"))
    .status()
    .unwrap()
    .success());
}

#[test]
fn display_transactions() {
  assert!(Command::new("python3")
    .args(["-B", "tests/monitors.py", env!("CARGO_BIN_EXE_qs-backend")])
    .env("PYTHONPATH", env!("CARGO_MANIFEST_DIR"))
    .status()
    .unwrap()
    .success());
}

#[test]
fn desktop_owners_and_probes() {
  assert!(Command::new("dbus-run-session")
    .args([
      "--",
      "python3",
      "-B",
      "tests/services.py",
      env!("CARGO_BIN_EXE_qs-backend")
    ])
    .env("PYTHONPATH", env!("CARGO_MANIFEST_DIR"))
    .status()
    .unwrap()
    .success());
}

#[test]
#[ignore = "requires unprivileged user, mount and network namespaces, iputils and curl"]
fn network_namespace() {
  network_fixture("tests/network.py");
}

#[test]
#[ignore = "requires private namespaces, openssl and curl-config with a default CA bundle"]
fn network_tls() {
  network_fixture("tests/network_tls.py");
}

fn network_fixture(script: &str) {
  assert!(Command::new("unshare")
    .args([
      "--user",
      "--map-root-user",
      "--mount",
      "--net",
      "--propagation",
      "private",
      "python3",
      "-B",
      script,
      env!("CARGO_BIN_EXE_network-monitor")
    ])
    .env(
      "PARENT_NET_NS",
      std::fs::read_link("/proc/self/ns/net").unwrap()
    )
    .env(
      "PARENT_MOUNT_NS",
      std::fs::read_link("/proc/self/ns/mnt").unwrap()
    )
    .status()
    .unwrap()
    .success());
}

#[test]
#[ignore = "requires private PipeWire, pipewire-pulse, WirePlumber policy, pactl and pacat"]
fn native_audio() {
  assert!(Command::new("dbus-run-session")
    .args([
      "--",
      "python3",
      "-B",
      "tests/service_benchmark.py",
      "--audio",
      "--runs",
      "0"
    ])
    .env("QS_TEST_AUDIO", env!("CARGO_BIN_EXE_qs-audio"))
    .env("PYTHONPATH", env!("CARGO_MANIFEST_DIR"))
    .status()
    .unwrap()
    .success());
}

#[test]
fn mixer_fixtures() {
  assert!(Command::new("node")
    .args(["--test", "../tests/audio-mixer.test.cjs"])
    .env("QS_TEST_RUST_BACKEND", env!("CARGO_BIN_EXE_qs-audio"))
    .status()
    .unwrap()
    .success());
}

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
