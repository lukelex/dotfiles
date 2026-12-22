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

// Both PulseAudio and PipeWire expose BlueZ node names with an address.
// Never guess from a display name or choose between multiple profiles.
function routes(device, audio, connected) {
  const address = device?.address?.toUpperCase()
  if (!device?.connected || !audio || !/^([0-9A-F]{2}:){5}[0-9A-F]{2}$/.test(address)
      || connected.filter(other => other.address?.toUpperCase() === address).length !== 1)
    return {}
  function find(nodes, kinds, selected) {
    const matches = nodes.filter(node => {
      const [kind, id] = node.name.split(".")
      return kinds.includes(kind) && id?.replace(/_/g, ":").toUpperCase() === address
    })
    return matches.find(node => node.name === selected)?.name
      || (matches.length === 1 ? matches[0].name : "")
  }
  const output = find(audio.outputs, ["bluez_output", "bluez_sink"], audio.defaultSink)
  const input = find(audio.inputs, ["bluez_input", "bluez_source"], audio.defaultSource)
  const roles = []
  if (output && output === audio.defaultSink) roles.push("Audio output")
  if (input && input === audio.defaultSource) roles.push("Microphone")
  return { output, input, label: roles.join(" · ") }
}
