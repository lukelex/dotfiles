import QtQml

PickerPlugin {
  id: web
  name: "Web search"
  keyword: "web"
  description: "Search DuckDuckGo in your default browser"
  icon: "globe"
  signal openRequested(string url)
  query: (text, respond) => {
    if (!text.trim()) return respond([], "What would you like to search for?")
    respond([{ name: text.trim(), detail: "Search DuckDuckGo", symbol: web.icon }])
  }
  activate: row => web.openRequested("https://duckduckgo.com/?q=" + encodeURIComponent(row.name))
}
