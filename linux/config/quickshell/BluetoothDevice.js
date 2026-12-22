function observeLevels(previous, readings, now) {
  const next = new Map()
  for (const part of readings) {
    const old = previous?.get(part.key)
    next.set(part.key, old && old.level === part.level && old.charging === part.charging
      ? old : { level: part.level, charging: part.charging, since: now })
  }
  return next
}

function withAge(readings, observations, now) {
  return readings.map(part => {
    const observed = observations?.get(part.key)
    if (!observed) return part
    const minutes = Math.max(0, Math.floor((now - observed.since) / 60000))
    return Object.assign({}, part, { stale: minutes >= 60,
      age: minutes < 1 ? "Just observed" : "Unchanged for " + (minutes < 60 ? minutes + " min" : Math.floor(minutes / 60) + " h") })
  })
}

function batteryHistory(readings) {
  return readings.filter(part => part.age).map(part => (part.label || "Battery") + " · " + part.age
    + (part.stale ? " · May be outdated" : "")).join("\n")
}

function connectionFailure(error) {
  if (!error) return { message: "", repair: false }
  if (/authenticationfailed|authenticationrejected|authentication failed|pin or key missing|link[_ -]key|key-missing/i.test(error))
    return { message: "Authentication failed. If retrying fails, forget the device in Settings and pair it again.", repair: true }
  if (/timeout|timed out|no[_ -]?reply|page-timeout/i.test(error))
    return { message: "The device didn’t respond. Move it closer and retry.", repair: false }
  if (/notready|rfkill|hardware blocked|adapter.*off/i.test(error))
    return { message: "Bluetooth isn’t ready. Check the adapter and airplane mode.", repair: false }
  if (/org\.bluez\.error\.(failed|notavailable)|host is down|unreachable|connection refused|profile-unavailable/i.test(error))
    return { message: "Couldn’t connect. Check that the device is on, nearby and available.", repair: false }
  return { message: error, repair: false }
}

function icon(device) {
  return ({
    "audio-headset": "headphones", "audio-headphones": "headphones",
    "audio-card": "speaker", "audio-speakers": "speaker", "input-keyboard": "keyboard",
    "input-mouse": "mouse", phone: "smartphone", computer: "laptop", "input-tablet": "tablet"
  })[device?.icon] || "bluetooth"
}

function hasBattery(device) {
  return !!device?.batteryAvailable && Number.isFinite(device.battery)
    && device.battery >= 0 && device.battery <= 1
}

function audioPart(name) {
  const label = name.toLowerCase().replace(/[_-]/g, " ")
  if (/\bcase\b/.test(label)) return "Case"
  if (/\b(left|l)\b/.test(label)) return "L"
  if (/\b(right|r)\b/.test(label)) return "R"
  return ""
}

function componentIcon(part) {
  if (part.side === "Case") return "charging-case"
  if (part.side === "L" || part.side === "R") return "earbud"
  const label = part.label.toLowerCase().replace(/[_-]/g, " ")
  for (const name of ["keyboard", "mouse", "speaker", "tablet", "camera", "headset", "headphones"])
    if (new RegExp("\\b" + name + "\\b").test(label)) return name
  if (/\b(mic|microphone)\b/.test(label)) return "mic"
  return "battery"
}

function batteries(device, power, threshold) {
  if (!device?.connected) return []
  const path = device.dbusPath
  const sources = power && path ? power.bluetoothBatteries(path) : []
  const children = sources.filter(source => source.path !== path)
  // Prefer child measurements over a parent's summary. A missing earbud
  // must never inherit the overall level or change the other earbud's side.
  const candidates = children.length ? children : sources
  const audio = ["audio-headset", "audio-headphones", "audio-card"].includes(device.icon)
    || candidates.some(source => /\b(earbuds?|earphones?)\b/i.test(source.name || ""))
  const parts = candidates.map(source => {
    const suffix = source.path === path ? "" : source.path.slice(path.length + 1)
    const name = source.name?.trim() || ""
    const side = audio ? audioPart(suffix) || audioPart(name) : ""
    const label = !name || name === device.name || candidates.some(other =>
      other !== source && other.name === source.name) ? suffix || name || "Battery" : name
    const key = suffix && !candidates.some(other => other !== source && other.path === source.path)
      ? source.path : source.path + ":" + name
    return { key, label, side, level: source.percentage, charging: source.state === "charging" }
  }).filter(part => Number.isFinite(part.level) && part.level >= 0 && part.level <= 1)

  const component = children.length > 0 || sources.length > 1 || parts.some(part => part.side)
  if (!component || !parts.length) {
    const level = hasBattery(device) ? device.battery : parts[0]?.level
    if (level === undefined) return []
    return [{ key: "aggregate", label: "", level, low: level <= threshold,
      charging: !component && sources[0]?.state === "charging" }]
  }
  const order = ["L", "R", "Case"]
  for (const part of parts) {
    if (part.side && parts.filter(other => other.side === part.side).length === 1)
      part.label = part.side
    part.low = part.level <= threshold
  }
  const rank = part => part.side ? order.indexOf(part.side) : order.length
  return parts.sort((a, b) => rank(a) - rank(b) || a.label.localeCompare(b.label))
}

// Input is alphabetical. Preserve ties and append arrivals after interaction.
function ordered(devices, routes, recent) {
  return devices.map(device => {
    const route = routes(device)
    const index = recent.indexOf(device.dbusPath)
    const priority = device.connected
      ? (route.playback || route.recording ? 0 : route.label ? 1 : 2)
      : (index < 0 ? recent.length : index)
    return { device, priority }
  }).sort((a, b) => a.priority - b.priority).map(row => row.device)
}

// Both PulseAudio and PipeWire expose BlueZ node names with an address.
// Never guess from a display name or choose between multiple profiles.
function routes(device, audio, connected) {
  const address = device?.address?.toUpperCase()
  if (!device?.connected || !audio || !/^([0-9A-F]{2}:){5}[0-9A-F]{2}$/.test(address)
      || connected.filter(other => other.address?.toUpperCase() === address).length !== 1)
    return {}
  function matchesDevice(name, kinds) {
    const [kind, id] = name.split(".")
    return kinds.includes(kind) && id?.replace(/_/g, ":").toUpperCase() === address
  }
  function find(nodes, kinds, selected) {
    const matches = nodes.filter(node => matchesDevice(node.name, kinds))
    return matches.find(node => node.name === selected)?.name
      || (matches.length === 1 ? matches[0].name : "")
  }
  const outputKinds = ["bluez_output", "bluez_sink"]
  const output = find(audio.outputs, outputKinds, audio.defaultSink)
  const inputKinds = ["bluez_input", "bluez_source"]
  const input = find(audio.inputs, inputKinds, audio.defaultSource)
  function nodeFor(name) {
    if (!name) return null
    const matches = (audio.bluetoothNodes || []).filter(node => node.name === name && node.ready)
    return matches.length === 1 ? matches[0] : null
  }
  const sink = nodeFor(output)
  const source = nodeFor(input)
  const quality = soundInfo(sink?.properties || source?.properties)
  const builtIn = quality.call && input && input === audio.defaultSource
    ? audio.inputs.filter(node => node.internalMic) : []
  const roles = []
  // An application can play to a different sink than the system default.
  const players = (audio.playbackApplications || []).filter(app => matchesDevice(app.outputName, outputKinds))
  if (output && output === audio.defaultSink) roles.push("Audio output")
  if (input && input === audio.defaultSource) roles.push("Microphone")
  const applications = Array.from(new Set(players.map(app => app.name))).join(", ")
  const recorders = (audio.recordingApplications || []).filter(app => matchesDevice(app.inputName, inputKinds))
  const recording = recorders.map(app => app.name + (app.muted ? " (muted)" : "")).join(", ")
  return { output, input, sink, source, quality: quality.text,
    internalMic: builtIn.length === 1 ? builtIn[0].name : "",
    label: roles.join(" · "),
    recording: recording ? "Recording · " + recording : "",
    playback: applications ? "Playing · " + applications : "" }
}
function soundInfo(properties) {
  const profile = properties?.["api.bluez5.profile"] || properties?.["bluetooth.protocol"] || ""
  const codec = properties?.["api.bluez5.codec"] || properties?.["bluetooth.codec"] || ""
  const call = /^(hsp|hfp|headset|handsfree)([-_]|$)/i.test(profile)
  const mode = call ? "Call mode" : /^a2dp/i.test(profile) ? "Media · A2DP" : profile
  const format = /^msbc$/i.test(codec) ? "mSBC" : String(codec).toUpperCase()
  return { call, text: [mode, format].filter(Boolean).join(" · ") }
}
