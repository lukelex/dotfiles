import QtQml

PickerPlugin {
  id: zones
  name: "Time zones"
  keyword: "tz"
  globalSearch: true
  matchesGlobal: text => /^\d{1,2}(?::\d{2}\s*(?:am|pm)?|\s*(?:am|pm))\s+\S/i.test(text)
  description: "Check a city’s time or convert between zones"
  icon: "clock"
  required property var lookup
  signal copyRequested(string text)
  query: (text, respond) => {
    if (!text.trim()) return respond([], "Try Tokyo, 3pm London or 14:00 UTC to New York")
    if (text.length > 160) return respond([], "Time zone query too long", true)
    return zones.lookup.request(text, result => {
      if (!result?.rows) respond([], result?.error || "Time zone lookup failed", true)
      else respond(result.rows, "No matching time zones")
    })
  }
  activate: row => zones.copyRequested(row.name)
}
