function screenSource(node) {
  const props = node?.properties ?? {}
  if (props["api.v4l2.path"] || props["api.libcamera.path"] || ["libcamera", "v4l2"].includes(props["device.api"]))
    return false
  return [props["media.role"], props["media.category"], props["media.name"], props["node.name"],
    props["node.description"], node?.name, node?.description].some(value =>
      /^(screen|desktop)$|screen[ ._-]?(cast|share|capture)|desktop[ ._-]?capture|^xdpw[ -]/i.test(value || ""))
}

function retained(events, days, now) {
  if (![1, 7, 30].includes(days) || !Array.isArray(events)) return []
  return events.filter(event => event && Number.isFinite(event.time) && event.time <= now
    && event.time > now - days * 86400000 && typeof event.text === "string").slice(0, 100)
}

function changes(previous, active, now) {
  const events = []
  for (const kind of Object.keys(active)) {
    if (!active[kind]) continue
    const before = previous[kind] || []
    const after = active[kind]
    for (const name of after)
      if (!before.includes(name)) events.push({ time: now, text: kind + " detected · " + name.slice(0, 160) })
    for (const name of before)
      if (!after.includes(name)) events.push({ time: now, text: kind + " ended · " + name.slice(0, 160) })
  }
  return events
}
