use std::{
  io::{Read, Write},
  os::unix::net::UnixListener,
  process::Command,
};

#[test]
fn wallpaper_checks_floating_fullscreen_over_private_i3_socket() {
  let dir = tempfile::tempdir().unwrap();
  std::fs::create_dir_all(dir.path().join(".local/bin")).unwrap();
  std::os::unix::fs::symlink(qs_backend::settings::home().unwrap().join(".local/bin/dayridge"),
    dir.path().join(".local/bin/dayridge")).unwrap();
  let path = dir.path().join("i3");
  let listener = UnixListener::bind(&path).unwrap();
  let server = std::thread::spawn(move || {
    let (mut socket, _) = listener.accept().unwrap();
    let mut header = [0; 14];
    socket.read_exact(&mut header).unwrap();
    assert_eq!(&header[..10], b"i3-ipc\0\0\0\0");
    assert_eq!(header[10..], 4u32.to_ne_bytes());
    let tree = br#"{"nodes":[],"floating_nodes":[{"focused":true,"fullscreen_mode":1}]}"#;
    header[6..10].copy_from_slice(&(tree.len() as u32).to_ne_bytes());
    socket.write_all(&header).unwrap();
    socket.write_all(tree).unwrap();
  });
  let status = Command::new(env!("CARGO_BIN_EXE_qs-wallpaper"))
    .env_clear()
    .env("PATH", dir.path())
    .env("HOME", dir.path())
    .env("I3SOCK", path)
    .arg("--skip-fullscreen")
    .status()
    .unwrap();
  assert_eq!(status.code(), Some(3));
  server.join().unwrap();
}
