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
    { key: "desktop", label: "Desktop & bar", icon: "settings", group: "Personalization" },
    { key: "wallpaper", label: "Wallpaper", icon: "gallery-horizontal-end", group: "Personalization" },
    { key: "weather", label: "Clock & weather", icon: "calendar", group: "Personalization" },
    { key: "defaults", label: "Default applications", icon: "boxes", group: "Preferences", page: "DefaultApplications" },
    { key: "startup", label: "Startup applications", icon: "play", group: "Preferences", page: "StartupApplications" },
    { key: "notifications", label: "Notifications", icon: "bell", group: "Preferences" },
    { key: "privacy", label: "Privacy", icon: "lock", group: "Preferences", page: "PrivacySettings" },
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
      { title: "Postpone locking", icon: "lock", keys: ["idle.deferFullscreen", "idle.deferMicrophone", "idle.deferCamera"] }
    ],
    lockScreen: [
      { title: "Authentication", icon: "monitor", keys: ["lockScreen.promptOutput"] },
      { title: "Accessibility", icon: "monitor", keys: ["lockScreen.highContrast", "lockScreen.largePrompt", "lockScreen.motion"] },
      { title: "Landscape", icon: "gallery-horizontal-end", keys: ["lockScreen.followWallpaper", "lockScreen.acceleratedDaylight", "lockScreen.smoothWallpaper", "lockScreen.sharpIdle", "lockScreen.adaptiveContrast"] },
      { title: "Clock and hints", icon: "clock", keys: ["lockScreen.showClock", "lockScreen.clockSize", "lockScreen.clockPosition", "lockScreen.oledProtection", "lockScreen.showDate", "lockScreen.showInstructions", "lockScreen.hideInstructions", "lockScreen.showFingerprintHint"] },
      { title: "Wallpaper & backdrop", icon: "monitor", keys: ["lockScreen.wallpaperBlur", "lockScreen.wallpaperBlurPasses", "lockScreen.wallpaperBrightness"] },
      { title: "Greeting & daily content", icon: "user", keys: ["lockScreen.showGreeting", "lockScreen.showQuote", "lockScreen.showWeather"] },
      { title: "System status", icon: "gauge", keys: ["lockScreen.statusPosition", "lockScreen.showBattery", "lockScreen.showNetwork", "lockScreen.showVpn", "lockScreen.showAudio", "lockScreen.showDnd", "lockScreen.showNotificationCount"] },
      { title: "Keyboard", icon: "keyboard", keys: ["lockScreen.showLayout", "lockScreen.showCapsLock"] },
      { title: "Privacy & security", icon: "lock", keys: ["lockScreen.personalDetails", "lockScreen.showCamera", "lockScreen.showMicrophone", "lockScreen.showPrivacy", "lockScreen.showSecurity", "lockScreen.showNotificationPreviews"] },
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

var help = {
  "lockScreen.highContrast": "Use a solid black background and a thick white password field outline.",
  "lockScreen.largePrompt": "Enlarge the password field, dots, instructions and power confirmation. Type your password, then use Ctrl+R for restart or Ctrl+P for shutdown. Enter confirms and Esc cancels.",
  "lockScreen.oledProtection": "Vary the clock position between locks. After a minute of inactivity, turn the background black and shift the clock and active camera or microphone indicators slightly each minute.",
  "lockScreen.promptOutput": "Focused uses the active monitor on Hyprland or the pointer on X11. If a saved display is disconnected, the prompt moves to an available display.",
  "lockScreen.personalDetails": "Hide greetings, weather, quotes, login history, network names, media and notification previews. Built-in only treats unknown displays as external. Counts and capture indicators follow their own settings.",
  "desktop.clipboardEnabled": "Save copies on this computer. Unmarked passwords may be saved. Pausing keeps existing entries.",
  "desktop.clipboardLimit": "1–500 entries. Lower limits remove older unpinned entries immediately.",
  "desktop.clipboardMiB": "1–1024 MiB for copied data and thumbnails. File references use little space.",
  "input.naturalScroll": "Move content in the direction you turn the mouse wheel.",
  "input.touchpadNaturalScroll": "Move content in the same direction as your fingers.",
  "input.disableWhileTyping": "Ignore accidental touchpad input while you type.",
  "display.linkBrightness": "Brightness keys also adjust the keyboard and supported external displays.",
  "idle.deferMicrophone": "Postpone automatic locking while an app uses the microphone.",
  "idle.deferCamera": "Postpone automatic locking while an app uses the camera."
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
    network: "ethernet wired vpn dns proxy",
    updates: "pacman packages upgrade versions history yay aur daily schedule",
    firmware: "fwupd bios uefi device updates weekly check daily reminders snooze",
    environment: "variables systemd environment.d",
    defaults: "browser editor terminal email file manager pdf mime",
    startup: "autostart login user services",
    appearance: "theme font icons cursor accent dark light",
    desktop: "application picker ai question clipboard history clear",
    dateTime: "home away timezone locale language regional formats NTP automatic time",
    users: "local accounts login password administrator wheel add remove fingerprints biometric enroll verify",
    privacy: "webcam camera microphone recording screen sharing",
    modified: "changed preferences reset defaults profiles import export",
    system: "system information cpu memory kernel",
    monitors: "resolution scale refresh rate orientation profiles",
    audio: "volume mixer microphone speakers",
    gamepads: "controller joystick gamepad input test buttons sticks drift triggers battery",
    notifications: "do not disturb dnd",
    wallpaper: "background desktop picture photos dynamic daylight landscapes offline cache sync favorites rotation shuffle position monitor",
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
    "desktop.density": "bar density",
    "desktop.workspaceIndicator": "bar pills dots numbers arcade dashes rings applications application icons app icons bars"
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
    if (label !== undefined) entries.push({ terms: normalize(field.label + " " + (help[field.key] || "") + " " + (synonyms[field.key] || "")),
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
  for (let i = 0; i < entries.length; i++) {
    const entry = entries[i];
    if (entry.terms.includes(needle)) matches.push(entry.result);
  }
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
