import QtQml

PickerPlugin {
  id: emoji
  name: "Emoji"
  keyword: "emoji"
  description: "Find an emoji and copy it"
  icon: "face-slightly-smiling"
  required property var lookup
  property var index: null
  signal copyRequested(string text)
  query: (text, respond) => {
    if (text.length > 120) return respond([], "Emoji query too long", true)
    if (emoji.index) return emoji.filter(text, respond)
    return emoji.lookup.request("", catalog => {
      if (!Array.isArray(catalog)) return respond([], "Emoji catalog unavailable", true)
      emoji.index = catalog.map(([glyph, name, terms]) => {
        const title = name.toLowerCase()
        return {glyph, name, title, searchable: title + " " + terms}
      })
      emoji.filter(text, respond)
    })
  }
  function filter(text, respond) {
    const needle = text.toLowerCase().replace(/[:_]/g, " ").trim()
    const words = needle.split(/\s+/)
    const exact = [], names = [], related = []
    const entries = index
    for (let i = 0; i < entries.length; i++) {
      const row = entries[i]
      let matches
      if (row.glyph === needle || row.title === needle) matches = exact
      else if (row.title.includes(needle)) matches = names
      else {
        let j = 0
        while (j < words.length && row.searchable.includes(words[j])) j++
        if (j < words.length) continue
        matches = related
      }
      if (matches.length < 50) matches.push({ name: row.name, glyph: row.glyph, detail: "Copy emoji" })
      if (!needle && names.length === 50) break
    }
    respond(exact.concat(names, related).slice(0, 50), "No matching emoji")
  }
  activate: row => emoji.copyRequested(row.glyph)
}
