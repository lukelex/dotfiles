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

function batteryDetails(device, power) {
  if (!device?.connected || !device.dbusPath || !power) return {}
  const batteries = power.bluetoothBatteries(device.dbusPath)
  const charging = batteries.length === 1 && batteries[0].state === "charging"
  const details = []
  for (const battery of batteries) {
    const level = battery.percentage
    if (!Number.isFinite(level) || level < 0 || level > 1) continue
    if (batteries.length === 1 && hasBattery(device)) continue
    const title = batteries.length > 1 && battery.name ? battery.name : "Battery"
    details.push(title + " · " + Math.round(level * 100) + "%"
      + (battery.state === "charging" && !charging ? " · Charging" : ""))
  }
  return { charging, details: details.join("\n") }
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
  const roles = []
  // An application can play to a different sink than the system default.
  const players = (audio.playbackApplications || []).filter(app => matchesDevice(app.outputName, outputKinds))
  if (output && output === audio.defaultSink) roles.push("Audio output")
  if (input && input === audio.defaultSource) roles.push("Microphone")
  const applications = Array.from(new Set(players.map(app => app.name))).join(", ")
  const recorders = (audio.recordingApplications || []).filter(app => matchesDevice(app.inputName, inputKinds))
  const recording = recorders.map(app => app.name + (app.muted ? " (muted)" : "")).join(", ")
  return { output, input, label: roles.join(" · "),
    recording: recording ? "Recording · " + recording : "",
    playback: applications ? "Playing · " + applications : "" }
}
