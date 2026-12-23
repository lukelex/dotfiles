use std::{
  env,
  io::{self, BufRead, Read},
};

fn main() -> io::Result<()> {
  let mode = env::args()
    .nth(1)
    .ok_or_else(|| io::Error::other("Missing mode"))?;
  let mut input = String::new();
  if !matches!(mode.as_str(), "keywords" | "fx") {
    io::stdin().lock().take(128 * 1024).read_line(&mut input)?;
  }
  let result = qs_backend::picker::lookup(&mode, &input)?;
  serde_json::to_writer(io::stdout().lock(), &result)?;
  Ok(())
}
