//! GTK is only needed while a screen-share dialog is open.
mod sources;
mod ui;

use qs_backend::portal::{screens, windows};
use std::{env, io};

fn main() -> io::Result<()> {
  match env::args().skip(1).collect::<Vec<_>>().as_slice() {
    [op] if op == "--picker" => ui::dialog(),
    [op] if op == "--check" => sources::check(),
    _ => Err(io::Error::other("Expected --picker or --check")),
  }
}
