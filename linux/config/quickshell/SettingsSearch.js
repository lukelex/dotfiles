function normalize(text) {
  return text.toLowerCase().replace(/[- &]+/g, "");
}

function prepare(sections, fields, battery) {
  const aliases = {
    system: "system information cpu memory kernel",
    monitors: "resolution scale refresh rate orientation profiles",
    audio: "volume mixer microphone speakers",
    notifications: "quiet hours do not disturb dnd history popups",
    storage: "usb drives mounts disk",
    bluetooth: "pair device",
    input: "keyboard mouse trackpad"
  };
  const labels = new Map();
  const entries = sections.map(page => {
    labels.set(page.key, page.label);
    return { terms: normalize(page.label + " " + (aliases[page.key] || "")),
      result: { section: page.key, label: page.label, key: "" } };
  });
  for (const field of fields) {
    const prefix = field.key.split(".")[0];
    if (prefix === "power" && !battery) continue;
    const section = field.key.startsWith("connectivity.bluetooth") ? "bluetooth"
      : prefix === "clock" ? "weather" : prefix;
    const label = labels.get(section === "display" ? "monitors" : section);
    if (label !== undefined) entries.push({ terms: normalize(field.label),
      result: { section, label: label + " · " + field.label, key: field.key } });
  }
  return entries;
}

function results(query, entries) {
  const needle = normalize(query.trim());
  if (!needle) return [];
  const matches = [];
  for (const entry of entries) {
    if (entry.terms.includes(needle)) matches.push(entry.result);
  }
  return matches;
}
