.pragma library

function clockTime(text, now) {
  const match = text.match(/^(?:(tomorrow|today)\s+)?(?:at\s+)?(\d{1,2})(?::(\d\d))?\s*(am|pm)?\s+(.+)$/i)
  if (!match || !(match[3] || match[4])) return null
  let hour = Number(match[2])
  const minute = Number(match[3] || 0)
  if (hour > 23 || minute > 59 || (match[4] && (hour < 1 || hour > 12))) return null
  if (match[4]) hour = hour % 12 + (match[4].toLowerCase() === "pm" ? 12 : 0)
  const day = (match[1] || "").toLowerCase()
  const date = new Date(now)
  if (day === "tomorrow") date.setDate(date.getDate() + 1)
  date.setHours(hour, minute, 0, 0)
  if (date.getTime() <= now && !day) date.setDate(date.getDate() + 1)
  if (date.getHours() !== hour || date.getMinutes() !== minute || date.getTime() <= now)
    return { error: "Choose a future local time" }
  return { due: date.getTime(), label: match[5].trim() }
}

function parse(input, reminder, now) {
  let rest = input.trim()
  if (rest.length > 280) return { error: "Use at most 280 characters" }
  if (reminder) {
    const absolute = clockTime(rest, now)
    if (absolute) return absolute
    rest = rest.replace(/^in\s+/i, "")
  }
  const seconds = { d: 86400, h: 3600, m: 60, s: 1 }
  const parts = []
  let duration = 0
  while (rest) {
    const part = rest.match(/^(\d+)\s*(days?|hours?|minutes?|mins?|seconds?|secs?|[dhms])(?=\s|\d|$)/i)
    if (!part) break
    const unit = part[2][0].toLowerCase()
    duration += Number(part[1]) * seconds[unit]
    parts.push(Number(part[1]) + unit)
    rest = rest.slice(part[0].length).trim()
  }
  if (!duration || (reminder && !rest)) return null
  if (duration > 365 * 86400) return { error: "Use a duration of at most 365 days" }
  return { delay: duration * 1000, duration: parts.join(" "), label: rest }
}

function timerLabel(label, durationMs) {
  if (!durationMs) return label
  let seconds = Math.round(durationMs / 1000)
  const parts = []
  for (const [unit, size] of [["day", 86400], ["hour", 3600], ["minute", 60], ["second", 1]]) {
    const count = Math.floor(seconds / size)
    if (count) parts.push(count + " " + unit + (count === 1 ? "" : "s"))
    seconds %= size
  }
  const duration = parts.join(" ")
  return label ? label + " (" + duration + ")" : duration
}

function remaining(due, now) {
  const seconds = Math.max(0, Math.ceil((due - now) / 1000))
  const pad = number => String(number).padStart(2, "0")
  const hours = Math.floor(seconds / 3600)
  return (hours ? hours + ":" : "") + pad(Math.floor(seconds / 60) % 60) + ":" + pad(seconds % 60)
}

function when(due) {
  const date = new Date(due)
  const pad = number => String(number).padStart(2, "0")
  return date.getFullYear() + "-" + pad(date.getMonth() + 1) + "-" + pad(date.getDate())
    + " " + pad(date.getHours()) + ":" + pad(date.getMinutes()) + ":" + pad(date.getSeconds())
}
