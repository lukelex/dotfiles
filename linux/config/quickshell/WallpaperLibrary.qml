pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io

Scope {
  id: library
  required property string folder
  required property bool browsing
  required property bool applying
  property bool browseOriginal: false
  property bool onBattery: false
  property bool reduceMotion: true
  readonly property bool ambient: !!state.ambientTransitions && !reduceMotion && !onBattery
    && landscapeScenes.includes(scene)
  property bool previewing: false
  property bool dark: true
  property string systemZone: ""
  readonly property string scene: rules.daylight ? resolve(rules.daylight) : ""
  property var weatherService: null
  readonly property var activeWeather: state.dynamicWeather && mode === "daylight" ? weatherService : null
  onActiveWeatherChanged: activeWeather?.refresh()
  readonly property string condition: state.dynamicWeather && weatherService?.available && !weatherService.stale
    ? weatherService.conditionIcon : ""
  readonly property string seasonDate: state.seasonalVariation ? Qt.formatDate(new Date(now), "yyyy-MM-dd") : ""
  readonly property var daylightDisplays: Quickshell.screens.filter(s => s.name && s.width > 0 && s.height > 0
    && !state.layout?.outputs?.[s.name]).map(s => ({
      name: s.name, width: Math.round(s.width * s.devicePixelRatio), height: Math.round(s.height * s.devicePixelRatio)
    }))
  function daylightCommand(time, preview, weather = condition) {
    return ["timeout", "-k", "2", preview ? "15" : "50", studio, "daylight", JSON.stringify({
      time, preview, scheduled: !preview, source: scene, weather, seasonDate, ambient,
      observation: !preview && condition ? [weatherService.updatedAt, weatherService.city] : null,
      humidity: !preview && condition && Number.isFinite(weatherService.humidity) ? weatherService.humidity : null,
      temperatureC: !preview && condition && Number.isFinite(weatherService.temperature)
        ? (weatherService.units === "imperial" ? (weatherService.temperature - 32) / 1.8
          : weatherService.units === "metric" ? weatherService.temperature : null) : null,
      displays: preview ? [] : daylightDisplays
    })]
  }
  readonly property string daylightKey: JSON.stringify([folder, scene, systemZone,
    new Date(now).getTimezoneOffset(), condition, seasonDate, ambient, daylightDisplays])
  onSystemZoneChanged: if (mode === "daylight") Qt.callLater(library.checkRule)
  Process {
    id: daylight
    property string key
    property double requestedAt: 0
    property double nextFrame: 0
    stdout: StdioCollector { id: frame }
    stderr: StdioCollector { id: renderError }
    onExited: (code, status) => {
      if (library.mode !== "daylight" || key !== library.daylightKey || library.suspended
          || library.previewing || library.applying || library.busy) return
      let result
      try { result = JSON.parse(frame.text) } catch (_) { result = null }
      if (code || status || typeof result?.url !== "string" || !result.url.startsWith("file:///")
          || !Number.isFinite(result.next) || result.next <= requestedAt) {
        library.error = renderError.text.trim() || "Could not render daylight wallpaper."
        library.retry("")
        return
      }
      if (Date.now() >= result.next || Date.now() < requestedAt) {
        library.lastRule = ""
        Qt.callLater(library.checkRule)
        return
      }
      nextFrame = result.next
      library.lastRule = key
      library.setDefault(result.url, JSON.stringify(result.native ?? {}))
    }
  }
  signal setDefault(string url, string nativeFrames)
  property var outputs: []
  signal rotate(string folderUrl, string output)
  property var state: ({})
  readonly property var landscapeScenes: state.daylightScenes ?? []
  readonly property var rotationCollections: state.landscapeCollections ?? []
  readonly property int rotationIndex: rotationCollections.findIndex(group => group[0] === state.landscapeCollection)
  readonly property var rotationMembers: rotationCollections[rotationIndex]?.[1] ?? landscapeScenes
  function isLandscapeFavorite(key) { return state.landscapeChoices?.[key] === "favorite" }
  function isLandscapeExcluded(key) { return state.landscapeChoices?.[key] === "exclude" }
  property string error: ""
  property string progress: ""
  property bool reload: false
  readonly property bool busy: job.running
  readonly property bool cached: !!state.enabled && !!state.url
  readonly property bool offline: cached && !browseOriginal
  function original(url) {
    const prefix = state.mirror + "/"
    return url?.startsWith(prefix) ? state.source + "/" + url.slice(prefix.length) : url
  }
  readonly property var albums: {
    const result = {}
    for (const name of Object.keys(state.albums ?? {}))
      result[name] = state.albums[name].map(url => resolve(url))
    return result
  }
  function resolve(url) {
    const from = (offline ? state.source : state.mirror) + "/"
    const to = (offline ? state.mirror : state.source) + "/"
    return url?.startsWith(from) ? to + url.slice(from.length) : url
  }
  readonly property var favorites: (state.favorites ?? []).map(url => resolve(url))
  readonly property var excluded: (state.excluded ?? []).map(url => resolve(url))
  readonly property var recent: (state.recent ?? []).map(url => resolve(url))
  readonly property string studio: Quickshell.shellPath("backend/target/release/qs-wallpaper")

  signal daylightSaved()
  Component.onCompleted: if (!folder) Qt.callLater(library.refresh)
  function refresh() {
    if (busy) reload = true
    else run(browsing ? "status" : "policy")
  }
  function run(action, value = "") {
    if (busy) return
    error = ""
    progress = action === "sync" ? "Synchronizing…" : ""
    job.sourceFolder = folder
    job.action = action
    job.command = ["timeout", "-k", "5", action === "sync" ? "180" : "15",
      studio, action, folder, String(value), "--summary"]
    job.running = true
  }
  onFolderChanged: {
    resetCatalog()
    lastRule = ""
    state = {}
    deadlines = {}
    Qt.callLater(library.refresh)
  }
  onBrowsingChanged: {
    if (browsing) Qt.callLater(library.refresh)
    else { wanted = []; resetCatalog() }
  }
  Process {
    id: job
    property string sourceFolder
    property string action
    stdout: SplitParser {
      onRead: line => {
        if (job.sourceFolder !== library.folder) return
        try {
          const data = JSON.parse(line)
          if (data.progress) library.progress = "Synchronized " + data.progress + " images…"
          else {
            library.state = data
            if (job.action === "applyDaylight" && data.mode === "daylight") library.daylightSaved()
            if (library.browsing && (["sync", "enabled", "clear", "addFolder", "removeFolder"].includes(job.action)
                || (job.action === "status" && !library.records.length)))
              library.scan()
          }
        } catch (_) {
          library.error = "Invalid wallpaper status."
        }
      }
    }
    stderr: StdioCollector { id: errors }
    onExited: (code, status) => {
      library.progress = ""
      if (job.sourceFolder === library.folder && (code || status))
        library.error = errors.text.trim() || "Wallpaper operation timed out. Check the folder and try again."
      if (library.reload) {
        library.reload = false
        Qt.callLater(library.refresh)
      }
      if (job.action === "advanceDaylight" && (code || status
          || (library.state.daylightDate ?? "") < Qt.formatDate(new Date(), "yyyy-MM-dd"))) {
        library.retryAfter = Date.now() + 60000
      } else if (library.mode !== "shuffle" && !code && !status) Qt.callLater(library.checkRule)
    }
  }
  property var records: []
  property var thumbnails: ({})
  property var sizes: ({})
  property var measuring: []
  property var wanted: []
  property int generation: 0
  property string scanError: ""
  readonly property bool scanning: indexer.running || rescan
  property bool rescan: false
  function resetCatalog() {
    ++generation
    records = []
    thumbnails = {}
    sizes = {}
    scanError = ""
    rescan = false
  }
  function scan() {
    resetCatalog()
    batch.restart()
    if (!folder || !browsing) return
    if (indexer.running) { rescan = true; return }
    indexer.token = generation
    indexer.command = ["timeout", "30", studio, "browse", folder, offline ? "offline" : "source"]
    indexer.running = true
  }
  onBrowseOriginalChanged: scan()
  Process {
    id: indexer
    property int token
    stdout: StdioCollector { id: listing }
    stderr: StdioCollector { id: scanErrors }
    onExited: (code, status) => {
      if (token === library.generation) {
        if (code || status) library.scanError = scanErrors.text.trim() || "Could not read wallpaper folder."
        else {
          try {
            const result = JSON.parse(listing.text)
            library.records = result.rows
            library.scanError = result.error ?? ""
          }
          catch (_) { library.scanError = "Could not read wallpaper list." }
        }
      }
      if (library.rescan) Qt.callLater(library.scan)
    }
  }
  function measure(urls) {
    measuring = urls
    Qt.callLater(library.nextMeasurements)
  }
  function nextMeasurements() {
    if (!browsing || reader.running) return
    const urls = measuring.filter(url => !sizes[url]).slice(0, 48)
    if (!urls.length) return
    reader.token = generation
    reader.urls = urls
    reader.command = ["timeout", "25", studio, "dimensions", ...urls]
    reader.running = true
  }
  Process {
    id: reader
    property int token
    property var urls
    stdout: StdioCollector { id: measurements }
    onExited: (code, status) => {
      if (token === library.generation) {
        const result = Object.assign({}, library.sizes)
        let data = {}
        try { data = JSON.parse(measurements.text) }
        catch (_) { library.scanError = "Unable to read some image sizes. Refresh to retry." }
        for (const url of urls) result[url] = data[url] ?? [0, 0]
        library.sizes = result
      }
      Qt.callLater(library.nextMeasurements)
    }
  }
  function requestThumbnails(urls) {
    wanted = urls
    batch.restart()
  }
  Timer {
    id: batch
    interval: 90
    onTriggered: {
      if (!library.browsing || renderer.running) return
      const urls = library.wanted.filter(url => !library.thumbnails[url]).slice(0, 8)
      if (!urls.length) return
      renderer.token = library.generation
      renderer.urls = urls
      renderer.command = ["timeout", "45", library.studio, "thumbnails", library.folder, ...urls]
      renderer.running = true
    }
  }
  Process {
    id: renderer
    property int token
    property var urls: []
    stdout: SplitParser {
      onRead: line => {
        if (renderer.token !== library.generation) return
        try {
          const row = JSON.parse(line)
          library.thumbnails = Object.assign({}, library.thumbnails, { [row.source]: row })
        } catch (_) { library.scanError = "Could not read thumbnail metadata." }
      }
    }
    onExited: {
      if (token === library.generation) {
        const missing = urls.filter(url => !library.thumbnails[url])
        if (missing.length) {
          const result = Object.assign({}, library.thumbnails)
          for (const url of missing) result[url] = {url: "", size: ""}
          library.thumbnails = result
        }
      }
      batch.restart()
    }
  }

  readonly property string mode: state.mode ?? "shuffle"
  readonly property var rules: state.rules ?? ({})
  readonly property var times: Object.keys(rules).filter(key => key.includes(":")).sort()
  readonly property string clock: Qt.formatTime(new Date(now), "HH:mm")
  readonly property string currentRule: mode === "appearance" ? (dark ? "dark" : "light")
    : times.filter(key => key <= clock).pop() ?? times[times.length - 1] ?? ""
  readonly property string nextTime: times.find(key => key > clock) ?? times[0] ?? ""
  property string lastRule: ""
  property double retryAfter: 0
  function checkRule() {
    if (mode === "shuffle") { lastRule = ""; return }
    now = Date.now()
    if (suspended || previewing || busy || applying || now < retryAfter) return
    if (mode === "daylight") {
      if (state.midnightRotation && (state.daylightDate ?? "") < Qt.formatDate(new Date(now), "yyyy-MM-dd")) {
        if (!daylight.running) {
          const weather = state.landscapeShuffle && state.landscapeWeather ? weatherService : null
          const fresh = weather?.available && !weather.stale && weather.updatedAt * 1000 <= now
            && now - weather.updatedAt * 1000 < 1200000
          run("advanceDaylight", fresh ? weather.conditionIcon : "")
        }
        return
      }
      if (!daylight.running && (lastRule !== daylightKey || now >= daylight.nextFrame || now < daylight.requestedAt)) {
        daylight.key = daylightKey
        daylight.requestedAt = now
        daylight.command = daylightCommand(now, false)
        daylight.running = true
      }
      return
    }
    const url = rules[currentRule]
    if (!url) return
    const key = JSON.stringify([mode, currentRule, url])
    if (lastRule === key) return
    lastRule = key
    const prefix = state.source + "/"
    setDefault(cached && url.startsWith(prefix) ? state.mirror + "/" + url.slice(prefix.length) : url, "")
  }
  onModeChanged: { lastRule = ""; retryAfter = 0 }
  onDarkChanged: if (mode === "appearance") Qt.callLater(library.checkRule)
  readonly property var intervals: {
    const result = {}
    if (state.minutes && mode === "shuffle") result[""] = state.minutes
    for (const name of outputs) if (state.intervals?.[name]) result[name] = state.intervals[name]
    return result
  }
  property var deadlines: ({})
  property double now: Date.now()
  readonly property bool paused: state.pausedUntil === -1 || state.pausedUntil * 1000 > now
  readonly property bool suspended: paused || (!!state.pauseBattery && onBattery)
  readonly property bool scheduled: mode !== "shuffle" || Object.keys(intervals).length > 0
  readonly property string nextOutput: Object.keys(deadlines).sort((a, b) => deadlines[a].at - deadlines[b].at)[0] ?? ""
  readonly property double nextChange: deadlines[nextOutput]?.at ?? 0
  function restartRotation(target = null) {
    const started = Date.now()
    const result = {}
    for (const name of Object.keys(intervals)) {
      const minutes = intervals[name]
      result[name] = name !== target && deadlines[name]?.minutes === minutes
        ? deadlines[name] : {minutes, at: started + minutes * 60000}
    }
    deadlines = result
  }
  onIntervalsChanged: restartRotation()
  onSuspendedChanged: {
    if (!suspended) {
      deadlines = {}
      restartRotation()
      Qt.callLater(library.checkRule)
    }
  }
  onOnBatteryChanged: now = Date.now()
  function retry(target) {
    if (!target && mode !== "shuffle") {
      lastRule = ""
      retryAfter = Date.now() + 60000
    }
    if (deadlines[target]) {
      deadlines[target].at = Date.now() + 60000
      deadlinesChanged()
    }
  }
  function rotateIfDue() {
    now = Date.now()
    checkRule()
    if (suspended || busy || applying || previewing || !nextChange || nextChange > now) return
    const output = nextOutput
    restartRotation(output)
    rotate(cached ? state.url : "", output)
  }
  Timer {
    id: rotation
    // Timed pauses need a clock tick to expire. Indefinite and battery
    // pauses end via property changes alone.
    interval: library.onBattery && library.mode === "daylight" && !library.nextChange ? 60000 : 15000
    running: library.scheduled && library.state.pausedUntil !== -1
      && !(library.state.pauseBattery && library.onBattery)
    repeat: true
    onTriggered: library.rotateIfDue()
  }
}
