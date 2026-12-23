use crate::{server::Output, settings, x11};
use serde::{Deserialize, Serialize};
use std::{
  io::{self, BufRead, BufReader},
  os::unix::net::UnixStream,
};

#[derive(Deserialize)]
struct Request {
  id: u64,
  command: Vec<String>,
  previous: Option<u64>,
}

#[derive(Serialize)]
struct Reply {
  id: u64,
  text: String,
  error: String,
  #[serde(skip_serializing_if = "std::ops::Not::not")]
  unchanged: bool,
}

// Never dispatch to the CLI: some commands exec other programs or print to stdout.
fn execute(command: &[&str]) -> io::Result<String> {
  match command {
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
  let mut descriptions = qs_backend::settings::Descriptions::default();
  for line in BufReader::new(input).lines() {
    let request: Request = serde_json::from_str(&line?)?;
    let command = request
      .command
      .iter()
      .map(String::as_str)
      .collect::<Vec<_>>();
    let describe = command == ["describe"];
    let result = if describe {
      descriptions.read(request.id, request.previous)
    } else {
      execute(&command)
    };
    let (text, error) = match result {
      Ok(text) => (text, String::new()),
      Err(error) => (String::new(), error.to_string()),
    };
    out.data(Reply {
      id: request.id,
      unchanged: describe && text.is_empty() && error.is_empty(),
      text,
      error,
    })?;
  }
  Ok(())
}
