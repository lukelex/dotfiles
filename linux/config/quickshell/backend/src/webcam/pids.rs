use std::{
  fs,
  io::{self, Read},
  os::unix::fs::MetadataExt,
  path::Path,
};

pub(super) fn visit(proc: &Path, mut scan: impl FnMut(&Path)) -> io::Result<()> {
  if proc == Path::new("/proc")
    && fs::read_link("/proc/self")
      .is_ok_and(|pid| pid == Path::new(&std::process::id().to_string()))
  {
    if let Ok(pids) = live(Path::new("/sys/fs/cgroup")) {
      for pid in pids {
        scan(&proc.join(pid.to_string()));
      }
      return Ok(());
    }
  }
  for pid in fs::read_dir(proc)?.flatten() {
    if pid
      .file_name()
      .as_encoded_bytes()
      .iter()
      .all(u8::is_ascii_digit)
    {
      scan(&pid.path());
    }
  }
  Ok(())
}

fn descendants(root: &Path) -> io::Result<usize> {
  fs::read_to_string(root.join("cgroup.stat"))?
    .lines()
    .find_map(|line| line.strip_prefix("nr_descendants ")?.parse().ok())
    .ok_or_else(|| io::Error::other("Missing cgroup count"))
}

// cgroup v2 lists live process leaders, excluding unreaped zombies. Require a
// complete walk: any unreadable or disappearing group falls back to procfs.
pub(super) fn live(root: &Path) -> io::Result<Vec<u32>> {
  let expected = descendants(root)?;
  let mut visited = 0;
  let mut groups = vec![root.to_owned()];
  let mut pids = Vec::new();
  let mut contents = String::new();
  while let Some(group) = groups.pop() {
    visited += 1;
    contents.clear();
    fs::File::open(group.join("cgroup.procs"))?.read_to_string(&mut contents)?;
    for line in contents.lines() {
      pids.push(line.parse::<u32>().map_err(io::Error::other)?);
    }
    // kernfs reports 2 + the number of immediate subdirectories.
    if fs::metadata(&group)?.nlink() == 2 {
      continue;
    }
    for entry in fs::read_dir(group)? {
      let entry = entry?;
      if entry.file_type()?.is_dir() {
        groups.push(entry.path());
      }
    }
  }
  if visited - 1 != expected
    || descendants(root)? != expected
    || !pids.contains(&1)
    || !pids.contains(&std::process::id())
  {
    return Err(io::Error::other("Incomplete cgroup hierarchy"));
  }
  Ok(pids)
}
