import QtQml
import Quickshell
import "plugins"

PickerPlugin {
  id: tool
  property BackendAction localJob: null
  readonly property PickerLookup lookup: PickerLookup {
    localJob: tool.localJob
    mode: tool.keyword
    helper: Quickshell.shellPath("scripts/picker-tools.py")
  }
  property string providerName: ""
  query: (text, respond, prefix, preview, submitted) => {
    if (!text.trim()) return respond([], tool.description)
    if (text.length > (tool.keyword === "base64" ? 16384 : tool.keyword === "define" ? 100 : 1024))
      return respond([], "Input too long", true)
    if (tool.providerName && !submitted)
      return respond([{name: text, detail: "Enter to send to " + tool.providerName,
        symbol: tool.icon, submitQuery: text}])
    return tool.lookup.request(text, result => {
      if (!result?.rows) respond([], result?.error || "Lookup unavailable", true)
      else respond(result.rows, "No matches found")
    })
  }
  activate: row => {
    if (row.url) Qt.openUrlExternally(row.url)
    else Quickshell.clipboardText = row.name
  }
}
