function pages(hasLockAppearance) {
  return [
    { key: "system", label: "Overview", icon: "cpu", group: "System" },
    { key: "modified", label: "Modified settings", icon: "sliders", group: "System" },
    { key: "power", label: "Power & battery", icon: "battery", group: "System" },
    { key: "storage", label: "Storage", icon: "hard-drive", group: "System" },
    { key: "diagnostics", label: "Diagnostics", icon: "info", group: "System" },
    { key: "dateTime", label: "Date & time", icon: "calendar", group: "System", page: "DateTimeSettings" },
    { key: "users", label: "Users", icon: "user", group: "System", page: "UsersSettings" },
    { key: "updates", label: "Updates", icon: "refresh-cw", group: "System", page: "UpdatesSettings" },
    { key: "firmware", label: "Firmware", icon: "microchip", group: "System", page: "FirmwareSettings" },
    { key: "connectivity", label: "Wi-Fi", icon: "wifi", group: "Connectivity" },
    { key: "network", label: "Network", icon: "network", group: "Connectivity", page: "NetworkSettings" },
    { key: "bluetooth", label: "Bluetooth", icon: "bluetooth", group: "Connectivity" },
    { key: "monitors", label: "Displays", icon: "monitor", group: "Hardware" },
    { key: "audio", label: "Sound", icon: "volume-2", group: "Hardware" },
    { key: "input", label: "Keyboard & pointer", icon: "keyboard", group: "Hardware" },
    { key: "gamepads", label: "Gamepads", icon: "gamepad-2", group: "Hardware", page: "GamepadSettings" },
    { key: "appearance", label: "Appearance", icon: "sparkles", group: "Personalization", page: "AppearanceSettings" },
    { key: "desktop", label: "Desktop & bar", icon: "layout-panel-top", group: "Personalization" },
    { key: "wallpaper", label: "Wallpaper", icon: "gallery-horizontal-end", group: "Personalization" },
    { key: "weather", label: "Clock & weather", icon: "cloud-sun", group: "Personalization" },
    { key: "defaults", label: "Default apps", icon: "boxes", group: "Preferences", page: "DefaultApplications" },
    { key: "startup", label: "Startup apps", icon: "play", group: "Preferences", page: "StartupApplications" },
    { key: "notifications", label: "Notifications", icon: "bell", group: "Preferences" },
    { key: "privacy", label: "Privacy", icon: "shield", group: "Preferences", page: "PrivacySettings" },
    { key: "environment", label: "Environment", icon: "cog", group: "Preferences", page: "EnvironmentSettings" },
    { key: "lockScreen", label: "Lock screen", icon: "lock", group: "Preferences" },
    { key: "idle", label: "Idle & locking", icon: "clock", group: "Preferences" }
  ].filter(entry => entry.key !== "lockScreen" || hasLockAppearance);
}

function fieldGroups() {
  return {
    display: [
      { title: "Brightness controls", icon: "sun", keys: ["display.linkBrightness", "display.brightnessStep", "display.lockBrightness"] },
      { title: "Night color", icon: "moon", keys: ["display.dayTemperature", "display.nightTemperature"] },
      { title: "Sunrise & sunset", icon: "globe", keys: ["display.latitude", "display.longitude"] },
      { title: "On-screen indicators", icon: "monitor", keys: ["display.osdDurationMs"] }
    ],
    wallpaper: [
      { title: "At login", icon: "monitor", keys: ["wallpaper.startupMode"] },
      { title: "Shuffle", icon: "gallery-horizontal-end", keys: ["wallpaper.folder"] }
    ],
    idle: [
      { title: "When inactive", icon: "clock", keys: ["idle.dimSeconds", "idle.lockSeconds", "idle.screenOffSeconds", "idle.x11LockSeconds", "idle.x11ScreenOffSeconds"] },
      { title: "Postpone automatic locking", icon: "lock", keys: ["idle.deferFullscreen", "idle.deferMicrophone", "idle.deferCamera"] }
    ],
    lockScreen: [
      { title: "Authentication", icon: "key-round", keys: ["lockScreen.promptOutput"] },
      { title: "Privacy & security", icon: "shield", keys: ["lockScreen.personalDetails", "lockScreen.showCamera", "lockScreen.showMicrophone", "lockScreen.showPrivacy", "lockScreen.showSecurity", "lockScreen.showNotificationPreviews"] },
      { title: "Accessibility", icon: "monitor", keys: ["lockScreen.highContrast", "lockScreen.largePrompt", "lockScreen.motion"] },
      { title: "Landscape", icon: "gallery-horizontal-end", keys: ["lockScreen.followWallpaper", "lockScreen.acceleratedDaylight", "lockScreen.smoothWallpaper", "lockScreen.sharpIdle", "lockScreen.adaptiveContrast"] },
      { title: "Clock and hints", icon: "clock", keys: ["lockScreen.showClock", "lockScreen.clockSize", "lockScreen.clockPosition", "lockScreen.oledProtection", "lockScreen.showDate", "lockScreen.showInstructions", "lockScreen.hideInstructions", "lockScreen.showFingerprintHint"] },
      { title: "Wallpaper & backdrop", icon: "file-image", keys: ["lockScreen.wallpaperBlur", "lockScreen.wallpaperBlurPasses", "lockScreen.wallpaperBrightness"] },
      { title: "Greeting & daily content", icon: "user", keys: ["lockScreen.showGreeting", "lockScreen.showQuote", "lockScreen.showWeather"] },
      { title: "System status", icon: "gauge", keys: ["lockScreen.statusPosition", "lockScreen.showBattery", "lockScreen.showNetwork", "lockScreen.showVpn", "lockScreen.showAudio", "lockScreen.showDnd", "lockScreen.showNotificationCount"] },
      { title: "Keyboard", icon: "keyboard", keys: ["lockScreen.showLayout", "lockScreen.showCapsLock"] },
      { title: "Media", icon: "play", keys: ["lockScreen.showMedia", "lockScreen.showMediaArtwork", "lockScreen.allowMediaKeys"] }
    ],
    input: [
      { title: "Keyboard", icon: "keyboard", keys: ["input.repeatDelay", "input.repeatRate"] },
      { title: "Pointer", icon: "mouse", keys: ["input.sensitivity", "input.acceleration"] },
      { title: "Mouse", icon: "mouse", keys: ["input.naturalScroll"] },
      { title: "Trackpad", icon: "laptop", keys: ["input.touchpadNaturalScroll", "input.tapToClick", "input.disableWhileTyping"] }
    ],
    weather: [
      { title: "Clock & calendar", icon: "calendar", keys: ["clock.hourFormat", "clock.dateFormat", "clock.firstDay"] },
      { title: "Weather", icon: "cloud-sun", keys: ["weather.locationMode", "weather.city", "weather.units"] }
    ],
    desktop: [
      { title: "Bar appearance", icon: "layout-panel-top", keys: ["desktop.density", "desktop.workspaceIndicator"] },
      { title: "Panel interactions", icon: "mouse", keys: ["desktop.hoverPreviews", "desktop.hoverCloseDelayMs"] },
      { title: "Clipboard history", icon: "copy", keys: ["desktop.clipboardEnabled", "desktop.clipboardLimit", "desktop.clipboardMiB"] }
    ]
  }
}

function groupsFor(section, fields) {
  return (fieldGroups()[section] || []).map(group => ({
    title: group.title, icon: group.icon,
    fields: group.keys.map(key => fields.find(field => field.key === key)).filter(Boolean)
  })).filter(group => group.fields.length > 0)
}

function lockSummary(fields, prefs) {
  const value = name => prefs.value("lockScreen." + name, undefined);
  const first = fields[0].key;
  if (first === "lockScreen.showClock")
    return value("showClock") ? [value("clockSize"), value("clockPosition")].filter(Boolean).join(" · ") : "Clock off";
  if (first === "lockScreen.wallpaperBlur") {
    const brightness = value("wallpaperBrightness");
    return ["Blur " + (value("wallpaperBlur") ?? "—"), brightness == null ? "" : brightness + "% brightness"].filter(Boolean).join(" · ");
  }
  if (first === "lockScreen.showMedia")
    return !value("showMedia") ? "Media hidden" : value("showMediaArtwork") ? "Title and artwork" : "Title only";
  const switches = fields.filter(field => field.kind === "boolean");
  const enabled = switches.filter(field => prefs.value(field.key, false)).length;
  const motion = fields.some(field => field.key === "lockScreen.motion") && value("motion") ? " · Motion: " + value("motion") : "";
  return enabled + " of " + switches.length + " on" + motion;
}

function idleSteps(fields, prefs) {
  return fields.map(field => ({
    seconds: prefs.value(field.key, 0),
    name: field.label.split(" after")[0],
    icon: field.key === "idle.dimSeconds" ? "sun-dim" : field.key.toLowerCase().includes("lock") ? "lock" : "monitor-off"
  })).filter(step => step.seconds > 0).sort((a, b) => a.seconds - b.seconds);
}

var help = {
  "lockScreen.highContrast": "Use a solid black background and a thick white password field outline.",
  "lockScreen.largePrompt": "Enlarges the password field, hints and power confirmation.",
  "lockScreen.oledProtection": "Varies clock placement. After 1 min idle, the background turns black and the clock and capture indicators shift each minute.",
  "lockScreen.acceleratedDaylight": "Starts after 1 min on AC power. Only the Daylight landscape speeds up.",
  "lockScreen.personalDetails": "Covers greetings, weather, quotes, login history, networks, media and previews. Unknown screens count as external. Counts and capture indicators are separate.",
  "desktop.clipboardEnabled": "Save copies on this computer. Unmarked passwords may be saved. Pausing keeps existing entries.",
  "desktop.clipboardLimit": "1–500 entries. Lower limits remove older unpinned entries immediately.",
  "desktop.clipboardMiB": "1–1024 MiB for copied data and thumbnails. File references use little space.",
  "input.naturalScroll": "Move content in the direction you turn the mouse wheel.",
  "input.touchpadNaturalScroll": "Move content in the same direction as your fingers.",
  "display.linkBrightness": "Brightness keys also adjust the keyboard and supported external displays."
};

// Short labels rely on the section heading. Keep the full names in search and accessibility.
var rowLabels = {
  "idle.deferFullscreen": "While fullscreen",
  "idle.deferMicrophone": "While the microphone is in use",
  "idle.deferCamera": "While the camera is in use",
  "connectivity.bluetoothBatteryAlerts": "Low battery",
  "connectivity.bluetoothBatteryThreshold": "Threshold",
  "desktop.hoverCloseDelayMs": "Close delay",
  "input.naturalScroll": "Natural scrolling",
  "input.touchpadNaturalScroll": "Natural scrolling"
};

var ranges = {
  "input.sensitivity": ["Slow", "Fast", 0.01],
  "input.repeatDelay": ["Short", "Long", 10],
  "input.repeatRate": ["Slow", "Fast", 1],
  "display.dayTemperature": ["Warm", "Cool", 100],
  "display.nightTemperature": ["Warm", "Cool", 100]
};

function normalize(text) {
  return text.toLowerCase().replace(/[- &]+/g, "");
}

function sectionFor(key) {
  const prefix = key.split(".")[0];
  return key.startsWith("connectivity.bluetooth") ? "bluetooth"
    : prefix === "clock" ? "weather" : prefix;
}

function destination(name, sections, fields, battery, apps) {
  const alias = { wifi: "connectivity", sound: "audio", displays: "monitors", overview: "system" };
  const key = Object.prototype.hasOwnProperty.call(alias, name) ? alias[name] : name;
  if (sections.some(page => page.key === key) || (key === "display" && sections.some(page => page.key === "monitors")))
    return { section: key, key: "" };
  return prepare(sections, fields, battery, apps).find(entry => {
    const result = entry.result;
    if (!result.key) return false;
    return (result.section === "notifications" ? "notifications." + result.key : result.key) === key;
  })?.result;
}

function prepare(sections, fields, battery, applications = []) {
  const aliases = {
    network: "wired proxy",
    connectivity: "wifi password wireless network",
    updates: "pacman packages upgrade versions history yay aur daily schedule",
    firmware: "fwupd bios uefi device updates weekly check daily reminders snooze",
    environment: "variables systemd environment.d",
    defaults: "default applications mime",
    startup: "startup applications autostart login",
    appearance: "font icons cursor accent",
    desktop: "application picker ai question clipboard history clear",
    dateTime: "home away timezone locale language regional formats NTP automatic time",
    users: "local accounts login password administrator wheel add remove fingerprints biometric enroll verify",
    privacy: "webcam camera microphone recording screen sharing",
    modified: "changed preferences reset defaults profiles import export",
    system: "system information cpu memory kernel",
    monitors: "resolution scale refresh rate orientation profiles",
    audio: "volume mixer microphone speakers",
    gamepads: "controller joystick gamepad input test buttons sticks drift triggers battery",
    wallpaper: "background desktop picture photos dynamic daylight landscapes offline cache sync favorites rotation shuffle position monitor",
    storage: "usb drives mounts disk",
    bluetooth: "pair device",
    input: "keyboard mouse trackpad"
  };
  const synonyms = {
    "input.sensitivity": "mouse speed cursor speed trackpad speed touchpad speed",
    "connectivity.bluetoothBatteryAlerts": "bluetooth battery alerts",
    "lockScreen.promptOutput": "focused display primary display unlock monitor",
    "idle.screenOffSeconds": "screen timeout sleep turn off screen",
    "idle.x11ScreenOffSeconds": "screen timeout sleep turn off screen",
    "idle.lockSeconds": "auto lock",
    "idle.x11LockSeconds": "auto lock",
    "display.nightTemperature": "night light blue light",
    "desktop.density": "bar density",
    "desktop.workspaceIndicator": "bar pills dots numbers arcade dashes rings applications application icons app icons bars"
  };
  const labels = new Map();
  const entries = sections.map(page => {
    labels.set(page.key, page.label);
    return { terms: normalize(page.label + " " + (aliases[page.key] || "")),
      result: { section: page.key, label: page.label, key: "" } };
  });
  for (const [section, key, label, extra] of [
    ["notifications", "delivery", "Do Not Disturb", "dnd mute notifications"],
    ["notifications", "quietHours", "Quiet hours"],
    ["notifications", "sound", "Notification sound"],
    ["notifications", "presentation", "Popups and duration"],
    ["notifications", "privacy", "Privacy and history"],
    ["network", "vpn", "VPN", "wireguard"],
    ["network", "card:ethernet", "Ethernet"],
    ["network", "card:dns", "DNS for active connections"],
    ["appearance", "card:theme", "Desktop theme", "dark mode light mode"],
    ["startup", "card:services", "User services"],
    ["updates", "card:packages", "Installed packages"],
    ["modified", "card:profiles", "Preference profiles", "import profile export profile"],
    ["privacy", "card:capture", "Capture activity", "screen sharing"],
    ["connectivity", "wifiSetup", "Hidden networks and saved profiles", "advanced network setup enterprise wifi saved wifi profiles"]
  ]) {
    if (labels.has(section)) entries.push({ terms: normalize(label + " " + (extra || "")),
      result: { section, label: labels.get(section) + " · " + label, key } });
  }
  if (labels.has("defaults")) {
    for (const role of ["Browser", "Text editor", "File manager", "Email", "PDF viewer", "Image viewer", "Terminal"])
      entries.push({ terms: normalize("Default " + role),
        result: { section: "defaults", label: labels.get("defaults") + " · " + role, key: "role:" + role } });
  }
  for (const field of fields) {
    const prefix = field.key.split(".")[0];
    if (prefix === "power" && !battery) continue;
    const section = sectionFor(field.key);
    const label = labels.get(section === "display" ? "monitors" : section);
    if (label !== undefined) entries.push({ terms: normalize([field.label, rowLabels[field.key], synonyms[field.key]].filter(Boolean).join(" ")),
      help: normalize(help[field.key] || ""),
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

function results(query, entries, suggest = true) {
  const needle = normalize(query.trim());
  if (!needle) return [];
  const matches = [];
  const exact = [];
  const incidental = [];
  for (let i = 0; i < entries.length; i++) {
    const entry = entries[i];
    if (entry.terms.includes(needle)) {
      const label = entry.result.label.split(" · ").pop();
      if (normalize(label) === needle) exact.push(entry.result);
      else matches.push(entry.result);
    } else if (entry.help?.includes(needle)) incidental.push(entry.result);
  }
  if (exact.length || matches.length || incidental.length) return exact.concat(matches, incidental);
  // Keep exact ranking stable. Only suggest near matches when there are no hits.
  if (suggest && !matches.length && needle.length >= 4 && needle.length <= 48) {
    // One edit leaves at least one of these fragments intact. Skip the
    // middle character so even a transposition cannot affect both.
    const middle = Math.floor(needle.length / 2);
    const left = needle.slice(0, middle);
    const right = needle.slice(middle + 1);
    for (let i = 0; i < entries.length; i++) {
      const entry = entries[i];
      if (!entry.terms.includes(left) && !entry.terms.includes(right)) continue;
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
