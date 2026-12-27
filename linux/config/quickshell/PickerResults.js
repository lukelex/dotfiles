.pragma library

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
