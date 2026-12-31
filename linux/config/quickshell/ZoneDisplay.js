function place(zone, detail) {
  const city = zone.split("/").pop().replace(/_/g, " ")
  return detail?.country && city !== detail.country ? city + ", " + detail.country : city
}

function normalize(text) {
  return text.normalize("NFD").replace(/[\u0300-\u036f]/g, "").toLowerCase().replace(/[\s_,/]+/g, "")
}

function matches(zones, details, query) {
  const term = normalize(query)
  if (!term) return zones
  const first = [], rest = []
  for (const zone of zones) {
    const label = normalize(place(zone, details[zone]))
    if (label.startsWith(term)) first.push(zone)
    else if (label.includes(term) || normalize(zone).includes(term)) rest.push(zone)
  }
  return first.concat(rest)
}

function preferredFirst(zones, preferred) {
  const first = preferred.filter((zone, i) => zone && preferred.indexOf(zone) === i && zones.includes(zone))
  return first.concat(zones.filter(zone => !first.includes(zone)))
}

function offsetAt(detail, stamp) {
  const changes = detail?.offsets
  if (!changes?.length || stamp > changes[0][0] + 366 * 86400) return null
  for (let i = changes.length - 1; i >= 0; --i)
    if (stamp >= changes[i][0]) return changes[i][1]
  return null
}

function clock(detail, current, date, twelve) {
  const stamp = Math.floor(date.getTime() / 1000)
  const offset = offsetAt(detail, stamp)
  if (offset === null) return null
  const local = offsetAt(current, stamp)
  const wall = new Date((stamp + offset) * 1000)
  const hour = wall.getUTCHours()
  const pad = n => String(n).padStart(2, "0")
  const days = local === null ? 0 : Math.floor((stamp + offset) / 86400) - Math.floor((stamp + local) / 86400)
  const mins = Math.abs(offset) / 60
  return {
    time: (twelve ? hour % 12 || 12 : pad(hour)) + ":" + pad(wall.getUTCMinutes())
      + (twelve ? (hour < 12 ? " AM" : " PM") : ""),
    offset: "UTC" + (offset === 0 ? "" : (offset < 0 ? "−" : "+") + Math.floor(mins / 60)
      + (mins % 60 ? ":" + pad(mins % 60) : "")),
    day: days === 1 ? "Tomorrow" : days === -1 ? "Yesterday" : days ? (days > 0 ? "+" : "") + days + " days" : ""
  }
}
