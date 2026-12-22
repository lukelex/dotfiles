function policies(text) {
  try {
    const parsed = JSON.parse(text)
    if (parsed && typeof parsed === "object" && !Array.isArray(parsed)) return parsed
  } catch (_) {}
  return {}
}

function owns(address, name) {
  if (!/^([0-9a-f]{2}:){5}[0-9a-f]{2}$/i.test(address)) return false
  const [prefix, id] = name.split(".")
  return ["bluez_output", "bluez_sink"].includes(prefix)
    && id?.replace(/_/g, ":").toUpperCase() === address.toUpperCase()
}

// BlueZ and PipeWire may report the same departure in either order. Keep
// a short handoff window only when the old sink has actually disappeared.
function changed(previous, selected, now) {
  if (!selected || previous.current === selected) return previous
  const address = previous.current.split(".")[1]?.replace(/_/g, ":")
  if (address && owns(address, previous.current) && owns(address, selected))
    return Object.assign({}, previous, { current: selected })
  return { current: selected, before: previous.current, earlier: previous.before, at: now }
}

function plan(policy, address, history, sinks, now) {
  if (!policy || !address) return null
  let prior = history.before
  if (!owns(address, history.current)) {
    if (now - history.at > 2500 || !owns(address, prior) || sinks.includes(prior)) return null
    prior = history.earlier
  }
  if (policy.action === "pause" || policy.action === "mute") return { action: policy.action }
  const name = policy.action === "previous" ? prior : policy.action === "output" ? policy.name : ""
  if (!name || owns(address, name) || sinks.filter(sink => sink === name).length !== 1) return null
  return { action: "output", name }
}
