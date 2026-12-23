//! A failed or ambiguous read delegates the entire affected view to util-linux.
use serde_json::{json, Value};
use std::{
  fs,
  io::{BufRead, BufReader},
  path::Path,
};

fn decode(raw: &str) -> Option<String> {
  let mut parts = raw.split('\\');
  let mut out = parts.next()?.to_owned();
  for part in parts {
    out.push(match part.get(..3)? {
      "040" => ' ',
      "011" => '\t',
      "012" => '\n',
      "134" => '\\',
      _ => return None,
    });
    out.push_str(&part[3..]);
  }
  Some(out)
}

fn entries(table: &str) -> Option<Vec<Value>> {
  let mut rows = Vec::new();
  for line in table
    .lines()
    .map(str::trim)
    .filter(|s| !s.is_empty() && !s.starts_with('#'))
  {
    let mut fields = line.split_ascii_whitespace();
    let source = decode(fields.next()?)?;
    let target = decode(fields.next()?)?;
    let kind = fields.next()?;
    fields.next()?;
    for (index, field) in fields.enumerate() {
      if field.starts_with('#') {
        break;
      }
      if index >= 2 || field.parse::<u32>().is_err() {
        return None;
      }
    }
    if target != "none"
      && (!target.starts_with('/')
        || target.contains("//")
        || target.split('/').any(|c| matches!(c, "." | ".."))
        || (target.len() > 1 && target.ends_with('/')))
    {
      return None;
    }
    let row = json!({"source":source,"target":target,"fstype":kind});
    if super::eligible(&row) {
      rows.push(row);
    }
  }
  Some(rows)
}

// Stream the namespace, retaining only relevant records. In particular, never
// resolve or stat a target: that could activate an automounter or block on NFS.
fn scan(
  path: &Path,
  mut visit: impl FnMut(&str, &str, &str, &str, &str, u64) -> Option<()>,
) -> Option<()> {
  let mut input = BufReader::new(fs::File::open(path).ok()?);
  let mut line = String::new();
  while input.read_line(&mut line).ok()? != 0 {
    let (left, right) = line.split_once(" - ")?;
    let mut fields = left.split_ascii_whitespace();
    let id = fields.next()?.parse().ok()?;
    let dev = fields.nth(1)?;
    let root = fields.next()?;
    let target = fields.next()?;
    let mut tail = right.split_ascii_whitespace();
    let kind = tail.next()?;
    visit(dev, root, target, kind, tail.next()?, id)?;
    line.clear();
  }
  Some(())
}

pub(super) fn mounts(identity: bool) -> Option<Vec<Value>> {
  table_mounts(
    &fs::read_to_string("/etc/fstab").ok()?,
    Path::new("/proc/self/mountinfo"),
    identity,
  )
}
fn table_mounts(table: &str, info: &Path, identity: bool) -> Option<Vec<Value>> {
  let rows = entries(table)?;
  if rows.is_empty() {
    return Some(rows);
  }
  let mut live = Vec::new();
  scan(info, |_, root, target, kind, source, id| {
    let target = decode(target)?;
    if rows.iter().any(|row| row["target"] == target) {
      // findmnt annotates bind roots and subvolumes in SOURCE.
      if root != "/" {
        return None;
      }
      live.push(json!({"target":target,"source":decode(source)?,"fstype":kind,"id":id}));
    }
    Some(())
  })?;
  Some(super::select_mounts(rows, &live, identity))
}

fn attr(path: &Path, key: &str) -> Option<String> {
  Some(fs::read_to_string(path.join(key)).ok()?.trim().to_owned())
}
fn size(path: &Path) -> Option<u64> {
  attr(path, "size")?
    .parse::<u64>()
    .ok()?
    .checked_mul(512)
    .filter(|v| *v > 0)
}
fn property<'a>(data: &'a str, key: &str) -> Option<&'a str> {
  data.lines().find_map(|line| line.strip_prefix(key))
}
fn label(data: &str) -> Option<Option<String>> {
  let Some(raw) = property(data, "E:ID_FS_LABEL_ENC=") else {
    return property(data, "E:ID_FS_LABEL=").is_none().then_some(None);
  };
  let mut bytes = Vec::new();
  let mut chunks = raw.split('\\');
  bytes.extend_from_slice(chunks.next()?.as_bytes());
  for chunk in chunks {
    let hex = chunk.strip_prefix('x')?;
    bytes.push(u8::from_str_radix(hex.get(..2)?, 16).ok()?);
    bytes.extend_from_slice(&hex.as_bytes()[2..]);
  }
  Some(Some(String::from_utf8(bytes).ok()?))
}

pub(super) fn disks() -> Option<Vec<Value>> {
  block_devices(
    Path::new("/sys/block"),
    Path::new("/run/udev/data"),
    Path::new("/proc/self/mountinfo"),
    Path::new("/proc/swaps"),
  )
}
fn block_devices(block: &Path, udev: &Path, info: &Path, swaps: &Path) -> Option<Vec<Value>> {
  let mut disks = Vec::new();
  let mut generations = Vec::new();
  for item in fs::read_dir(block).ok()? {
    let item = item.ok()?;
    // /sys/block links contain the bus ancestry. Avoid walking every
    // component of unrelated PCI and virtual device paths.
    let link = fs::read_link(item.path()).ok()?;
    if !link.ancestors().any(|p| {
      p.file_name()
        .and_then(|n| n.to_str())
        .and_then(|n| n.strip_prefix("usb"))
        .is_some_and(|n| !n.is_empty() && n.bytes().all(|b| b.is_ascii_digit()))
    }) {
      continue;
    }
    let path = item.path().canonicalize().ok()?;
    let name = item.file_name().into_string().ok()?;
    if !name.starts_with("sd") || attr(&path, "device/type")? != "0" {
      return None;
    }
    let seq = attr(&path, "diskseq")?.parse::<u64>().ok()?;
    let metadata = |node: &Path| {
      if fs::read_dir(node.join("holders")).ok()?.next().is_some() {
        return None;
      }
      let dev = attr(node, "dev")?;
      let data = fs::read_to_string(udev.join(format!("b{dev}"))).ok()?;
      if property(&data, "E:ID_BUS=")? != "usb" {
        return None;
      }
      Some((dev, data))
    };
    let (_, data) = metadata(&path)?;
    let mut parts = Vec::new();
    for sub in fs::read_dir(&path).ok()? {
      let sub = sub.ok()?;
      let part = sub.file_name().into_string().ok()?;
      if !part.starts_with(&name) {
        continue;
      }
      let node = sub.path();
      let number = attr(&node, "partition")?.parse::<u32>().ok()?;
      let (dev, data) = metadata(&node)?;
      let kind = property(&data, "E:ID_FS_TYPE=")?;
      if !matches!(
        kind,
        "ext2" | "ext3" | "ext4" | "vfat" | "exfat" | "ntfs" | "xfs"
      ) {
        return None;
      }
      parts.push(json!({
        "type":"part", "path":format!("/dev/{part}"), "dev":dev, "number":number,
        "label":label(&data)?, "fstype":kind, "size":size(&node)?, "mountpoints":[]
      }));
    }
    parts.sort_by_key(|p| p["number"].as_u64());
    disks.push(json!({
      "name":name, "path":format!("/dev/{name}"), "type":"disk", "tran":"usb",
      "label":label(&data)?, "disk-seq":seq, "size":size(&path)?, "children":parts
    }));
    generations.push((item.path(), seq));
  }
  if disks.is_empty() {
    return Some(disks);
  }
  if fs::read_to_string(swaps)
    .ok()?
    .lines()
    .skip(1)
    .any(|s| s.starts_with("/dev/sd"))
  {
    return None;
  }
  scan(info, |dev, _, target, kind, source, _| {
    for disk in &mut disks {
      for part in disk["children"].as_array_mut()? {
        if part["dev"] == dev || part["path"] == source {
          if part["dev"] != dev || part["path"] != source || kind.starts_with("fuse") {
            return None;
          }
          let points = part["mountpoints"].as_array_mut()?;
          if !points.is_empty() {
            return None;
          }
          points.push(json!(decode(target)?));
        }
      }
    }
    Some(())
  })?;
  for (node, seq) in generations {
    if attr(&node, "diskseq")? != seq.to_string() {
      return None;
    }
  }
  disks.sort_by(|a, b| a["name"].as_str().cmp(&b["name"].as_str()));
  Some(disks)
}

#[cfg(test)]
mod tests {
  use super::*;
  use std::os::unix::fs::symlink;

  const TABLE: &str = "UUID=test /mnt/my\\040disk ext4 defaults 0 0\n";
  const INFO: &str = "42 1 8:17 / /mnt/my\\040disk rw shared:2 - ext4 /dev/sdb1 rw\n";
  fn fixture() -> tempfile::TempDir {
    let dir = tempfile::tempdir().unwrap();
    let root = dir.path();
    for folder in [
      "block",
      "usb1/sdb/device",
      "usb1/sdb/holders",
      "usb1/sdb/sdb1/holders",
      "udev",
    ] {
      fs::create_dir_all(root.join(folder)).unwrap();
    }
    symlink(root.join("usb1/sdb"), root.join("block/sdb")).unwrap();
    for (file, value) in [
      ("info", INFO),
      ("swaps", "Filename\n"),
      ("usb1/sdb/device/type", "0"),
      ("usb1/sdb/diskseq", "9007199254740993"),
      ("usb1/sdb/dev", "8:16"),
      ("usb1/sdb/size", "100"),
      ("usb1/sdb/sdb1/partition", "1"),
      ("usb1/sdb/sdb1/dev", "8:17"),
      ("usb1/sdb/sdb1/size", "80"),
      ("udev/b8:16", "E:ID_BUS=usb"),
      (
        "udev/b8:17",
        "E:ID_BUS=usb\nE:ID_FS_LABEL_ENC=My\\x20Disk\nE:ID_FS_TYPE=ext4",
      ),
    ] {
      fs::write(root.join(file), value).unwrap();
    }
    dir
  }
  fn devices(dir: &Path) -> Option<Vec<Value>> {
    block_devices(
      &dir.join("block"),
      &dir.join("udev"),
      &dir.join("info"),
      &dir.join("swaps"),
    )
  }
  #[test]
  fn empty_inventory_needs_no_mount_reads() {
    let dir = fixture();
    let root = dir.path();
    fs::remove_file(root.join("block/sdb")).unwrap();
    symlink(
      "../../devices/virtual/block/loop0",
      root.join("block/loop0"),
    )
    .unwrap();
    fs::remove_file(root.join("info")).unwrap();
    assert_eq!(devices(root), Some(vec![]));
    assert_eq!(
      table_mounts("# comment\n", &root.join("info"), true),
      Some(vec![])
    );
    assert!(entries("x /mnt/bad ext4 defaults wrong").is_none());
  }

  #[test]
  fn partition_identity_and_unsupported_topology() {
    let dir = fixture();
    let root = dir.path();
    let disks = devices(root).unwrap();
    let result = super::super::select_devices(disks.clone(), true);
    assert_eq!(
      result[0],
      json!({"id":"/dev/sdb","name":"sdb","size":51200,"volumes":[{"path":"/dev/sdb1","name":"My Disk","filesystem":"ext4","mounts":["/mnt/my disk"],"size":40960,"diskSequence":"9007199254740993"}]})
    );
    assert!(super::super::select_devices(disks, false)[0]["volumes"][0]
      .get("diskSequence")
      .is_none());
    fs::write(root.join("info"), INFO.replace("8:17", "8:33")).unwrap();
    assert!(devices(root).is_none());
    fs::write(root.join("info"), "").unwrap();
    fs::create_dir(root.join("usb1/sdb/holders/dm-0")).unwrap();
    assert!(devices(root).is_none());
  }
  #[test]
  fn protected_targets_and_stacked_mounts() {
    let dir = fixture();
    let info = dir.path().join("info");
    fs::write(
      &info,
      format!(
        "{INFO}{}{}",
        INFO.replace("42", "43"),
        INFO.replace("ext4", "autofs")
      ),
    )
    .unwrap();
    let rows = table_mounts(TABLE, &info, true).unwrap();
    assert_eq!(
      rows,
      vec![
        json!({"target":"/mnt/my disk","source":"/dev/sdb1","filesystem":"ext4","mountId":"43"})
      ]
    );
    assert!(table_mounts(TABLE, &info, false).unwrap()[0]
      .get("mountId")
      .is_none());
    assert!(entries("x /home/user ext4 defaults\nx / swap defaults")
      .unwrap()
      .is_empty());
    assert!(entries("x /mnt/../home ext4 defaults").is_none());
    fs::write(&info, INFO.replace(" / ", " /sub ")).unwrap();
    assert!(table_mounts(TABLE, &info, true).is_none());
  }
  #[test]
  #[ignore = "run alone, with fixture commands in PATH for the util-linux baseline"]
  fn inventory_cost() {
    let dir = fixture();
    let root = dir.path();
    let start = std::time::Instant::now();
    for _ in 0..100 {
      let (d, m) = if super::super::native_enabled() {
        (
          super::super::select_devices(devices(root).unwrap(), true),
          table_mounts(TABLE, &root.join("info"), true).unwrap(),
        )
      } else {
        (
          super::super::devices(true).unwrap(),
          super::super::mounts(true).unwrap(),
        )
      };
      assert_eq!(d[0]["volumes"][0]["diskSequence"], "9007199254740993");
      assert_eq!(m[0]["mountId"], "42");
    }
    eprintln!("{:?}", start.elapsed());
    for who in [libc::RUSAGE_SELF, libc::RUSAGE_CHILDREN] {
      let mut usage = std::mem::MaybeUninit::uninit();
      // SAFETY: successful getrusage initializes the supplied output buffer.
      let u = unsafe {
        assert_eq!(libc::getrusage(who, usage.as_mut_ptr()), 0);
        usage.assume_init()
      };
      eprintln!(
        "peak {} KiB, cpu {} us",
        u.ru_maxrss,
        (u.ru_utime.tv_sec + u.ru_stime.tv_sec) * 1000000 + u.ru_utime.tv_usec + u.ru_stime.tv_usec
      );
    }
  }
}
