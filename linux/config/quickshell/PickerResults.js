.pragma library

// Cache normalized text on the plugin's snapshot only as rows are searched.
function filterSnapshot(rows, text, terms, limit = rows.length) {
  const needle = text.trim().toLowerCase()
  if (!needle) return rows.length <= limit ? rows : rows.slice(0, limit)
  const words = needle.split(/\s+/)
  const hits = []
  for (let i = 0; i < rows.length && hits.length < limit; i++) {
    const row = rows[i]
    if (row.search === undefined) row.search = terms(row).toLowerCase()
    let j = 0
    while (j < words.length && row.search.includes(words[j])) j++
    if (j === words.length) hits.push(row)
  }
  return hits
}

// Inputs are already ordered by application score and plugin registration.
// Keep that order within each tier, including when a late reply arrives.
function merge(apps, rows, query) {
  if (!rows.length) return apps
  const needle = query.trim().toLowerCase().replace(/\s+/g, " ")
  const tiers = [[], [], [], [], [], []]
  for (const app of apps)
    tiers[app.title === needle ? 0 : app.title.startsWith(needle) ? 2 : 4].push(app)
  for (const row of rows)
    tiers[row.confidence === "high" ? 1 : row.confidence === "low" ? 5 : 3].push(row)
  return [].concat(...tiers)
}
