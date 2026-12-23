fn main() {
  let args: Vec<_> = std::env::args().skip(1).collect();
  let result = (|| {
    if args.iter().any(|a| a == "--skip-fullscreen") && qs_backend::wallpaper_studio::fullscreen()?
    {
      std::process::exit(3);
    }
    // Accept the same internal worker invocation as qs-backend.
    if matches!(args.as_slice(), [cmd, op, ..] if cmd == "wallpaper" && op == "--raster") {
      return qs_backend::wallpaper_studio::run(&args[1..]);
    }
    qs_backend::wallpaper_studio::run(&args)
  })();
  if let Err(error) = result {
    eprintln!("{error}");
    std::process::exit(1);
  }
}
