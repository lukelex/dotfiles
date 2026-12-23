//! Adapters for the backend command line and resident Settings channel.
use qs_backend::wallpaper_studio;
use std::{
  ffi::OsString,
  io::{self, BufRead, BufReader},
  os::unix::net::UnixStream,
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
    let size = wallpaper_studio::image_size(&req.path);
    out.data(serde_json::json!({"id":req.id,"size":size}))?;
  }
  Ok(())
}

pub fn run(args: &[OsString]) -> io::Result<()> {
  let args = args
    .iter()
    .map(|s| {
      s.to_str()
        .map(str::to_owned)
        .ok_or_else(|| io::Error::other("Invalid wallpaper path"))
    })
    .collect::<io::Result<Vec<_>>>()?;
  wallpaper_studio::run(&args)
}

pub fn action(args: &[&str]) -> io::Result<String> {
  let ["wallpaper", rest @ ..] = args else {
    return Err(io::Error::other("Invalid wallpaper action"));
  };
  wallpaper_studio::apply(rest)
}
