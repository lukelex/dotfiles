import QtQml
import "plugins"

QtObject {
  id: registry
  default property list<PickerPlugin> plugins
  readonly property var routes: registerPlugins()
  // Aliases and dynamic keywords share one request per registered plugin.
  readonly property var globalPlugins: Array.from(new Set(routes.values())).filter(item => item.globalSearch)
  readonly property var discoveryEntries: Array.from(routes.entries())
    .filter(([key]) => key.endsWith(":"))
    .map(([key, item]) => ({
      terms: [item.name, key, ...item.aliases].map(word => word.toLowerCase()),
      row: {
        name: item.name + "   " + [key, ...item.aliases].join("  ·  "),
        detail: item.description, symbol: item.icon, completion: key + " "
      }
    }))
  property string prefix: ""
  readonly property bool discovering: prefix === ":"
  readonly property var plugin: routes.get(prefix) ?? null
  property var rows: []
  // Publish the query and its synchronous replies together, then replace the
  // snapshot as additional providers finish.
  property var globalResult: ({text: "", rows: []})
  property bool pendingGlobal: false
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
    // Optional keywords (such as installed docsets) never shadow commands.
    for (const item of new Set(index.values())) {
      for (const word of item.keywords) {
        if (/^[a-z][a-z0-9-]*$/.test(word) && !index.has(word + ":"))
          index.set(word + ":", item)
      }
    }
    return index
  }

  function stop() {
    // Invalidate first: even cancellation may synchronously deliver a reply.
    ++revision
    const pending = cancel
    cancel = null
    pendingGlobal = false
    if (pending) {
      try { pending() } catch (_) { console.warn("Picker query cancellation failed") }
    }
  }

  function clear() {
    stop()
    if (globalResult.text) globalResult = {text: "", rows: []}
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
      if (!text || discovering) clear()
      else stop()
      if (text) searchGlobal(text.trim())
      return
    }
    if (!discovering || key !== ":") clear()
    prefix = key
    const query = text.slice(prefix.length).replace(/^\s+/, "")
    if (discovering) {
      message = "No matching plugins"
      const needle = query.trim().toLowerCase()
      rows = discoveryEntries.filter(entry => !needle || entry.terms.some(term => term.includes(needle)))
        .map(entry => entry.row)
      return
    }
    runQuery(query)
    return query
  }

  function searchGlobal(text) {
    const request = revision
    const jobs = []
    let starting = true
    function publish() {
      registry.globalResult = {text, rows: [].concat(...jobs.map(job => job.rows))}
      registry.pendingGlobal = jobs.some(job => !job.done)
    }
    cancel = () => {
      for (const job of jobs) {
        if (!job.done && typeof job.abort === "function") {
          try { job.abort() } catch (_) { console.warn("Picker query cancellation failed") }
        }
      }
    }
    for (const item of globalPlugins) {
      const job = { rows: [], done: false }
      function respond(results, hint, error) {
        if (job.done || request !== registry.revision) return
        job.done = true
        if (!error && Array.isArray(results) && results.every(row => typeof row?.name === "string"))
          job.rows = results.slice(0, 3).map(row => Object.assign({}, row, { provider: item }))
        if (!starting) publish()
      }
      try {
        if (!item.matchesGlobal(text)) continue
        jobs.push(job)
        job.abort = item.query(text, respond, "", () => {})
      } catch (_) {
        respond([])
      }
    }
    starting = false
    publish()
  }

  function runQuery(query, submitted = false) {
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
      let initial = []
      const abort = plugin.query(query, respond, prefix, row => {
        if (typeof row?.name === "string") initial = [row]
      }, submitted)
      // Synchronous plugins replace rows in place, without tearing down
      // delegates or showing a pending state on every keystroke.
      if (!answered && request === revision) {
        cancel = typeof abort === "function" ? abort : null
        message = "Searching…"
        rows = initial
      }
    } catch (_) {
      respond([], "Could not run " + plugin.name, true)
    }
  }
}
