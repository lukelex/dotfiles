//! Sample only while the connectivity panel is visible. QML owns the mapping
//! from interface names to the current NetworkManager device objects.
use crate::server::Output;
use rustix::{
  event::{poll, PollFd, PollFlags},
  time::{clock_gettime, ClockId},
};
use serde::Serialize;
use std::{collections::HashMap, fs, io, os::unix::net::UnixStream, time::Duration};

#[derive(Default)]
struct Sampler {
  previous: HashMap<String, (u64, u64)>,
  time: Duration,
}

#[derive(Debug, Serialize, PartialEq)]
struct Rate {
  download: f64,
  upload: f64,
}

impl Sampler {
  fn sample<'a>(&mut self, text: &'a str, now: Duration) -> HashMap<&'a str, Rate> {
    let seconds = now.saturating_sub(self.time).as_secs_f64();
    let mut next = HashMap::new();
    let mut rates = HashMap::new();
    for line in text.lines() {
      let Some((name, fields)) = line.rsplit_once(':') else {
        continue;
      };
      let name = name.trim();
      let mut fields = fields.split_ascii_whitespace();
      let rx = fields.next().and_then(|s| s.parse::<u64>().ok());
      let tx = fields.nth(7).and_then(|s| s.parse::<u64>().ok());
      let (Some(rx), Some(tx), Some(_)) = (rx, tx, fields.nth(6)) else {
        continue;
      };
      next.insert(name.to_owned(), (rx, tx));
      let Some(&(old_rx, old_tx)) = self.previous.get(name) else {
        continue;
      };
      if seconds > 0.0 && seconds <= 5.0 && rx >= old_rx && tx >= old_tx {
        rates.insert(
          name,
          Rate {
            download: (rx - old_rx) as f64 / seconds,
            upload: (tx - old_tx) as f64 / seconds,
          },
        );
      }
    }
    self.previous = next;
    self.time = now;
    rates
  }
}

pub fn stream(input: UnixStream, out: Output) -> io::Result<()> {
  let mut sampler = Sampler::default();
  let timeout = Duration::from_secs(1).try_into().unwrap();
  loop {
    let text = fs::read_to_string("/proc/net/dev").unwrap_or_default();
    // Include suspended time so a resume cannot produce a burst of traffic.
    let now = clock_gettime(ClockId::Boottime);
    out.data(sampler.sample(&text, Duration::new(now.tv_sec as u64, now.tv_nsec as u32)))?;
    if poll(&mut [PollFd::new(&input, PollFlags::IN)], Some(&timeout))? != 0 {
      return Ok(());
    }
  }
}

#[cfg(test)]
mod tests {
  use super::*;

  #[test]
  fn counters_reset_on_gaps_replacement_and_suspend() {
    let mut sampler = Sampler::default();
    let row = |n| format!(" eth0: {n} 0 0 0 0 0 0 0 20 0 0 0 0 0 0 0");
    let t = Duration::from_secs;
    let base = 1_u64 << 54;
    assert!(sampler.sample(&row(base), t(1)).is_empty());
    assert_eq!(
      sampler.sample(&row(base + 1), t(3))["eth0"],
      Rate {
        download: 0.5,
        upload: 0.0
      }
    );
    assert!(sampler.sample(&row(1), t(4)).is_empty());
    assert!(sampler.sample(&row(2), t(12)).is_empty());
    assert!(sampler.sample("eth0: 0", t(13)).is_empty());
    assert!(sampler.sample(&row(3), t(14)).is_empty());
  }
}
