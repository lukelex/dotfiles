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

pub fn details(adapter: &str) -> io::Result<Vec<String>> {
  if adapter.is_empty()
    || adapter.starts_with('-')
    || adapter.len() >= libc::IFNAMSIZ
    || adapter.contains('/')
    || adapter.chars().any(char::is_control)
  {
    return Err(io::Error::other("Invalid adapter"));
  }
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

// Both CTRL_CMD_GETFAMILY and the targeted GET_STATION have one reply.
fn request<'a>(
  socket: &std::os::fd::OwnedFd,
  family: u16,
  cmd: u8,
  reply: u8,
  attrs: &[(u16, &[u8])],
  buf: &'a mut [u8],
) -> Option<&'a [u8]> {
  let mut msg = vec![0; 16];
  msg[4..6].copy_from_slice(&family.to_ne_bytes());
  msg[6..8].copy_from_slice(&1u16.to_ne_bytes()); // NLM_F_REQUEST
  msg[8] = cmd; // sequence unique on this private socket
  msg.extend([cmd, 1, 0, 0]);
  for &(kind, value) in attrs {
    put(&mut msg, kind, value)
  }
  let len = msg.len() as u32;
  msg[..4].copy_from_slice(&len.to_ne_bytes());
  net::send(socket, &msg, net::SendFlags::empty()).ok()?;
  let (_, n) = net::recv(socket, &mut *buf, net::RecvFlags::empty()).ok()?;
  let buf = buf.get(..n)?;
  let len = u32::from_ne_bytes(buf.get(..4)?.try_into().ok()?) as usize;
  if buf.get(4..6)? != family.to_ne_bytes()
    || buf.get(8..12)? != &msg[8..12]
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
  let station = request(&socket, family, 17, 19, &[(3, &index), (6, &mac)], &mut buf)?;
  if attr(station, 3)? != index || attr(station, 6)? != mac {
    return None;
  }
  append_rates(attr(station, 21)?, rows);
  Some(())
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
