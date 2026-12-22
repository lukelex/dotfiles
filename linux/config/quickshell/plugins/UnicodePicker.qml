import QtQml

PickerPlugin {
  id: characters
  name: "Unicode characters"
  keyword: "unicode"
  description: "Copy a character by name or codepoint"
  icon: "keyboard"
  required property var lookup
  signal copyRequested(string text)
  query: (text, respond) => {
    if (text.length > 160) return respond([], "Character query too long", true)
    return characters.lookup.request(text, rows => {
      if (!Array.isArray(rows)) return respond([], "Unicode lookup failed", true)
      respond(rows, "No matching characters. Try right arrow or U+2192")
    })
  }
  activate: row => characters.copyRequested(row.glyph)
}
