use std::os::unix::process::CommandExt;

fn main() -> std::io::Result<()> {
  let args: Vec<_> = std::env::args_os().skip(1).collect();
  Err(qs_backend::wallpaper_command(&args)?.exec())
}
