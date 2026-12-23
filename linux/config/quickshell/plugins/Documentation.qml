import QtQml

PickerPlugin {
  id: docs
  name: "Zeal documentation"
  keyword: "zeal"
  description: "Search offline documentation in Zeal"
  icon: "info"
  required property var lookup
  property var docsets: []
  readonly property bool aliasJs: docsets.includes("javascript") && !docsets.includes("js")
  keywords: aliasJs ? [...docsets, "js"] : docsets
  signal searchRequested(string argument)

  query: (text, respond, prefix, preview) => {
    const term = text.trim()
    const scope = prefix === "zeal:" ? "" : prefix === "js:" && docs.aliasJs ? "javascript:" : prefix
    if (!term) return respond([], scope ? "Search " + scope.slice(0, -1) + " documentation" : "Search all Zeal docsets")
    function row(name) {
      return { name, detail: "Search Zeal · " + (scope.slice(0, -1) || "All docsets"),
        symbol: docs.icon, completion: name, search: scope + name }
    }
    const search = row(term)
    if (!scope) return respond([search])
    preview(search)
    return docs.lookup.request([scope.slice(0, -1), term], names => {
      const suggestions = Array.isArray(names) ? names.filter(name => typeof name === "string" && name !== term) : []
      respond([search, ...suggestions.map(row)])
    })
  }
  activate: row => docs.searchRequested(encodeURIComponent(row.search))
}
