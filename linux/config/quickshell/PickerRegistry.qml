import QtQml
import "plugins"

QtObject {
  id: registry
  default property list<PickerPlugin> plugins
  readonly property var routes: registerPlugins()
  property string prefix: ""
  readonly property bool discovering: prefix === ":"
  readonly property var plugin: routes.get(prefix) ?? null
  property var rows: []
  property string message: ""
  property bool failed: false
  property int revision: 0
  property var cancel: null

  function registerPlugins() {
    const index = new Map()
    for (const item of plugins) {
      const keys = [item.keyword + ":", ...item.aliases]
      if (!/^[a-z][a-z0-9-]*$/.test(item.keyword)
          || keys.slice(1).some(key => !/^[^a-zA-Z0-9:\s]$/.test(key))
          || new Set(keys).size !== keys.length || keys.some(key => index.has(key))) {
        console.warn("Invalid or duplicate picker prefix for " + item.name)
        continue
      }
      for (const key of keys) index.set(key, item)
    }
    return index
  }

  function stop() {
    // Invalidate first: even cancellation may synchronously deliver a reply.
    ++revision
    const pending = cancel
    cancel = null
    if (pending) {
      try { pending() } catch (_) { console.warn("Picker query cancellation failed") }
    }
  }

  function clear() {
    if (!prefix) return
    stop()
    prefix = ""
    message = ""
    failed = false
    rows = []
  }

  // Once selected, the plugin owns the entire field, even when it is empty.
  // Return replacement text to consume the prefix and its separator.
  function update(input) {
    const text = input.replace(/^\s+/, "")
    if (plugin) {
      runQuery(text)
      if (input && !text) return ""
      return
    }
    const key = text.match(/^[a-z][a-z0-9-]*:/i)?.[0].toLowerCase() ?? text.charAt(0)
    if (key !== ":" && !routes.has(key)) {
      clear()
      return
    }
    prefix = key
    const query = text.slice(prefix.length).replace(/^\s+/, "")
    if (discovering) {
      message = "No matching plugins"
      rows = Array.from(new Set(routes.values()))
        .filter(item => [item.name, item.keyword, ...item.aliases]
          .some(word => word.toLowerCase().includes(query.trim().toLowerCase())))
        .map(item => ({
          name: item.name + "   " + [item.keyword + ":", ...item.aliases].join("  ·  "),
          detail: item.description, symbol: item.icon, completion: item.keyword + ": "
        }))
      return
    }
    runQuery(query)
    return query
  }

  function runQuery(query) {
    stop()
    failed = false
    const request = revision
    let answered = false
    function respond(results, hint = "No results", error = false) {
      if (answered || request !== registry.revision) return
      answered = true
      registry.cancel = null
      const valid = Array.isArray(results) && results.every(row => typeof row?.name === "string")
      registry.message = valid ? hint : "Invalid plugin results"
      registry.failed = error || !valid
      registry.rows = valid ? results : []
    }
    try {
      const abort = plugin.query(query, respond)
      // Synchronous plugins replace rows in place, without tearing down
      // delegates or showing a pending state on every keystroke.
      if (!answered && request === revision) {
        cancel = typeof abort === "function" ? abort : null
        message = "Searching…"
        rows = []
      }
    } catch (_) {
      respond([], "Could not run " + plugin.name, true)
    }
  }
}
