//! Snapshot-only reads. An incomplete dump falls back to the corresponding CLI.
use rustix::net::{
  self,
  netlink::SocketAddrNetlink,
  sockopt::{set_socket_timeout, Timeout},
  AddressFamily, RecvFlags, SendFlags, SocketFlags, SocketType,
};
use std::{
  net::{Ipv4Addr, Ipv6Addr},
  sync::{
    atomic::{AtomicBool, Ordering},
    mpsc,
  },
  time::{Duration, Instant},
};

const BUDGET: Duration = Duration::from_millis(750);

// One link inventory per diagnostic snapshot. Never reuse interface indices
// across snapshots; the kernel may have reassigned them.
#[derive(Default)]
pub struct Links(std::sync::OnceLock<Option<Vec<Link>>>);

struct Link {
  index: u32,
  name: String,
  state: &'static str,
  details: Option<String>,
}

pub fn read(key: &str, interface: Option<&str>, links_dump: &Links) -> Option<String> {
  if key == "device" {
    // libdbus connection setup has no deadline. Allow at most one stalled worker.
    static BUSY: AtomicBool = AtomicBool::new(false);
    let name = interface?.to_owned();
    if BUSY.swap(true, Ordering::AcqRel) {
      return None;
    }
    let (tx, rx) = mpsc::channel();
    std::thread::spawn(move || {
      let result = device(&name);
      BUSY.store(false, Ordering::Release);
      let _ = tx.send(result);
    });
    return rx.recv_timeout(BUDGET).ok()?;
  }
  let deadline = Instant::now() + BUDGET;
  if !matches!(key, "addresses" | "routes" | "neighbours" | "link") {
    return None;
  }
  let links = links_dump
    .0
    .get_or_init(|| {
      let mut rows = Vec::new();
      dump(libc::RTM_GETLINK, deadline, |msg| {
        rows.push(parse_link(msg, interface)?);
        Some(())
      })?;
      Some(rows)
    })
    .as_ref()?;
  if key == "link" {
    return links.iter().find_map(|l| l.details.clone());
  }
  if key == "addresses" {
    let mut lines: Vec<_> = links
      .iter()
      .map(|l| format!("{} {}", l.name, l.state))
      .collect();
    dump(libc::RTM_GETADDR, deadline, |msg| {
      let attrs = Attributes::new(msg.get(8..)?)?;
      let index = word(&msg[4..])?;
      let line = &mut lines[links.iter().position(|l| l.index == index)?];
      let addr = ip(
        attrs
          .get(libc::IFA_LOCAL)
          .or_else(|| attrs.get(libc::IFA_ADDRESS))?,
      )?;
      *line += &format!(" {addr}/{}", msg[1]);
      Some(())
    })?;
    return Some(lines.join("\n"));
  }
  routes_or_neighbours(key, deadline, links)
}

fn parse_link(msg: &[u8], interface: Option<&str>) -> Option<Link> {
  let attrs = Attributes::new(msg.get(16..)?)?;
  let name = std::ffi::CStr::from_bytes_with_nul(attrs.get(libc::IFLA_IFNAME)?)
    .ok()?
    .to_str()
    .ok()?;
  let flags = word(&msg[8..])?;
  let state = match attrs.get(libc::IFLA_OPERSTATE)?.first()? {
    0 => "UNKNOWN",
    1 => "NOTPRESENT",
    2 => "DOWN",
    3 => "LOWERLAYERDOWN",
    4 => "TESTING",
    5 => "DORMANT",
    6 => "UP",
    _ => return None,
  };
  let details = || {
    if Some(name) != interface {
      return None;
    }
    let mut line = format!("{name} {state}");
    let mtu = word(attrs.get(libc::IFLA_MTU)?)?;
    let stats = attrs.get(libc::IFLA_STATS64)?;
    let stat = |i: usize| {
      Some(u64::from_ne_bytes(
        stats.get(i * 8..i * 8 + 8)?.try_into().ok()?,
      ))
    };
    line+=&format!(" flags {flags:#x} mtu {mtu} address {}\nRX bytes {} packets {} errors {} dropped {} missed {} multicast {}\nTX bytes {} packets {} errors {} dropped {} carrier {} collisions {}",
        mac(attrs.get(libc::IFLA_ADDRESS)?),stat(2)?,stat(0)?,stat(4)?,stat(6)?,stat(15)?,stat(8)?,stat(3)?,stat(1)?,stat(5)?,stat(7)?,stat(17)?,stat(9)?);
    Some(line)
  };
  Some(Link {
    index: word(&msg[4..])?,
    name: name.to_owned(),
    state,
    details: details(),
  })
}

fn routes_or_neighbours(key: &str, deadline: Instant, links: &[Link]) -> Option<String> {
  let mut lines = Vec::new();
  let routes = key == "routes";
  dump(
    if routes {
      libc::RTM_GETROUTE
    } else {
      libc::RTM_GETNEIGH
    },
    deadline,
    |msg| {
      let a = Attributes::new(msg.get(12..)?)?;
      if ![libc::AF_INET, libc::AF_INET6].contains(&(msg[0] as i32)) {
        return Some(());
      }
      let dev = |idx| {
        links
          .iter()
          .find(|l| l.index == idx)
          .map(|l| l.name.as_str())
      };
      let mut line;
      if routes {
        if a.get(libc::RTA_MULTIPATH).is_some() || a.get(libc::RTA_VIA).is_some() {
          return None;
        }
        let table = match a.get(libc::RTA_TABLE) {
          Some(t) => word(t)?,
          None => msg[4] as u32,
        };
        let dst = if msg[1] == 0 {
          String::from("default")
        } else {
          format!("{}/{}", ip(a.get(libc::RTA_DST)?)?, msg[1])
        };
        line = format!(
          "{dst} table {table} proto {} scope {} type {}",
          msg[5], msg[6], msg[7]
        );
        if let Some(idx) = a.get(libc::RTA_OIF) {
          line += &format!(" dev {}", dev(word(idx)?)?)
        }
        for (id, label) in [(libc::RTA_GATEWAY, "via"), (libc::RTA_PREFSRC, "src")] {
          if let Some(v) = a.get(id) {
            line += &format!(" {label} {}", ip(v)?)
          }
        }
        if let Some(v) = a.get(libc::RTA_PRIORITY) {
          line += &format!(" metric {}", word(v)?)
        }
      } else {
        let state = match half(&msg[8..])? {
          0 => "NONE",
          1 => "INCOMPLETE",
          2 => "REACHABLE",
          4 => "STALE",
          8 => "DELAY",
          16 => "PROBE",
          32 => "FAILED",
          64 => "NOARP",
          128 => "PERMANENT",
          _ => return None,
        };
        line = format!(
          "{} dev {} {state}",
          ip(a.get(libc::NDA_DST)?)?,
          dev(word(&msg[4..])?)?
        );
        if let Some(addr) = a.get(libc::NDA_LLADDR) {
          line += &format!(" lladdr {}", mac(addr))
        }
      }
      lines.push(line);
      Some(())
    },
  )?;
  Some(lines.join("\n"))
}

fn half(b: &[u8]) -> Option<u16> {
  Some(u16::from_ne_bytes(b.get(..2)?.try_into().ok()?))
}
fn word(b: &[u8]) -> Option<u32> {
  Some(u32::from_ne_bytes(b.get(..4)?.try_into().ok()?))
}
fn ip(b: &[u8]) -> Option<String> {
  match b.len() {
    4 => Some(Ipv4Addr::from(<[u8; 4]>::try_from(b).ok()?).to_string()),
    16 => Some(Ipv6Addr::from(<[u8; 16]>::try_from(b).ok()?).to_string()),
    _ => None,
  }
}
fn mac(b: &[u8]) -> String {
  b.iter()
    .map(|v| format!("{v:02x}"))
    .collect::<Vec<_>>()
    .join(":")
}

struct Attributes<'a>(Vec<(u16, &'a [u8])>);
impl<'a> Attributes<'a> {
  fn new(mut b: &'a [u8]) -> Option<Self> {
    let mut attrs = Vec::new();
    while !b.is_empty() {
      let n = half(b)? as usize;
      attrs.push((half(&b[2..])?, b.get(4..n)?));
      b = b.get(n.next_multiple_of(4)..)?;
    }
    Some(Self(attrs))
  }
  fn get(&self, id: u16) -> Option<&'a [u8]> {
    self.0.iter().find(|a| a.0 == id).map(|a| a.1)
  }
}

fn dump(kind: u16, deadline: Instant, mut row: impl FnMut(&[u8]) -> Option<()>) -> Option<()> {
  let fd = net::socket_with(
    AddressFamily::NETLINK,
    SocketType::RAW,
    SocketFlags::CLOEXEC,
    None,
  )
  .ok()?;
  let mut req = [0u8; 20]; // nlmsghdr + rtgenmsg (AF_UNSPEC)
  req[..4].copy_from_slice(&20u32.to_ne_bytes());
  req[4..6].copy_from_slice(&kind.to_ne_bytes());
  req[6..8].copy_from_slice(&((libc::NLM_F_REQUEST | libc::NLM_F_DUMP) as u16).to_ne_bytes());
  net::sendto(&fd, &req, SendFlags::empty(), &SocketAddrNetlink::new(0, 0)).ok()?;
  let mut buf = [0; 65536];
  loop {
    set_socket_timeout(
      &fd,
      Timeout::Recv,
      Some(deadline.checked_duration_since(Instant::now())?),
    )
    .ok()?;
    let (n, total) = net::recv(&fd, &mut buf[..], RecvFlags::TRUNC).ok()?;
    if n == 0 || total > n {
      return None;
    }
    let mut data = &buf[..n];
    while !data.is_empty() {
      let len = word(data)? as usize;
      let msg = data.get(16..len)?;
      if half(&data[6..])? & libc::NLM_F_DUMP_INTR as u16 != 0 {
        return None;
      }
      match half(&data[4..])? {
        3 => return (word(msg)? == 0).then_some(()), // NLMSG_DONE
        t if t == kind - 2 => row(msg)?,             // RTM_NEW* for RTM_GET*
        _ => return None,
      }
      data = data.get(len.next_multiple_of(4)..)?;
    }
  }
}

fn device(name: &str) -> Option<String> {
  use dbus::{
    blocking::{stdintf::org_freedesktop_dbus::Properties, Connection},
    Path,
  };
  const NM: &str = "org.freedesktop.NetworkManager";
  const DEV: &str = "org.freedesktop.NetworkManager.Device";
  let bus = Connection::new_system().ok()?;
  let manager = bus.with_proxy(NM, "/org/freedesktop/NetworkManager", BUDGET);
  let (path,): (Path<'static>,) = manager
    .method_call(NM, "GetDeviceByIpIface", (name,))
    .ok()?;
  let d = bus.with_proxy(NM, path, BUDGET);
  let (state, reason): (u32, u32) = d.get(DEV, "StateReason").ok()?;
  let driver: String = d.get(DEV, "Driver").ok()?;
  let kind: u32 = d.get(DEV, "DeviceType").ok()?;
  let managed: bool = d.get(DEV, "Managed").ok()?;
  let mut text = format!(
    "device {name} type {kind} driver {driver} managed {managed} state {state} reason {reason}"
  );
  for (family, suffix) in [("Ip4Config", "IP4Config"), ("Ip6Config", "IP6Config")] {
    let path: Path<'static> = d.get(DEV, family).ok()?;
    if &*path == "/" {
      continue;
    }
    let config = bus.with_proxy(NM, path, BUDGET);
    let iface = format!("{NM}.{suffix}");
    let gateway: String = config.get(&iface, "Gateway").ok()?;
    let dns: Vec<dbus::arg::PropMap> = config.get(&iface, "NameserverData").ok()?;
    text += &format!("\n{family} gateway {gateway}");
    for server in dns {
      text += &format!(" dns {}", server.get("address")?.0.as_str()?)
    }
  }
  Some(text)
}

#[cfg(test)]
mod tests {
  use super::*;
  #[test]
  fn reject_short_or_unaligned_attributes() {
    let mut attr = [0; 8];
    attr[..2].copy_from_slice(&5u16.to_ne_bytes());
    for n in 1..8 {
      assert!(Attributes::new(&attr[..n]).is_none())
    }
    assert_eq!(Attributes::new(&attr).unwrap().get(0), Some(&[0][..]));
    attr[..2].fill(0);
    assert!(Attributes::new(&attr).is_none());
    assert_eq!(ip(&[192, 0, 2, 1]).unwrap(), "192.0.2.1");
    assert_eq!(ip(&[0; 16]).unwrap(), "::");
    assert!(ip(&[0; 6]).is_none());
  }

  #[test]
  #[ignore = "requires dbus-run-session with system address redirected to private bus"]
  fn private_device() {
    use dbus::{
      arg::{PropMap, Variant},
      blocking::Connection,
      channel::{MatchingReceiver, Sender},
      message::MatchRule,
      Path,
    };
    assert_eq!(
      std::env::var("DBUS_SYSTEM_BUS_ADDRESS").unwrap(),
      std::env::var("DBUS_SESSION_BUS_ADDRESS").unwrap()
    );
    let bus = Connection::new_session().unwrap();
    assert!(read("device", Some("test0"), &Links::default()).is_none());
    bus
      .request_name("org.freedesktop.NetworkManager", false, false, true)
      .unwrap();
    bus.start_receive(
      MatchRule::new_method_call(),
      Box::new(|msg, bus| {
        let reply = msg.method_return();
        let reply = if msg.member().unwrap() == "GetDeviceByIpIface" {
          assert_eq!(msg.read1::<String>().unwrap(), "test0");
          reply.append1(Path::new("/test").unwrap())
        } else {
          let (_, key) = msg.read2::<String, String>().unwrap();
          match key.as_str() {
            "StateReason" => reply.append1(Variant((100u32, 0u32))),
            "Managed" => reply.append1(Variant(true)),
            "Driver" => reply.append1(Variant("dummy")),
            "DeviceType" => reply.append1(Variant(1u32)),
            "Ip4Config" => reply.append1(Variant(Path::new("/ip").unwrap())),
            "Ip6Config" => reply.append1(Variant(Path::new("/").unwrap())),
            "Gateway" => reply.append1(Variant("192.0.2.1")),
            "NameserverData" => {
              let mut map = PropMap::new();
              map.insert("address".into(), Variant(Box::new("192.0.2.53".to_owned())));
              reply.append1(Variant(vec![map]))
            }
            _ => panic!("unexpected property"),
          }
        };
        bus.send(reply).unwrap();
        true
      }),
    );
    let task = std::thread::spawn(|| read("device", Some("test0"), &Links::default()));
    while !task.is_finished() {
      bus.process(Duration::from_millis(10)).unwrap();
    }
    let text = task.join().unwrap().unwrap();
    assert!(text.contains("state 100 reason 0"));
    assert!(text.contains("gateway 192.0.2.1 dns 192.0.2.53"));
  }

  #[test]
  #[ignore = "requires isolated network namespace with lo up"]
  fn isolated_dumps() {
    let cli = std::env::var_os("BENCH_CLI").is_some();
    for _ in 0..100 {
      let links = Links::default();
      for (key, args, expected) in [
        ("addresses", &["ip", "-brief", "address"][..], "127.0.0.1/8"),
        (
          "routes",
          &["ip", "route", "show", "table", "all"],
          "127.0.0.1",
        ),
        ("neighbours", &["ip", "neigh"], ""),
        ("link", &["ip", "-s", "link", "show", "dev", "lo"], "RX"),
      ] {
        let text = if cli {
          let result = super::super::command(args);
          assert_eq!(result["ok"], true);
          result["output"].as_str().unwrap().to_owned()
        } else {
          read(key, Some("lo"), &links).expect(key)
        };
        assert!(text.contains(expected), "{key}: {text}");
      }
    }
  }

  #[test]
  #[ignore = "requires isolated network namespace with lo up"]
  fn concurrent_link_inventory() {
    let run = |shared: bool| {
      let links = Links::default();
      std::thread::scope(|scope| {
        let links = &links;
        ["addresses", "routes", "neighbours", "link"]
          .map(|key| {
            scope.spawn(move || {
              let separate = Links::default();
              read(key, Some("lo"), if shared { links } else { &separate }).unwrap()
            })
          })
          .map(|t| t.join().unwrap())
      })
    };
    assert_eq!(run(true), run(false));
    if let Ok(mode) = std::env::var("BENCH_LINKS") {
      for _ in 0..1000 {
        std::hint::black_box(run(mode == "shared"));
      }
    }
  }
}
