import QtQml
import Quickshell
import "plugins"

PickerPlugin {
  id: tool
  readonly property PickerLookup lookup: PickerLookup {
    mode: tool.keyword
    helper: Quickshell.shellPath("scripts/picker-tools.py")
  }
  query: (text, respond) => {
    if (!text.trim()) return respond([], tool.description)
    if (text.length > 1024) return respond([], "Input too long", true)
    return tool.lookup.request(text, result => {
      if (!result?.rows) respond([], result?.error || "Lookup unavailable", true)
      else respond(result.rows, "No matches found")
    })
  }
  activate: row => Qt.openUrlExternally(row.url)
}
