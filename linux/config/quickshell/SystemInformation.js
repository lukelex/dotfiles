function bytes(value) {
  if (!Number.isFinite(value) || value < 0)
    return "Unavailable";
  const units = ["B", "KiB", "MiB", "GiB", "TiB"];
  let index = 0;
  while (value >= 1024 && index < units.length - 1) {
    value /= 1024;
    index++;
  }
  return value.toFixed(index ? 1 : 0) + " " + units[index];
}

function normalize(data) {
  if (!Array.isArray(data) || !data.some(entry => entry && entry.result))
    throw new Error("No system information returned");
  const result = type => data.find(entry => entry && entry.type === type)?.result;
  const object = type => result(type) || {};
  const list = type => Array.isArray(result(type)) ? result(type) : [];
  const row = (icon, label, value) => ({ icon, label, value: value || "Unavailable", usage: -1 });
  const validCapacity = (used, total) => Number.isFinite(used) && Number.isFinite(total)
    && used >= 0 && used <= total;
  const metric = (icon, label, used, total) => {
    if (!validCapacity(used, total)) return row(icon, label, "Unavailable");
    if (total === 0) return row(icon, label, "None");
    const usage = used / total;
    return { icon, label, usage, value: bytes(used) + " / " + bytes(total) + " · " + Math.round(usage * 100) + "%" };
  };
  const title = object("Title"), host = object("Host"), os = object("OS");
  const cpu = object("CPU"), kernel = object("Kernel"), wm = object("WM");
  const memory = object("Memory"), packages = object("Packages");
  const cores = cpu.cores?.physical && cpu.cores?.logical
    ? cpu.cores.physical + " cores · " + cpu.cores.logical + " threads" : "";
  const hardware = [row("cpu", "Processor", [cpu.cpu, cores].filter(Boolean).join("\n"))];
  for (const gpu of list("GPU"))
    hardware.push(row("monitor", "Graphics", [gpu.name, gpu.type, gpu.driver].filter(Boolean).join(" · ")));
  hardware.push(metric("memory-stick", "Memory", memory.used, memory.total));
  const swap = result("Swap");
  const swaps = Array.isArray(swap) ? swap : [swap];
  hardware.push(swaps.every(s => validCapacity(s?.used, s?.total))
    ? metric("memory-stick", "Swap", swaps.reduce((n, s) => n + s.used, 0), swaps.reduce((n, s) => n + s.total, 0))
    : row("memory-stick", "Swap", "Unavailable"));

  // Btrfs subvolumes report the same underlying capacity. Show it only once.
  const disks = new Map();
  for (const disk of list("Disk")) {
    const key = disk.mountFrom && disk.filesystem === "btrfs"
      ? disk.mountFrom + ":" + disk.filesystem : disk.mountpoint;
    if (disks.has(key)) {
      disks.get(key).mounts.push(disk.mountpoint);
      disks.get(key).label += ", " + disk.mountpoint;
      continue;
    }
    const total = disk.bytes?.total;
    const free = disk.bytes?.free;
    const used = disk.bytes?.used ?? (Number.isFinite(total) && Number.isFinite(free)
      && free >= 0 && free <= total ? total - free : undefined);
    const entry = metric("hard-drive", disk.mountpoint || "Storage", used, total);
    if (validCapacity(free, total) && total > 0) entry.free = bytes(free);
    entry.mounts = [disk.mountpoint];
    entry.value += disk.filesystem ? " · " + disk.filesystem : "";
    disks.set(key, entry);
  }
  const minutes = Math.floor(object("Uptime").uptime / 60000);
  const uptime = Number.isFinite(minutes)
    ? (minutes >= 1440 ? Math.floor(minutes / 1440) + "d " : "") + Math.floor(minutes % 1440 / 60) + "h " + minutes % 60 + "m" : "";
  const session = [
    row("clock", "Uptime", uptime),
    row("cpu", "Kernel", [kernel.name, kernel.release, kernel.architecture].filter(Boolean).join(" · ")),
    row("monitor", "Desktop", [object("DE").prettyName, wm.prettyName, wm.version].filter(Boolean).join(" · ")),
    row("monitor", "Session", wm.protocolName),
    row("box", "Login shell", title.userShell),
    row("box", "Packages", Number.isFinite(packages.all) ? String(packages.all) : "")
  ];
  return {
    hostname: title.hostName || "This computer",
    model: [host.vendor, host.version || host.family || host.name].filter(Boolean).join(" · "),
    os: os.prettyName || os.name || "",
    groups: [
      { title: "Hardware", icon: "cpu", rows: hardware },
      { title: "Storage", icon: "hard-drive", rows: Array.from(disks.values()) },
      { title: "Desktop & session", icon: "box", rows: session }
    ].filter(group => group.rows.length)
  };
}
