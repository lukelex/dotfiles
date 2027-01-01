//! Adapters for the backend command line and resident Settings channel.
use std::{
  ffi::OsString,
  io::{self, BufRead, BufReader},
  os::unix::{net::UnixStream, process::CommandExt},
  path::PathBuf,
};

pub fn previews(input: UnixStream, out: crate::server::Output) -> io::Result<()> {
  #[derive(serde::Deserialize)]
  struct Request {
    id: u64,
    path: PathBuf,
  }
  for line in BufReader::new(input).lines() {
    let req: Request = serde_json::from_str(&line?)?;
    // Keep header reads in the resident preview channel during rapid navigation.
    let size = (req.path.is_absolute() && req.path.is_file())
      .then(|| imagesize::size(&req.path).ok())
      .flatten()
      .filter(|dim| dim.width > 0 && dim.height > 0)
      .map(|dim| (dim.width, dim.height));
    out.data(serde_json::json!({"id":req.id,"size":size}))?;
  }
  Ok(())
}

pub fn run(args: &[OsString]) -> io::Result<()> {
  Err(qs_backend::wallpaper_command(args)?.exec())
}

pub fn action(args: &[&str]) -> io::Result<String> {
  let ["wallpaper", rest @ ..] = args else {
    return Err(io::Error::other("Invalid wallpaper action"));
  };
  if !matches!(
    rest.first(),
    Some(&("choose" | "startup" | "previous" | "random" | "restore"))
  ) {
    return Err(io::Error::other("Invalid wallpaper action"));
  }
  let output = qs_backend::query::run(qs_backend::dayridge()?.args(rest), 60, None)?;
  if !output.status.success() {
    return Err(io::Error::other(
      String::from_utf8_lossy(&output.stderr).trim().to_owned(),
    ));
  }
  Ok(
    String::from_utf8(output.stdout)
      .map_err(io::Error::other)?
      .trim_end_matches('\n')
      .to_owned(),
  )
}
