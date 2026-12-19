function results(query, sections, fields, battery) {
  const normalize = text => text.toLowerCase().replace(/[- &]+/g, "");
  const needle = normalize(query.trim());
  if (!needle) return [];
  const aliases = {
    system: "system information cpu memory kernel",
    monitors: "resolution scale refresh rate orientation profiles",
    audio: "volume mixer microphone speakers",
    notifications: "quiet hours do not disturb dnd history popups",
    storage: "usb drives mounts disk",
    bluetooth: "pair device",
    input: "keyboard mouse trackpad"
  };
  const pages = sections.filter(page => normalize(page.label + " " + (aliases[page.key] || "")).includes(needle))
    .map(page => ({ section: page.key, label: page.label, key: "" }));
  for (const field of fields) {
    if (!normalize(field.label).includes(needle)) continue;
    const prefix = field.key.split(".")[0];
    if (prefix === "power" && !battery) continue;
    const section = field.key.startsWith("connectivity.bluetooth") ? "bluetooth"
      : prefix === "clock" ? "weather" : prefix;
    const page = sections.find(item => item.key === (section === "display" ? "monitors" : section));
    if (page) pages.push({ section, label: page.label + " · " + field.label, key: field.key });
  }
  return pages;
}
