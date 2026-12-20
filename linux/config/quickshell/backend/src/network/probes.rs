use curl::easy::{Easy, IpResolve};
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
  path::Path,
  sync::mpsc::{self, SyncSender},
  thread,
  time::{Duration, Instant},
};

pub fn result(start: Instant, response: io::Result<String>) -> Value {
  let ok = response.is_ok();
  json!({"ok":ok,"exit_code":if ok {0}else{1},"ms":start.elapsed().as_millis(),
    "output":response.unwrap_or_else(|e|e.to_string())})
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
pub struct Resolver(SyncSender<mpsc::Sender<io::Result<String>>>);
impl Resolver {
  pub fn new() -> Self {
    let (tx, rx) = mpsc::sync_channel::<mpsc::Sender<io::Result<String>>>(1);
    thread::spawn(move || {
      for reply in rx {
        let _ = reply.send(lookup());
      }
    });
    Self(tx)
  }
  fn query(&self) -> Value {
    let start = Instant::now();
    let (tx, rx) = mpsc::channel();
    let answer = self.0.try_send(tx).map_err(io::Error::other).and_then(|_| {
      rx.recv_timeout(Duration::from_secs(4))
        .map_err(io::Error::other)?
    });
    result(start, answer)
  }
}

fn lookup() -> io::Result<String> {
  let ips: Vec<_> = ("example.com", 0)
    .to_socket_addrs()?
    .filter(|addr| addr.is_ipv4())
    .map(|addr| addr.ip().to_string())
    .collect();
  if ips.is_empty() {
    return Err(io::Error::other("No IPv4 addresses"));
  }
  Ok(ips.join("\n"))
}

pub fn https(url: &str, ipv4: bool) -> Value {
  let start = Instant::now();
  let mut easy = Easy::new();
  let mut version = String::new();
  let response = (|| -> Result<(), curl::Error> {
    easy.url(url)?;
    easy.noproxy("*")?;
    easy.connect_timeout(Duration::from_secs(2))?;
    easy.timeout(Duration::from_secs(3))?;
    easy.fail_on_error(true)?;
    if ipv4 {
      easy.ip_resolve(IpResolve::V4)?
    }
    let mut request = easy.transfer();
    request.write_function(|bytes| Ok(bytes.len()))?;
    request.header_function(|line| {
      if let Some(status) = line.strip_prefix(b"HTTP/") {
        version = String::from_utf8_lossy(status)
          .split_whitespace()
          .next()
          .unwrap_or_default()
          .to_owned()
      }
      true
    })?;
    request.perform()
  })();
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
  json!({"ok":response.is_ok(),"exit_code":response.err().map(|e|e.code()).unwrap_or_default(),"ms":start.elapsed().as_millis(),"output":output})
}

pub fn sample(dns: &Resolver) -> Value {
  let start = Instant::now();
  let (entry, route) = match route() {
    Ok(entry) => {
      let status = result(start, Ok(json!([entry]).to_string()));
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
  let probes = thread::scope(|s| {
    let cf = s.spawn(|| ping(Ipv4Addr::new(1, 1, 1, 1)));
    let google = s.spawn(|| ping(Ipv4Addr::new(8, 8, 8, 8)));
    let gateway = entry["gateway"]
      .as_str()
      .and_then(|g| g.parse().ok())
      .map(|g| s.spawn(move || ping(g)));
    let request = s.spawn(|| https("https://example.com/", true));
    let dns = dns.query();
    json!({"internet_cloudflare":cf.join().unwrap(),"internet_google":google.join().unwrap(),
      "dns":dns,"https":request.join().unwrap(),"gateway":gateway.map(|job|job.join().unwrap())
        .unwrap_or_else(||json!({"ok":false,"ms":0,"output":"No IPv4 gateway on selected route"}))})
  });
  json!({"interface":entry["dev"],"gateway":entry["gateway"],"link":link,"route":route,"probes":probes})
}

#[cfg(test)]
mod tests {
  use super::*;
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
