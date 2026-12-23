use curl::{
  easy::{Easy2, Handler, IpResolve, WriteError},
  multi::{Easy2Handle, Multi},
};
use rustix::net::{
  self, ipproto,
  netlink::SocketAddrNetlink,
  sockopt::{set_socket_timeout, Timeout},
  AddressFamily, RecvFlags, SendFlags, SocketFlags, SocketType,
};
use serde_json::{json, Value};
use std::{
  ffi::CStr,
  fs, io,
  net::{Ipv4Addr, SocketAddrV4, ToSocketAddrs},
  os::unix::fs::MetadataExt,
  path::Path,
  sync::mpsc::{self, SyncSender},
  thread,
  time::{Duration, Instant},
};

pub fn result(start: Instant, response: io::Result<String>) -> Value {
  timed_result(start.elapsed(), response)
}
fn timed_result(elapsed: Duration, response: io::Result<String>) -> Value {
  let ok = response.is_ok();
  let mut row = json!({"ok":ok,"exit_code":if ok {0}else{1},"ms":elapsed.as_millis()});
  row["output"] = Value::String(response.unwrap_or_else(|e| e.to_string()));
  row
}

// Ask the kernel for the selected route, including policy routing and VPNs.
// /proc/net/route only exposes the main table.
fn route() -> io::Result<Value> {
  let fd = net::socket_with(
    AddressFamily::NETLINK,
    SocketType::RAW,
    SocketFlags::CLOEXEC,
    None,
  )?;
  set_socket_timeout(&fd, Timeout::Recv, Some(Duration::from_secs(2)))?;
  let mut req = [0u8; 36]; // nlmsghdr, rtmsg, RTA_DST + IPv4
  req[0..4].copy_from_slice(&36u32.to_ne_bytes());
  req[4..6].copy_from_slice(&libc::RTM_GETROUTE.to_ne_bytes());
  req[6..8].copy_from_slice(&(libc::NLM_F_REQUEST as u16).to_ne_bytes());
  req[16] = libc::AF_INET as u8;
  req[17] = 32;
  req[28..30].copy_from_slice(&8u16.to_ne_bytes());
  req[30..32].copy_from_slice(&libc::RTA_DST.to_ne_bytes());
  req[32..].fill(1);
  net::sendto(&fd, &req, SendFlags::empty(), &SocketAddrNetlink::new(0, 0))?;
  let mut data = [0; 4096];
  let (len, _) = net::recv(&fd, &mut data[..], RecvFlags::empty())?;
  parse_route(&data[..len])
}

fn parse_route(data: &[u8]) -> io::Result<Value> {
  let invalid = || io::Error::other("No IPv4 route to 1.1.1.1");
  if data.len() < 28 || data[4..6] != libc::RTM_NEWROUTE.to_ne_bytes() {
    return Err(invalid());
  }
  let len = u32::from_ne_bytes(data[..4].try_into().unwrap()) as usize;
  let mut attrs = data.get(28..len).ok_or_else(invalid)?;
  let mut entry = json!({"dst":"1.1.1.1"});
  while attrs.len() >= 4 {
    let size = u16::from_ne_bytes([attrs[0], attrs[1]]) as usize;
    let kind = u16::from_ne_bytes([attrs[2], attrs[3]]);
    if size < 4 || size > attrs.len() {
      return Err(invalid());
    }
    if let Ok(bytes) = <[u8; 4]>::try_from(&attrs[4..size]) {
      match kind {
        libc::RTA_OIF => {
          let mut buf = [0; libc::IF_NAMESIZE];
          // SAFETY: if_indextoname writes a terminated name to IF_NAMESIZE bytes on success.
          let name = unsafe { libc::if_indextoname(u32::from_ne_bytes(bytes), buf.as_mut_ptr()) };
          if name.is_null() {
            return Err(io::Error::last_os_error());
          }
          entry["dev"] = json!(unsafe { CStr::from_ptr(name) }.to_string_lossy());
        }
        libc::RTA_GATEWAY => entry["gateway"] = json!(Ipv4Addr::from(bytes)),
        libc::RTA_PREFSRC => entry["prefsrc"] = json!(Ipv4Addr::from(bytes)),
        _ => {}
      }
    }
    attrs = attrs.get(size.next_multiple_of(4)..).unwrap_or_default();
  }
  if entry["dev"].is_null() {
    return Err(invalid());
  }
  Ok(entry)
}

fn ping(addr: Ipv4Addr) -> Value {
  let start = Instant::now();
  // Linux ping sockets supply the identifier and checksum. On systems that
  // restrict ping_group_range retain the capability-aware iputils fallback.
  let Ok(fd) = net::socket_with(
    AddressFamily::INET,
    SocketType::DGRAM,
    SocketFlags::CLOEXEC,
    Some(ipproto::ICMP),
  ) else {
    return super::command(&["ping", "-n", "-c", "1", "-W", "2", &addr.to_string()]);
  };
  result(
    start,
    (|| -> io::Result<String> {
      net::connect(&fd, &SocketAddrV4::new(addr, 0))?;
      set_socket_timeout(&fd, Timeout::Recv, Some(Duration::from_secs(2)))?;
      let mut packet = [0u8; 64];
      packet[0] = 8;
      packet[7] = 1;
      net::send(&fd, &packet, SendFlags::empty())?;
      let (n, _) = net::recv(&fd, &mut packet[..], RecvFlags::empty())?;
      if n < 8 || packet[..2] != [0, 0] || packet[6..8] != [0, 1] {
        return Err(io::Error::other("Invalid ICMP echo reply"));
      }
      Ok(format!(
        "{n} bytes from {addr}: icmp_seq=1 time={:.3} ms",
        start.elapsed().as_secs_f64() * 1000.
      ))
    })(),
  )
}

// Bound NSS latency without accumulating stuck threads or accepting a late
// response as the result of the next sample.
type Answer = (Instant, io::Result<String>);
struct Resolver(SyncSender<mpsc::Sender<Answer>>);
impl Resolver {
  pub fn new() -> Self {
    let (tx, rx) = mpsc::sync_channel::<mpsc::Sender<Answer>>(1);
    thread::spawn(move || {
      for reply in rx {
        let answer = lookup();
        let _ = reply.send((Instant::now(), answer));
      }
    });
    Self(tx)
  }
  // Collect after HTTPS. Judge DNS by completion time, not the time at
  // which the main thread happens to collect its private reply.
  fn query(&self) -> impl FnOnce() -> Value {
    let start = Instant::now();
    let (tx, rx) = mpsc::channel();
    let failure = self
      .0
      .try_send(tx)
      .err()
      .map(|e| result(start, Err(io::Error::other(e))));
    let timeout = Duration::from_secs(4);
    move || {
      if let Some(error) = failure {
        return error;
      }
      let answer = rx
        .recv_timeout(timeout.saturating_sub(start.elapsed()))
        .map_err(io::Error::other);
      match answer {
        Ok((end, data)) if end - start <= timeout => timed_result(end - start, data),
        Ok(_) => timed_result(
          timeout,
          Err(io::Error::other(mpsc::RecvTimeoutError::Timeout)),
        ),
        Err(e) => timed_result(start.elapsed().min(timeout), Err(e)),
      }
    }
  }
}

fn lookup() -> io::Result<String> {
  addresses(("example.com", 0).to_socket_addrs()?)
}

fn addresses(addrs: impl Iterator<Item = std::net::SocketAddr>) -> io::Result<String> {
  use std::fmt::Write;
  let mut ips = String::new();
  for addr in addrs.filter(|addr| addr.is_ipv4()) {
    if !ips.is_empty() {
      ips.push('\n');
    }
    write!(ips, "{}", addr.ip()).unwrap();
  }
  if ips.is_empty() {
    return Err(io::Error::other("No IPv4 addresses"));
  }
  Ok(ips)
}

struct Headers(String);
impl Handler for Headers {
  fn write(&mut self, bytes: &[u8]) -> Result<usize, WriteError> {
    Ok(bytes.len())
  }
  fn header(&mut self, line: &[u8]) -> bool {
    if let Some(status) = line.strip_prefix(b"HTTP/") {
      self.0 = String::from_utf8_lossy(status)
        .split_whitespace()
        .next()
        .unwrap_or_default()
        .to_owned()
    }
    true
  }
}

pub struct Https {
  multi: Multi,
  bundle: Option<(u64, u64, i64, i64)>,
}

impl Https {
  pub fn new() -> Self {
    Self {
      multi: Multi::new(),
      bundle: None,
    }
  }

  // Share libcurl's parsed CA store only while its backing file is unchanged.
  // A directory of issuers can change in place without changing the directory.
  fn bundle() -> Option<(u64, u64, i64, i64)> {
    let version = curl::Version::get();
    if version.capath().is_some() {
      return None;
    }
    let m = fs::metadata(version.cainfo()?).ok()?;
    Some((m.dev(), m.ino(), m.ctime(), m.ctime_nsec()))
  }

  fn request(&self, url: &str, ipv4: bool) -> io::Result<Easy2Handle<Headers>> {
    let mut easy = Easy2::new(Headers(String::new()));
    easy.url(url)?;
    easy.noproxy("*")?;
    easy.connect_timeout(Duration::from_secs(2))?;
    easy.timeout(Duration::from_secs(3))?;
    easy.fail_on_error(true)?;
    // Diagnostics need a fresh lookup, connection and handshake every time.
    easy.dns_cache_timeout(Duration::ZERO)?;
    easy.fresh_connect(true)?;
    easy.forbid_reuse(true)?;
    easy.ssl_sessionid_cache(false)?;
    if ipv4 {
      easy.ip_resolve(IpResolve::V4)?
    }
    self.multi.add2(easy).map_err(io::Error::other)
  }

  pub fn batch(&mut self, urls: &[impl AsRef<str>], ipv4: bool) -> Vec<Value> {
    let bundle = Self::bundle();
    if bundle.is_none() || bundle != self.bundle {
      self.multi = Multi::new();
      self.bundle = bundle;
    }
    let start = Instant::now();
    let mut results = vec![Value::Null; urls.len()];
    let mut handles = Vec::new();
    for (i, url) in urls.iter().enumerate() {
      match self.request(url.as_ref(), ipv4) {
        Ok(handle) => handles.push((i, handle)),
        Err(e) => results[i] = result(start, Err(e)),
      }
    }
    let status = (|| -> Result<(), curl::MultiError> {
      while self.multi.perform()? > 0 {
        self.multi.poll(&mut [], Duration::from_secs(3))?;
      }
      Ok(())
    })();
    self.multi.messages(|msg| {
      for (i, handle) in &handles {
        if let Some(response) = msg.result_for2(handle) {
          results[*i] = report(handle, ipv4, response);
          break;
        }
      }
    });
    if status.is_err() {
      self.bundle = None;
    }
    for row in results.iter_mut().filter(|row| row.is_null()) {
      let error = status
        .as_ref()
        .err()
        .map_or_else(|| "Missing HTTPS result".to_owned(), ToString::to_string);
      *row = result(start, Err(io::Error::other(error)));
    }
    results
  }
}

fn report(easy: &Easy2Handle<Headers>, ipv4: bool, response: Result<(), curl::Error>) -> Value {
  let version = &easy.get_ref().0;
  let code = easy.response_code().unwrap_or_default();
  let total = easy.total_time().unwrap_or_default().as_secs_f64();
  let mut output = if ipv4 {
    format!("{code:03} {total:.6}")
  } else {
    format!(
      "http={code:03} ip={} dns={:.6} connect={:.6} tls={:.6} total={total:.6} version={version}",
      easy.primary_ip().ok().flatten().unwrap_or_default(),
      easy.namelookup_time().unwrap_or_default().as_secs_f64(),
      easy.connect_time().unwrap_or_default().as_secs_f64(),
      easy.appconnect_time().unwrap_or_default().as_secs_f64()
    )
  };
  if let Err(e) = &response {
    output.push_str(&format!(" {e}"))
  }
  let mut row = json!({"ok":response.is_ok(),"exit_code":response.err().map(|e|e.code()).unwrap_or_default(),"ms":(total*1000.) as u64});
  row["output"] = Value::String(output);
  row
}

// Each lane handles one bounded probe at a time. No queues accumulate
// between samples, and the gateway lane starts only on a routed link.
struct PingWorker {
  jobs: SyncSender<Ipv4Addr>,
  results: mpsc::Receiver<Value>,
}
impl PingWorker {
  fn new() -> Self {
    let (send, jobs) = mpsc::sync_channel(1);
    let (reply, results) = mpsc::sync_channel(1);
    thread::spawn(move || {
      for job in jobs {
        if reply.send(ping(job)).is_err() {
          break;
        }
      }
    });
    Self {
      jobs: send,
      results,
    }
  }
  fn start(&mut self, addr: Ipv4Addr) -> impl FnOnce() -> Value + '_ {
    self.jobs.send(addr).unwrap();
    || self.results.recv().unwrap()
  }
}

pub struct Workers {
  cf: PingWorker,
  google: PingWorker,
  gateway: Option<PingWorker>,
  dns: Resolver,
}
impl Workers {
  pub fn new() -> Self {
    let dns = Resolver::new();
    Self {
      cf: PingWorker::new(),
      google: PingWorker::new(),
      gateway: None,
      dns,
    }
  }
}

pub fn sample(workers: &mut Workers, https: &mut Https) -> Value {
  let start = Instant::now();
  let (entry, route) = match route() {
    Ok(entry) => {
      let status = result(start, Ok(serde_json::to_string(&[&entry]).unwrap()));
      (entry, status)
    }
    Err(_) => {
      let status = super::command(&["ip", "-j", "-4", "route", "get", "1.1.1.1"]);
      let rows: Value =
        serde_json::from_str(status["output"].as_str().unwrap_or_default()).unwrap_or_default();
      (rows[0].clone(), status)
    }
  };
  let mut link = json!({});
  if let Some(dev) = entry["dev"].as_str() {
    let base = Path::new("/sys/class/net").join(dev);
    for key in [
      "carrier",
      "operstate",
      "speed",
      "carrier_changes",
      "statistics/rx_errors",
      "statistics/tx_errors",
      "statistics/rx_dropped",
      "statistics/tx_dropped",
    ] {
      link[key] = json!(fs::read_to_string(base.join(key))
        .ok()
        .as_deref()
        .map(str::trim));
    }
  }
  let cf = workers.cf.start(Ipv4Addr::new(1, 1, 1, 1));
  let google = workers.google.start(Ipv4Addr::new(8, 8, 8, 8));
  let gateway = entry["gateway"]
    .as_str()
    .and_then(|g| g.parse().ok())
    .map(|g| workers.gateway.get_or_insert_with(PingWorker::new).start(g));
  let dns = workers.dns.query();
  let request = https.batch(&["https://example.com/"], true).pop().unwrap();
  let mut probes = json!({});
  probes["internet_cloudflare"] = cf();
  probes["internet_google"] = google();
  probes["dns"] = dns();
  probes["https"] = request;
  probes["gateway"] = gateway
    .map(|finish| finish())
    .unwrap_or_else(|| json!({"ok":false,"ms":0,"output":"No IPv4 gateway on selected route"}));
  let mut sample = json!({"interface":entry["dev"],"gateway":entry["gateway"]});
  sample["link"] = link;
  sample["route"] = route;
  sample["probes"] = probes;
  sample
}

#[cfg(test)]
mod tests {
  use super::*;
  #[test]
  fn lookup_preserves_ipv4_order_and_duplicates() {
    let v6 = "[::1]:0".parse().unwrap();
    let a = "127.0.0.2:0".parse().unwrap();
    let b = "127.0.0.1:0".parse().unwrap();
    assert!(addresses([v6].into_iter()).is_err());
    assert_eq!(
      addresses([a, v6, b, a].into_iter()).unwrap(),
      "127.0.0.2\n127.0.0.1\n127.0.0.2"
    );
  }
  #[test]
  fn dns_deadline_uses_completion_and_isolates_replies() {
    let (send, jobs) = mpsc::sync_channel(1);
    let resolver = Resolver(send);
    let late = resolver.query();
    let first = jobs.recv().unwrap();
    let next = resolver.query();
    let second = jobs.recv().unwrap();
    second.send((Instant::now(), Ok("fresh".into()))).unwrap();
    first
      .send((Instant::now() + Duration::from_secs(5), Ok("late".into())))
      .unwrap();
    let timeout = late();
    assert_eq!(timeout["ok"], false);
    assert_eq!(timeout["ms"], 4000);
    assert_eq!(next()["output"], "fresh");
  }
  #[test]
  fn loopback_only() {
    assert_eq!(ping(Ipv4Addr::LOCALHOST)["ok"], true);
  }
  #[test]
  fn malformed_netlink_messages_are_not_routes() {
    let mut data = [0; 36];
    data[..4].copy_from_slice(&36u32.to_ne_bytes());
    data[4..6].copy_from_slice(&libc::RTM_NEWROUTE.to_ne_bytes());
    for i in 0..=data.len() {
      assert!(parse_route(&data[..i]).is_err())
    }
  }
}
