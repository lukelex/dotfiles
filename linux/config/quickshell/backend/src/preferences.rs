use crate::{server::Output, settings, x11};
use serde::Deserialize;
use serde_json::json;
use std::{
  io::{self, BufRead, BufReader},
  os::unix::net::UnixStream,
};

#[derive(Deserialize)]
struct Request {
  id: u64,
  command: Vec<String>,
}

// Never dispatch to the CLI: some commands exec other programs or print to stdout.
fn execute(command: &[&str]) -> io::Result<String> {
  match command {
    ["describe"] => return settings::describe(),
    ["profiles", action, url, keys] => return settings::profiles::run(action, url, keys),
    ["describe-input"] => return Ok(x11::snapshot()?.to_string()),
    ["patch", raw] | ["patch", raw, _] => {
      let expected = command
        .get(2)
        .map(|s| serde_json::from_str(s))
        .transpose()?;
      settings::update(serde_json::from_str(raw)?, expected)?;
    }
    ["apply", section] => settings::apply_section(section)?,
    ["apply-x11-input"] => settings::apply_x11_input()?,
    _ => return Err(io::Error::other("Invalid preferences command")),
  }
  Ok(String::new())
}

pub fn stream(input: UnixStream, out: Output) -> io::Result<()> {
  for line in BufReader::new(input).lines() {
    let request: Request = serde_json::from_str(&line?)?;
    let command = request
      .command
      .iter()
      .map(String::as_str)
      .collect::<Vec<_>>();
    let (text, error) = match execute(&command) {
      Ok(text) => (text, String::new()),
      Err(error) => (String::new(), error.to_string()),
    };
    out.data(json!({"id":request.id,"text":text,"error":error}))?;
  }
  Ok(())
}
