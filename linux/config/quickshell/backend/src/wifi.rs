use crate::server::Output;
use dbus::{
  arg::{prop_cast, PropMap},
  blocking::{stdintf::org_freedesktop_dbus::Properties, Connection},
};
use rustix::net::{self, sockopt};
use std::{
  io::{self, BufRead, BufReader},
  os::unix::net::UnixStream,
  process::Command,
  time::Duration,
};

fn native(adapter: &str) -> Result<Vec<String>, dbus::Error> {
  qs_backend::system_read(|bus| addresses(bus, adapter))?
}

fn addresses(bus: &Connection, adapter: &str) -> Result<Vec<String>, dbus::Error> {
  const NM: &str = "org.freedesktop.NetworkManager";
  let proxy = |path: dbus::Path<'static>| bus.with_proxy(NM, path, Duration::from_millis(700));
  let (path,): (dbus::Path<'static>,) = proxy("/org/freedesktop/NetworkManager".into())
    .method_call(NM, "GetDeviceByIpIface", (adapter,))?;
  let device = proxy(path);
  let mut rows = vec![];
  for family in [4, 6] {
    let key = format!("Ip{family}Config");
    let path: dbus::Path<'static> = device.get("org.freedesktop.NetworkManager.Device", &key)?;
    if &*path == "/" {
      continue;
    }
    let cfg = proxy(path);
    let interface = format!("{NM}.IP{family}Config");
    let addresses: Vec<PropMap> = cfg.get(&interface, "AddressData")?;
    let gateway: String = cfg.get(&interface, "Gateway")?;
    for addr in &addresses {
      if let (Some(ip), Some(prefix)) = (
        prop_cast::<String>(addr, "address"),
        prop_cast::<u32>(addr, "prefix"),
      ) {
        rows.push(format!("IPv{family} address: {ip}/{prefix}"));
      }
    }
    if !gateway.is_empty() {
      rows.push(format!("IPv{family} gateway: {gateway}"));
    }
    if family == 4 {
      match cfg.get::<Vec<PropMap>>(&interface, "NameserverData") {
        Ok(dns) => {
          for addr in &dns {
            let ip = prop_cast::<String>(addr, "address")
              .ok_or_else(|| dbus::Error::new_failed("Missing DNS address"))?;
            rows.push(format!("IPv4 DNS: {ip}"));
          }
        }
        // Older IP4Config exposes only network-order uint32 addresses.
        Err(e) if e.name() == Some("org.freedesktop.DBus.Error.UnknownProperty") => {
          let dns: Vec<u32> = cfg.get(&interface, "Nameservers")?;
          for raw in dns {
            let ip = std::net::Ipv4Addr::from(raw.to_ne_bytes());
            rows.push(format!("IPv4 DNS: {ip}"));
          }
        }
        Err(e) => return Err(e),
      }
    } else {
      // IP6Config exposes Nameservers as raw addresses, unlike IP4Config.
      let dns: Vec<Vec<u8>> = cfg.get(&interface, "Nameservers")?;
      for addr in dns {
        let bytes = <[u8; 16]>::try_from(addr)
          .map_err(|_| dbus::Error::new_failed("Invalid IPv6 DNS address"))?;
        rows.push(format!("IPv6 DNS: {}", std::net::Ipv6Addr::from(bytes)));
      }
    }
  }
  if let Ok(ap) = device.get::<dbus::Path<'static>>(
    "org.freedesktop.NetworkManager.Device.Wireless",
    "ActiveAccessPoint",
  ) {
    if &*ap != "/" {
      const AP: &str = "org.freedesktop.NetworkManager.AccessPoint";
      let access = proxy(ap);
      if let Ok(mhz) = access.get::<u32>(AP, "Frequency") {
        if mhz > 0 {
          rows.push(format!("Frequency: {mhz} MHz"));
        }
      }
      if let Ok(mac) = access.get::<String>(AP, "HwAddress") {
        rates(adapter, &mac, &mut rows);
      }
    }
  }
  Ok(rows)
}

fn validate(adapter: &str) -> io::Result<()> {
  if adapter.is_empty()
    || adapter.starts_with('-')
    || adapter.len() >= libc::IFNAMSIZ
    || adapter.contains('/')
    || adapter.chars().any(char::is_control)
  {
    return Err(io::Error::other("Invalid adapter"));
  }
  Ok(())
}

pub fn details(adapter: &str) -> io::Result<Vec<String>> {
  validate(adapter)?;
  Ok(native(adapter).unwrap_or_else(|_| {
    let data = qs_backend::query::run(
      Command::new("nmcli").env("LC_ALL", "C").args([
        "-t",
        "-e",
        "no",
        "-f",
        "IP4.ADDRESS,IP4.GATEWAY,IP4.DNS,IP6.ADDRESS,IP6.GATEWAY,IP6.DNS",
        "device",
        "show",
        adapter,
      ]),
      4,
      None,
    )
    .ok()
    .filter(|o| o.status.success());
    let Some(data) = data else { return vec![] };
    String::from_utf8_lossy(&data.stdout)
      .lines()
      .filter_map(|s| {
        let (key, value) = s.split_once(':')?;
        if matches!(value, "" | "--") {
          return None;
        }
        let (family, key) = key.strip_prefix("IP")?.split_once('.')?;
        let kind = match key.split('[').next()? {
          "ADDRESS" => "address",
          "GATEWAY" => "gateway",
          "DNS" => "DNS",
          _ => return None,
        };
        Some(format!("IPv{family} {kind}: {value}"))
      })
      .collect()
  }))
}

#[derive(serde::Deserialize)]
struct Request {
  id: u64,
  adapter: String,
}

pub fn stream(input: UnixStream, out: Output) -> io::Result<()> {
  for line in BufReader::new(input).lines() {
    let Ok(Request { id, adapter }) = serde_json::from_str(&line?) else {
      continue;
    };
    let rows = details(&adapter).unwrap_or_default();
    out.data(serde_json::json!({"id":id,"adapter":adapter,"rows":rows}))?;
  }
  Ok(())
}

// Generic netlink attributes include their four-byte header but exclude padding.
fn put(buf: &mut Vec<u8>, kind: u16, value: &[u8]) {
  buf.extend(((value.len() + 4) as u16).to_ne_bytes());
  buf.extend(kind.to_ne_bytes());
  buf.extend(value);
  buf.resize(buf.len().next_multiple_of(4), 0);
}
fn attr(mut buf: &[u8], kind: u16) -> Option<&[u8]> {
  loop {
    let len = u16::from_ne_bytes(buf.get(..2)?.try_into().ok()?) as usize;
    let ty = u16::from_ne_bytes(buf.get(2..4)?.try_into().ok()?);
    let value = buf.get(4..len)?;
    if ty & 0x3fff == kind {
      return Some(value);
    }
    buf = buf.get(len.next_multiple_of(4)..)?;
  }
}

fn send(
  socket: &std::os::fd::OwnedFd,
  family: u16,
  cmd: u8,
  flags: u16,
  attrs: &[(u16, &[u8])],
) -> Option<()> {
  let mut msg = vec![0; 16];
  msg[4..6].copy_from_slice(&family.to_ne_bytes());
  msg[6..8].copy_from_slice(&(flags | 1).to_ne_bytes()); // NLM_F_REQUEST
  msg[8..12].copy_from_slice(&u32::from(cmd).to_ne_bytes());
  msg.extend([cmd, 1, 0, 0]);
  for &(kind, value) in attrs {
    put(&mut msg, kind, value)
  }
  let len = msg.len() as u32;
  msg[..4].copy_from_slice(&len.to_ne_bytes());
  net::send(socket, &msg, net::SendFlags::empty()).ok()?;
  Some(())
}

// Both CTRL_CMD_GETFAMILY and the targeted GET_STATION have one reply.
fn request<'a>(
  socket: &std::os::fd::OwnedFd,
  family: u16,
  cmd: u8,
  reply: u8,
  attrs: &[(u16, &[u8])],
  buf: &'a mut [u8],
) -> Option<&'a [u8]> {
  send(socket, family, cmd, 0, attrs)?;
  let (_, n) = net::recv(socket, &mut *buf, net::RecvFlags::empty()).ok()?;
  let buf = buf.get(..n)?;
  let len = u32::from_ne_bytes(buf.get(..4)?.try_into().ok()?) as usize;
  if buf.get(4..6)? != family.to_ne_bytes()
    || buf.get(8..12)? != u32::from(cmd).to_ne_bytes()
    || *buf.get(16)? != reply
  {
    return None;
  }
  buf.get(20..len)
}

fn rates(adapter: &str, mac: &str, rows: &mut Vec<String>) -> Option<()> {
  let mac: [u8; 6] = mac
    .split(':')
    .map(|v| u8::from_str_radix(v, 16))
    .collect::<Result<Vec<_>, _>>()
    .ok()?
    .try_into()
    .ok()?;
  read_station(adapter, Some(mac), rows)
}

pub fn link(adapter: &str) -> io::Result<()> {
  validate(adapter)?;
  let mut rows = vec![];
  read_station(adapter, None, &mut rows)
    .filter(|_| rows.len() == 3)
    .ok_or_else(|| io::Error::other("Incomplete Wi-Fi link"))?;
  println!("{}", serde_json::json!(rows));
  Ok(())
}

fn read_station(adapter: &str, mac: Option<[u8; 6]>, rows: &mut Vec<String>) -> Option<()> {
  let socket = net::socket_with(
    net::AddressFamily::NETLINK,
    net::SocketType::RAW,
    net::SocketFlags::CLOEXEC,
    Some(net::netlink::GENERIC),
  )
  .ok()?;
  net::connect(&socket, &net::netlink::SocketAddrNetlink::new(0, 0)).ok()?;
  sockopt::set_socket_timeout(
    &socket,
    sockopt::Timeout::Recv,
    Some(Duration::from_millis(500)),
  )
  .ok()?;
  let index = net::netdevice::name_to_index(&socket, adapter)
    .ok()?
    .to_ne_bytes();
  let mut buf = [0; 16384];
  let ctrl = request(&socket, 0x10, 3, 1, &[(2, b"nl80211\0")], &mut buf)?;
  let family = u16::from_ne_bytes(attr(ctrl, 1)?.try_into().ok()?);
  let mac = match mac {
    Some(mac) => mac,
    None => {
      // GET_SCAN dumps the cache without triggering a scan. Only accept a
      // single associated BSS from a complete, uninterrupted dump.
      send(&socket, family, 32, 0x300, &[(3, &index)])?;
      let mut active = None;
      loop {
        let (_, n) = net::recv(&socket, &mut buf[..], net::RecvFlags::TRUNC).ok()?;
        if scan_chunk(buf.get(..n)?, family, index, &mut active)? {
          break;
        }
      }
      let (mac, mhz) = active?;
      rows.push(format!("Frequency: {mhz} MHz"));
      mac
    }
  };
  let station = request(&socket, family, 17, 19, &[(3, &index), (6, &mac)], &mut buf)?;
  append_rates(station_info(station, index, mac)?, rows);
  Some(())
}

fn station_info(station: &[u8], index: [u8; 4], mac: [u8; 6]) -> Option<&[u8]> {
  if attr(station, 3)? != index || attr(station, 6)? != mac {
    return None;
  }
  attr(station, 21)
}

fn scan_chunk(
  mut data: &[u8],
  family: u16,
  index: [u8; 4],
  active: &mut Option<([u8; 6], u32)>,
) -> Option<bool> {
  if data.is_empty() {
    return None;
  }
  while !data.is_empty() {
    let len = u32::from_ne_bytes(data.get(..4)?.try_into().ok()?) as usize;
    let msg = data.get(..len)?;
    let kind = u16::from_ne_bytes(msg.get(4..6)?.try_into().ok()?);
    let flags = u16::from_ne_bytes(msg.get(6..8)?.try_into().ok()?);
    if flags & 0x10 != 0 || msg.get(8..12)? != 32u32.to_ne_bytes() {
      return None;
    }
    data = data.get(len.next_multiple_of(4)..)?;
    if kind == 3 {
      // NLMSG_DONE
      return (data.is_empty() && msg.get(16..20)? == [0; 4]).then_some(true);
    }
    if kind != family || *msg.get(16)? != 34 {
      // NEW_SCAN_RESULTS
      return None;
    }
    let attrs = msg.get(20..)?;
    if attr(attrs, 3)? != index {
      return None;
    }
    let bss = attr(attrs, 47)?;
    if attr(bss, 9) == Some(&1u32.to_ne_bytes()) {
      // BSS_STATUS_ASSOCIATED
      let mhz = u32::from_ne_bytes(attr(bss, 2)?.try_into().ok()?);
      // Multi-link and sub-MHz frequencies need iw's richer formatting.
      if active.is_some()
        || mhz == 0
        || attr(bss, 21).is_some()
        || attr(bss, 20).is_some_and(|offset| offset != [0; 4])
      {
        return None;
      }
      *active = Some((attr(bss, 1)?.try_into().ok()?, mhz));
    }
  }
  Some(false)
}

fn append_rates(info: &[u8], rows: &mut Vec<String>) {
  // NL80211_RATE_INFO_BITRATE32 and BITRATE both use units of 100 kbit/s.
  for (kind, label) in [(14, "Receive"), (8, "Transmit")] {
    let Some(rate) = attr(info, kind) else {
      continue;
    };
    let value = attr(rate, 5)
      .and_then(|v| v.try_into().ok())
      .map(u32::from_ne_bytes)
      .or_else(|| Some(u16::from_ne_bytes(attr(rate, 1)?.try_into().ok()?) as u32));
    if let Some(n) = value.filter(|n| *n > 0) {
      rows.push(format!("{label} link rate: {}.{} MBit/s", n / 10, n % 10));
    }
  }
}

#[cfg(test)]
mod tests {
  use super::*;

  const INDEX: [u8; 4] = 7u32.to_ne_bytes();
  const MAC: [u8; 6] = [2, 1, 2, 3, 4, 5];

  fn message(kind: u16, attrs: &[u8]) -> Vec<u8> {
    let mut msg = vec![0; 20];
    msg[..4].copy_from_slice(&(20 + attrs.len() as u32).to_ne_bytes());
    msg[4..6].copy_from_slice(&kind.to_ne_bytes());
    msg[8..12].copy_from_slice(&32u32.to_ne_bytes());
    if kind != 3 {
      msg[16] = 34;
    }
    msg.extend(attrs);
    msg
  }

  fn scan(status: u32) -> Vec<u8> {
    let mut bss = vec![];
    put(&mut bss, 1, &MAC);
    put(&mut bss, 2, &5180u32.to_ne_bytes());
    put(&mut bss, 9, &status.to_ne_bytes());
    let mut attrs = vec![];
    put(&mut attrs, 3, &INDEX);
    put(&mut attrs, 47, &bss);
    message(42, &attrs)
  }

  #[test]
  fn associated_bss_requires_complete_dump_and_matching_station() {
    let mut active = None;
    let chunk = [scan(0), scan(1)].concat();
    assert_eq!(scan_chunk(&chunk, 42, INDEX, &mut active), Some(false));
    assert_eq!(active, Some((MAC, 5180)));
    assert_eq!(
      scan_chunk(&message(3, &[]), 42, INDEX, &mut active),
      Some(true)
    );
    let mut station = vec![];
    put(&mut station, 3, &INDEX);
    put(&mut station, 6, &MAC);
    put(&mut station, 21, &[1]);
    assert_eq!(station_info(&station, INDEX, MAC), Some(&[1][..]));
    assert!(station_info(&station, INDEX, [0; 6]).is_none());
    assert!(station_info(&station, [0; 4], MAC).is_none());
  }

  #[test]
  fn reject_ambiguous_interrupted_or_truncated_dumps() {
    let chunk = scan(1);
    for len in 0..chunk.len() {
      assert!(scan_chunk(&chunk[..len], 42, INDEX, &mut None).is_none());
    }
    assert!(scan_chunk(&chunk, 42, [0; 4], &mut None).is_none());
    assert!(scan_chunk(&chunk, 43, INDEX, &mut None).is_none());
    assert!(scan_chunk(&chunk, 42, INDEX, &mut Some((MAC, 5180))).is_none());
    let mut done = message(3, &[]);
    done[6..8].copy_from_slice(&0x10u16.to_ne_bytes());
    assert!(scan_chunk(&done, 42, INDEX, &mut None).is_none());
    done[6..8].fill(0);
    done[16] = 1;
    assert!(scan_chunk(&done, 42, INDEX, &mut None).is_none());
  }

  #[test]
  #[ignore = "isolated decoder benchmark"]
  fn bench_link() {
    let mut dump = scan(0).repeat(32);
    dump.extend(scan(1));
    dump.extend(message(3, &[]));
    let mut rate = vec![];
    put(&mut rate, 1, &8667u16.to_ne_bytes());
    let mut info = vec![];
    put(&mut info, 8, &rate);
    put(&mut info, 14, &rate);
    for _ in 0..200_000 {
      let mut active = None;
      assert!(scan_chunk(std::hint::black_box(&dump), 42, INDEX, &mut active).unwrap());
      let mut rows = vec![format!("Frequency: {} MHz", active.unwrap().1)];
      append_rates(&info, &mut rows);
      std::hint::black_box(serde_json::to_string(&rows).unwrap());
    }
  }

  #[test]
  fn legacy_dns_on_private_bus() {
    use dbus::{arg::Variant, channel::Sender, message::MatchRule};
    struct Daemon(std::process::Child);
    impl Drop for Daemon {
      fn drop(&mut self) {
        let _ = self.0.kill();
        let _ = self.0.wait();
      }
    }
    let mut daemon = Daemon(
      Command::new("dbus-daemon")
        .args(["--session", "--nofork", "--print-address=1"])
        .stdout(std::process::Stdio::piped())
        .spawn()
        .unwrap(),
    );
    let address = BufReader::new(daemon.0.stdout.take().unwrap())
      .lines()
      .next()
      .unwrap()
      .unwrap();
    let service = Connection::new_address(&address).unwrap();
    service
      .request_name("org.freedesktop.NetworkManager", false, false, true)
      .unwrap();
    let device = dbus::Path::new("/fixture/device").unwrap();
    let config = dbus::Path::new("/fixture/ip4").unwrap();
    let mut reads = 0;
    service
      .add_match(MatchRule::new_method_call(), move |(): (), bus, msg| {
        let reply = match msg.member().unwrap().to_string().as_str() {
          "GetDeviceByIpIface" => {
            reads += 1;
            assert_eq!(msg.read1::<String>().unwrap(), "fixture0");
            msg.method_return().append1(device.clone())
          }
          "Get" => {
            let (_, key) = msg.read2::<String, String>().unwrap();
            match key.as_str() {
              "Ip4Config" => msg.method_return().append1(Variant(config.clone())),
              "Ip6Config" | "ActiveAccessPoint" => msg
                .method_return()
                .append1(Variant(dbus::Path::new("/").unwrap())),
              "AddressData" => msg.method_return().append1(Variant(Vec::<PropMap>::new())),
              "Gateway" => msg.method_return().append1(Variant("")),
              "NameserverData" if reads == 2 => {
                msg.method_return().append1(Variant(Vec::<PropMap>::new()))
              }
              "NameserverData" if reads == 3 => {
                msg.method_return().append1(Variant(vec![PropMap::new()]))
              }
              "NameserverData" => msg.error(
                &"org.freedesktop.DBus.Error.UnknownProperty".into(),
                c"Unavailable",
              ),
              "Nameservers" if reads == 1 => msg.method_return().append1(Variant(vec![
                u32::from_ne_bytes([192, 0, 2, 7]),
                u32::from_ne_bytes([198, 51, 100, 3]),
              ])),
              _ => panic!("Unexpected property"),
            }
          }
          _ => panic!("Unexpected method"),
        };
        bus.send(reply).unwrap();
        true
      })
      .unwrap();
    let client = std::thread::spawn(move || {
      let bus = Connection::new_address(&address).unwrap();
      assert_eq!(
        addresses(&bus, "fixture0").unwrap(),
        ["IPv4 DNS: 192.0.2.7", "IPv4 DNS: 198.51.100.3"]
      );
      assert!(addresses(&bus, "fixture0").unwrap().is_empty());
      assert!(addresses(&bus, "fixture0").is_err());
    });
    while !client.is_finished() {
      service.process(Duration::from_millis(10)).unwrap();
    }
    client.join().unwrap();
  }
  #[test]
  fn station_rates_use_native_units_and_prefer_wide_values() {
    let mut info = vec![];
    let mut rate = vec![];
    put(&mut rate, 1, &8667u16.to_ne_bytes());
    put(&mut info, 8, &rate);
    put(&mut rate, 5, &72060u32.to_ne_bytes());
    put(&mut info, 14 | 0x8000, &rate);
    let mut rows = vec![];
    append_rates(&info, &mut rows);
    assert_eq!(
      rows,
      [
        "Receive link rate: 7206.0 MBit/s",
        "Transmit link rate: 866.7 MBit/s"
      ]
    );
  }
  #[test]
  fn ignores_unavailable_or_malformed_rates() {
    let mut rows = vec![];
    let mut rate = vec![];
    let mut info = vec![];
    put(&mut rate, 5, &0u32.to_ne_bytes());
    put(&mut info, 14, &rate);
    put(&mut info, 8, &[0, 0, 0, 0]);
    for len in 0..=info.len() {
      append_rates(&info[..len], &mut rows)
    }
    assert!(rows.is_empty());
  }
  #[test]
  fn rejects_invalid_adapters_before_lookup() {
    for adapter in ["", "-a", "a/b", "wlan\n", "1234567890123456"] {
      assert!(details(adapter).is_err())
    }
  }
}
