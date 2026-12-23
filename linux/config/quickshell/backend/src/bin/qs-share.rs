fn main() {
  unsafe { libc::umask(0o077) };
  if qs_backend::clipboard::share::run().is_err() {
    std::process::exit(1);
  }
}
