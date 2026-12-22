import QtQml

PickerPlugin {
  id: emoji
  name: "Emoji"
  keyword: "emoji"
  description: "Find an emoji and copy it"
  icon: "face-slightly-smiling"
  required property var lookup
  signal copyRequested(string text)
  query: (text, respond) => emoji.lookup.request("", catalog => {
    if (!catalog) return respond([], "Emoji catalog unavailable", true)
    if (text.length > 120) return respond([], "Emoji query too long", true)
    const needle = text.toLowerCase().replace(/[:_]/g, " ").trim()
    const words = needle.split(/\s+/)
    const exact = [], names = [], related = []
    for (const [glyph, name, terms] of catalog) {
      const title = name.toLowerCase()
      const searchable = title + " " + terms
      const matches = glyph === needle || title === needle ? exact
        : title.includes(needle) ? names : words.every(word => searchable.includes(word)) ? related : null
      if (matches && matches.length < 50) matches.push({ name, glyph, detail: "Copy emoji" })
      if (!needle && names.length === 50) break
    }
    respond(exact.concat(names, related).slice(0, 50), "No matching emoji")
  })
  activate: row => emoji.copyRequested(row.glyph)
}
