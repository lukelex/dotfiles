//! One-shot settings CLI. Page payloads travel on stdin, never argv.
use std::{
  env,
  io::{self, BufRead, Read},
};

fn execute() -> Result<(), Box<dyn std::error::Error>> {
  let mut cli = env::args().skip(1);
  let page = cli.next().ok_or("Missing page")?;
  let action = if page == "theme" {
    cli.next().unwrap_or_else(|| "toggle".into())
  } else {
    cli.next().ok_or("Missing action")?
  };
  let mut args = vec!["desktop", &page, &action];
  let mode;
  let payload = match (page.as_str(), action.as_str()) {
    ("theme", _) | ("updates", "scheduled") => serde_json::Value::Null,
    ("appearance", "restore") => {
      mode = cli.next().ok_or("Missing theme")?;
      args.push(&mode);
      serde_json::Value::Null
    }
    _ => {
      let mut line = String::new();
      io::stdin().lock().take(1024 * 1024).read_line(&mut line)?;
      serde_json::from_str(&line)?
    }
  };
  if page == "fingerprints" {
    return qs_backend::fingerprints::run(&action, payload);
  }
  let output = qs_backend::desktop::action(&args, payload)?;
  if !output.is_empty() {
    println!("{output}");
  }
  Ok(())
}
fn main() {
  if let Err(error) = execute() {
    eprintln!("{error}");
    std::process::exit(1);
  }
}
