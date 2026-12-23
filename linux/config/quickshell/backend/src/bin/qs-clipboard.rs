fn main() {
  // Private process: never change the shell's umask or log clipboard data.
  unsafe { libc::umask(0o077) };
  if qs_backend::clipboard::run().is_err() {
    std::process::exit(1);
  }
}
