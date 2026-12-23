fn main() {
  let args: Vec<_> = std::env::args().skip(1).collect();
  let result = (|| {
    if args.iter().any(|a| a == "--skip-fullscreen") && qs_backend::wallpaper_studio::fullscreen()?
    {
      std::process::exit(3);
    }
    qs_backend::wallpaper_studio::run(&args)
  })();
  if let Err(error) = result {
    eprintln!("{error}");
    std::process::exit(1);
  }
}
