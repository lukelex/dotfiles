//! Record reader availability only. Never forward PAM messages or keyboard input.
use std::{os::unix::net::UnixDatagram, time::Instant};

#[derive(Default)]
pub(super) struct History {
  started: Option<Instant>,
  retries: usize,
}

impl History {
  fn record(&self, event: &'static str) -> String {
    let ms = self.started.map_or(0, |start| start.elapsed().as_millis());
    format!(
      "SYSLOG_IDENTIFIER=dotfiles-fingerprint\nPRIORITY=6\n\
       READER_EVENT={event}\nREADER_RETRIES={}\nREADER_ELAPSED_MS={ms}\n\
       MESSAGE=Fingerprint reader: {event} (retries={}, elapsed={ms}ms)\n",
      self.retries, self.retries
    )
  }

  pub fn event(&self, event: &'static str) {
    // A full or missing journal must never hold up the authentication loop.
    if let Ok(socket) = UnixDatagram::unbound() {
      if socket.set_nonblocking(true).is_ok() {
        let _ = socket.send_to(self.record(event).as_bytes(), "/run/systemd/journal/socket");
      }
    }
  }

  pub fn begin(&mut self, event: &'static str) {
    self.started.get_or_insert_with(Instant::now);
    self.event(event);
  }

  pub fn retry(&mut self) {
    self.retries += 1;
    self.event("retry");
  }

  pub fn finish(&mut self, event: &'static str) {
    if self.started.is_some() {
      self.event(event);
      self.started = None;
      self.retries = 0;
    }
  }
}

impl Drop for History {
  fn drop(&mut self) {
    self.finish("interrupted");
  }
}

#[cfg(test)]
mod tests {
  use super::*;
  use std::time::Duration;

  #[test]
  fn journal_fields_measure_the_whole_outage() {
    let mut history = History {
      started: Some(Instant::now() - Duration::from_millis(350)),
      retries: 2,
    };
    let record = history.record("ready");
    history.started = None;
    assert!(record.contains("\nREADER_EVENT=ready\nREADER_RETRIES=2\n"));
    let elapsed = record
      .lines()
      .find_map(|s| s.strip_prefix("READER_ELAPSED_MS="))
      .unwrap();
    assert!(elapsed.parse::<u64>().unwrap() >= 350);
  }
}
