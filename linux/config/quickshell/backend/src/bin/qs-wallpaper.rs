use std::os::unix::process::CommandExt;

fn main() -> std::io::Result<()> {
  Err(
    qs_backend::dayridge()?
      .args(std::env::args_os().skip(1))
      .exec(),
  )
}
