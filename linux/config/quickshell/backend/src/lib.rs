pub mod desktop;
pub mod hypr;
pub mod notify;
pub mod query;
pub mod systemd;

use std::{
  fs,
  io::{self, Write},
  os::unix::fs::PermissionsExt,
  path::Path,
};

/// Same-directory atomic replacement, shared with the Python settings tools.
pub fn atomic(path: &Path, contents: &str) -> io::Result<()> {
  let dir = path
    .parent()
    .ok_or_else(|| io::Error::other("Missing settings directory"))?;
  fs::create_dir_all(dir)?;
  let mut tmp = tempfile::NamedTempFile::new_in(dir)?;
  tmp.write_all(contents.as_bytes())?;
  tmp
    .as_file()
    .set_permissions(fs::Permissions::from_mode(0o644))?;
  tmp.as_file().sync_all()?;
  tmp.persist(path).map_err(|e| e.error)?;
  Ok(())
}
