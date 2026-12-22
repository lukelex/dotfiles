pragma ComponentBehavior: Bound
import QtQml

PickerPlugin {
  id: clips
  name: "Clipboard history"
  keyword: "clip"
  icon: "copy"
  description: "Restore text, images and copied files"
  required property var service
  required property bool active
  property var snapshot: null
  property var pending: null
  property int request: 0
  onActiveChanged: if (!active) invalidate()
  function invalidate() {
    snapshot = null
    pending = null
    request = 0
  }
  function filter(text, respond) {
    const words = text.toLowerCase().trim().split(/\s+/)
    respond(snapshot.filter(row => words.every(word => row.search.includes(word))),
      snapshot.length ? "No matching clipboard entries" : "Clipboard history is empty")
  }
  query: (text, respond) => {
    if (clips.snapshot) return clips.filter(text, respond)
    if (!clips.request) clips.request = clips.service.list()
    if (!clips.request) return respond([], "Clipboard history unavailable", true)
    clips.pending = { text, respond }
    return () => { clips.pending = null }
  }
  activate: row => clips.service.change("restore", row.key)
  Connections {
    target: clips.service
    function onListed(id, rows) {
      if (!clips.request || id !== clips.request) return
      const query = clips.pending
      clips.invalidate()
      if (!query) return
      if (!Array.isArray(rows)) return query.respond([], "Clipboard history unavailable", true)
      for (const row of rows)
        row.search = [row.name, row.kind, row.detail, row.terms].join(" ").toLowerCase()
      clips.snapshot = rows
      clips.filter(query.text, query.respond)
    }
  }
}
