function normalize(text) {
  return text.toLowerCase().replace(/[- &]+/g, "");
}

function sectionFor(key) {
  const prefix = key.split(".")[0];
  return key.startsWith("connectivity.bluetooth") ? "bluetooth"
    : prefix === "clock" ? "weather" : prefix;
}

function prepare(sections, fields, battery, applications = []) {
  const aliases = {
    modified: "changed preferences reset defaults profiles import export",
    system: "system information cpu memory kernel",
    monitors: "resolution scale refresh rate orientation profiles",
    audio: "volume mixer microphone speakers",
    notifications: "do not disturb dnd",
    wallpaper: "background desktop picture",
    storage: "usb drives mounts disk",
    bluetooth: "pair device",
    input: "keyboard mouse trackpad"
  };
  const synonyms = {
    "input.sensitivity": "mouse speed cursor speed",
    "idle.screenOffSeconds": "screen timeout sleep",
    "idle.x11ScreenOffSeconds": "screen timeout sleep",
    "idle.lockSeconds": "auto lock",
    "idle.x11LockSeconds": "auto lock",
    "display.nightTemperature": "night light blue light",
    "desktop.density": "bar density"
  };
  const labels = new Map();
  const entries = sections.map(page => {
    labels.set(page.key, page.label);
    return { terms: normalize(page.label + " " + (aliases[page.key] || "")),
      result: { section: page.key, label: page.label, key: "" } };
  });
  if (labels.has("notifications")) {
    for (const [key, label] of [["quietHours", "Quiet hours"], ["sound", "Notification sound"],
      ["presentation", "Popups and duration"], ["privacy", "Privacy and history"]]) {
      entries.push({ terms: normalize(label),
        result: { section: "notifications", label: "Notifications · " + label, key } });
    }
  }
  for (const field of fields) {
    const prefix = field.key.split(".")[0];
    if (prefix === "power" && !battery) continue;
    const section = sectionFor(field.key);
    const label = labels.get(section === "display" ? "monitors" : section);
    if (label !== undefined) entries.push({ terms: normalize(field.label + " " + (synonyms[field.key] || "")),
      result: { section, label: label + " · " + field.label, key: field.key } });
  }
  if (labels.has("notifications")) {
    for (const app of applications) {
      entries.push({ terms: normalize(app.appName), result: {
        section: "notifications", label: "Notifications · " + app.appName, key: "app:" + app.key
      } });
    }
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
  // Keep exact ranking stable. Only suggest near matches when there are no hits.
  if (!matches.length && needle.length >= 4 && needle.length <= 48) {
    for (const entry of entries) {
      if (nearMatch(needle, entry.terms)) matches.push(entry.result);
    }
  }
  return matches;
}

function nearMatch(query, terms) {
  // One omitted, extra, substituted or transposed character in a substring.
  for (let start = 0; start <= terms.length - query.length + 1; start++) {
    let i = 0;
    while (i < query.length && query[i] === terms[start + i]) i++;
    const offset = start + i;
    if (terms.startsWith(query.slice(i + 1), offset) ||
        terms.startsWith(query.slice(i + 1), offset + 1) ||
        terms.startsWith(query.slice(i), offset + 1) ||
        (query[i] === terms[offset + 1] && query[i + 1] === terms[offset] &&
          terms.startsWith(query.slice(i + 2), offset + 2))) return true;
  }
  return false;
}
