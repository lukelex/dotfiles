#[test]
#[ignore = "requires dbus-run-session, PipeWire, pipewire-pulse, WirePlumber policy and pactl"]
fn resident_audio() {
  assert!(std::process::Command::new("dbus-run-session")
    .args([
      "--",
      "python3",
      "-B",
      "tests/audio_resident.py",
      env!("CARGO_BIN_EXE_qs-backend"),
    ])
    .status()
    .unwrap()
    .success());
}
