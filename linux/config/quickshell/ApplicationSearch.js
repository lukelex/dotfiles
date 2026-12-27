.pragma library

var historyLimit = 200

// Keep only local desktop IDs and counts. Most recent wins a frequency tie.
function readHistory(text) {
  let rows
  try { rows = JSON.parse(text) } catch (_) { return [] }
  if (!Array.isArray(rows)) return []
  const seen = new Set()
  return rows.filter(row => {
    if (!row || typeof row.id !== "string" || !row.id || seen.has(row.id)
        || !Number.isSafeInteger(row.count) || row.count < 1) return false
    seen.add(row.id)
    return true
  }).slice(0, historyLimit)
}

function record(history, id) {
  const count = (history.find(row => row.id === id)?.count ?? 0) + 1
  return [{ id, count }, ...history.filter(row => row.id !== id)].slice(0, historyLimit)
}

// Snapshot display data, never native objects: a desktop rescan can destroy
// entries and actions while the picker is open. Resolve IDs again on launch.
function catalog(entries, history) {
  const usage = new Map(history.map((row, i) => [row.id, row.count * (historyLimit + 1) - i]))
  const apps = []
  for (const entry of entries) {
    if (entry.noDisplay || !entry.name || !entry.command.length) continue
    const name = entry.name
    const detail = [entry.genericName, entry.comment, entry.id].find(s => s && s !== name)
    apps.push({
      id: entry.id, name, detail: detail || "", icon: entry.icon,
      usage: usage.get(entry.id) || 0,
      title: name.toLowerCase(),
      aliases: [entry.id, entry.genericName, ...entry.keywords].join(" ").toLowerCase(),
      actions: Array.from(entry.actions).filter(a => a.name && a.command.length).map(a => ({
        id: entry.id, action: a.id, name: a.name, detail: name, icon: a.icon || entry.icon
      }))
    })
  }
  return apps.sort((a, b) => b.usage - a.usage || a.name.localeCompare(b.name) || a.id.localeCompare(b.id))
}

function score(title, aliases, word, chars) {
  if (title === word) return 100
  const start = title.indexOf(word)
  if (start === 0) return 85
  if (start > 0) return /[\s._-]/.test(title[start - 1]) ? 75 : 65
  if (aliases.includes(word)) return 50
  if (word.length < 2 || word.length > title.length) return 0
  // Ordered subsequence. Favor short gaps and a match at the start.
  let next = 0
  let gaps = 0
  for (let k = 0; k < chars.length; k++) {
    const c = chars[k]
    const i = title.indexOf(c, next)
    if (i < 0) return 0
    gaps += i - next
    next = i + c.length
  }
  return Math.max(1, 40 - gaps)
}

function results(apps, query) {
  const words = query.trim().toLowerCase().split(/\s+/)
  // The catalog is already sorted by usage.
  if (!words[0]) return apps.slice(0, 6).filter(app => app.usage > 0)
  // Split into Unicode code points once per query.
  const characters = words.map(word => Array.from(word))
  const tiers = new Map()
  for (let index = 0; index < apps.length; index++) {
    const app = apps[index]
    let total = 0
    for (let j = 0; j < words.length; j++) {
      const rank = score(app.title, app.aliases, words[j], characters[j])
      if (!rank) { total = 0; break }
      total += rank
    }
    if (!total) continue
    const tier = tiers.get(total)
    if (tier) tier.push(app)
    else tiers.set(total, [app])
  }
  // Sort only distinct scores. Each tier is already in catalog order.
  const scores = Array.from(tiers.keys()).sort((a, b) => b - a)
  return [].concat(...scores.map(score => tiers.get(score)))
}
