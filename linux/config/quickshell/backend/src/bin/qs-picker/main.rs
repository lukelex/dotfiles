//! GTK is only needed while a screen-share dialog is open.
mod sources;
mod ui;

use qs_backend::portal::{screens, windows};
use std::{env, io};

fn main() -> io::Result<()> {
  match env::args().skip(1).collect::<Vec<_>>().as_slice() {
    [op] if op == "emoji" => {
      // Register GTK resources even in a headless session.
      unsafe { gtk::ffi::gtk_init_check() };
      serde_json::to_writer(io::stdout().lock(), &qs_backend::picker::emoji()?)?;
      Ok(())
    }
    [op] if op == "--picker" => ui::dialog(),
    [op] if op == "--check" => sources::check(),
    _ => Err(io::Error::other("Expected --picker or --check")),
  }
}
