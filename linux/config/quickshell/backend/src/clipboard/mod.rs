//! One-shot transfers and read-only access to Pickbolt history for Quick Share.
mod formats;
mod history;
pub mod share;
mod transfer;

pub(crate) use formats::uri;
use history::History;
use std::{env, path::PathBuf};

type Result<T> = std::result::Result<T, Box<dyn std::error::Error>>;
const MIB: usize = 1024 * 1024;
const TEXT: &str = "text/plain;charset=utf-8";
const URI: &str = "text/uri-list";
const IMAGES: &[&str] = &[
  "image/png",
  "image/jpeg",
  "image/webp",
  "image/gif",
  "image/bmp",
];

fn history_root() -> Result<PathBuf> {
  let state = env::var_os("XDG_STATE_HOME")
    .filter(|v| !v.is_empty())
    .map(PathBuf::from)
    .or_else(|| env::var_os("HOME").map(|h| PathBuf::from(h).join(".local/state")))
    .ok_or("missing state directory")?;
  Ok(state.join("dotfiles/clipboard"))
}
