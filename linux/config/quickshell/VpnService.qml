import QtQml
import QtCore
import Quickshell.Io
import "StatePaths.js" as State

QtObject {
  id: service
  property var backend: null
  property bool needsStatus: true
  property bool needsLocations: false
  readonly property BackendChannel channel: BackendChannel {
    backend: service.backend
    module: "vpn"
    active: service.needsStatus || service.pending || service.needsLocations || (service.monitoring && service.installed)
    onStarted: service.sendRequest()
    onReceived: sample => service.receive(sample)
    onInterrupted: service.interrupted()
  }

  function interrupted() {
    service.state = "unknown"
    service.country = ""
    service.location = ""
    service.statusError = "Backend disconnected"
    if (service.pending) {
      service.pending = false
      service.error = "NordVPN action interrupted. Refresh status before retrying."
    }
    service.needsStatus = true
  }

  function sendRequest() {
    if (!service.channel.generation || service.channel.stopping) return
    const operation = service.pending ? (service.requestedConnected ? "connect" : "disconnect") : "status"
    if (!service.channel.request({ id: ++service.generation, action: operation,
        location: operation === "connect" ? service.requestedLocation : "",
        countries: service.needsLocations && !service.pending }))
      service.interrupted()
  }

  function receive(sample) {
    if (sample?.id !== service.generation) return
    if (Array.isArray(sample.locations)) {
      service.locations = sample.locations
      service.locationsError = sample.locationsError
      service.needsLocations = false
      return
    }
    if (typeof sample.installed !== "boolean" || typeof sample.pending !== "boolean"
        || !["unknown", "connected", "disconnected", "connecting", "disconnecting"].includes(sample.state)
        || typeof sample.country !== "string" || typeof sample.city !== "string"
        || typeof sample.statusError !== "string" || typeof sample.error !== "string") {
      service.interrupted()
      service.statusError = "Invalid VPN backend response"
      service.needsLocations = false
      service.needsStatus = false
      return
    }
    service.installed = sample.installed
    service.state = sample.state
    service.country = sample.country
    service.location = sample.country + (sample.country && sample.city ? " / " + sample.city : "")
    service.statusError = sample.statusError
    const finished = service.pending && !sample.pending
    if (finished) {
      service.error = sample.error
      if (!sample.error) service.destinationEdited = false
      service.pending = false
    }
    if (!service.pending && !service.destinationEdited && service.connected)
      service.selectedLocation = service.country.replace(/\s+/g, "_")
    if (!service.installed) service.needsLocations = false
    service.needsStatus = false
    if (finished && service.needsLocations) service.sendRequest()
  }

  property bool monitoring: false
  property bool installed: false
  property string state: "unknown"
  property string location: ""
  property string country: ""
  property string error: ""
  property string statusError: ""
  property var locations: []
  property string locationsError: ""
  property bool pending: false
  property bool requestedConnected: false
  property string requestedLocation: ""
  property string selectedLocation: ""
  readonly property Settings history: Settings {
    id: store
    location: State.local("vpn.conf")
    property string destinations: "[]"
  }
  readonly property var recentLocations: readRecent(store.destinations)
  function readRecent(text) {
    let values
    try { values = JSON.parse(text) } catch (_) { return [] }
    if (!Array.isArray(values)) return []
    return values.filter((value, index) => typeof value === "string" && value.length > 0
      && values.indexOf(value) === index).slice(0, 3)
  }
  property bool destinationEdited: false
  // Keep the choice model stable when switching between listed countries.
  // Status can report a country before the countries query finishes.
  readonly property string extraLocation: locations.includes(selectedLocation) ? "" : selectedLocation
  readonly property var locationOptions: [""].concat(locations, extraLocation ? [extraLocation] : [])
    .map(value => ({ value, label: value ? value.replace(/_/g, " ") : "Recommended" }))
  property int generation: 0
  readonly property bool connected: state === "connected"
  readonly property bool refreshing: channel.enabled ? needsStatus || needsLocations
    : _probe.running || status.running || countries.running
  readonly property bool busy: pending || action.running || state === "connecting" || state === "disconnecting"
  readonly property bool statusKnown: state !== "unknown"
  readonly property string statusText: !installed ? "Not installed"
    : pending ? (requestedConnected ? "Connecting…" : "Disconnecting…")
    : state === "connected" ? "Connected / " + (location || "Location unavailable")
    : state === "disconnected" ? "Disconnected"
    : state === "connecting" ? "Connecting…"
    : state === "disconnecting" ? "Disconnecting…" : "Status unavailable"

  onMonitoringChanged: {
    if (monitoring) {
      if (service.channel.enabled && !service.locations.length) service.refreshLocations()
      else {
        service.refresh()
        service.refreshLocations()
      }
    }
  }

  function clean(text) {
    return text.replace(/\x1B\[[0-?]*[ -\/]*[@-~]/g, "").replace(/\r/g, "").trim()
  }

  function failureMessage(text, exitCode) {
    const message = service.clean(text)
    if (exitCode === 124 || exitCode === 137)
      return "NordVPN timed out. Check its daemon and try again."
    if (/log.?in|authenticat|logged (in|out)/i.test(message))
      return "NordVPN authentication is required. Run nordvpn login."
    if (/permission|access denied|not permitted/i.test(message))
      return "NordVPN permission denied. Check access to its daemon."
    if (/daemon|socket|service.*(unavailable|not running)/i.test(message))
      return "NordVPN daemon is unavailable. Check the nordvpnd service."
    return message.slice(0, 300) || "NordVPN request failed. Try again."
  }

  function refresh() {
    // finishAction requests fresh status; earlier samples cannot confirm it.
    if (service.backend?.enabled) {
      if (service.pending) return
      service.needsStatus = true
      service.sendRequest()
      return
    }
    if (!service.installed || action.running || status.running) return
    status.generation = service.generation
    status.running = true
  }

  function refreshLocations() {
    if (service.backend?.enabled) {
      if (service.locations.length || service.needsLocations) return
      service.needsLocations = true
      if (!service.pending) service.sendRequest()
      return
    }
    if (service.installed && !service.locations.length && !countries.running)
      countries.running = true
  }

  function selectLocation(location) {
    if (service.busy)
      return
    service.selectedLocation = location
    service.destinationEdited = true
    if (location) {
      const recent = service.readRecent(store.destinations)
      store.destinations = JSON.stringify([location, ...recent.filter(item => item !== location)].slice(0, 3))
    }
  }

  function applyStatus(text, exitCode, requestGeneration, diagnostics = "") {
    if (requestGeneration !== service.generation)
      return
    const output = service.clean(text)
    // Only an unambiguous stdout record can confirm a pending action.
    const statuses = output.match(/^Status:.*$/gim)
    const match = statuses?.length === 1 && statuses[0].match(/^Status:\s*(Connected|Disconnected|Connecting|Disconnecting)\s*$/i)
    if (exitCode !== 0 || !match) {
      service.state = "unknown"
      service.location = ""
      service.country = ""
      service.statusError = service.failureMessage(output + "\n" + diagnostics, exitCode)
      return
    }
    service.state = match[1].toLowerCase()
    service.statusError = ""
    const country = output.match(/^Country:(.*)$/im)
    const city = output.match(/^City:(.*)$/im)
    service.country = service.connected && country ? country[1].trim() : ""
    const cityName = city ? city[1].trim() : ""
    service.location = service.country + (service.country && cityName ? " / " + cityName : "")
    if (service.pending && !action.running
        && service.connected === service.requestedConnected
        && (service.state === "connected" || service.state === "disconnected")
        && (!service.requestedConnected || !service.requestedLocation
          || service.country.toLowerCase().replace(/_/g, " ") === service.requestedLocation.toLowerCase().replace(/_/g, " "))) {
      service.pending = false
      service.destinationEdited = false
      confirmationTimeout.stop()
    }
    if (!service.pending && !service.destinationEdited && service.connected)
      service.selectedLocation = service.country.replace(/\s+/g, "_")
  }

  function toggle() {
    if (service.connected)
      service.startRequest(false, "")
    else
      service.connectLocation(service.selectedLocation)
  }

  function connectLocation(location) {
    service.startRequest(true, location)
  }

  function startRequest(connect, location) {
    if (!service.installed || service.busy || !service.statusKnown)
      return
    service.error = ""
    service.requestedConnected = connect
    service.requestedLocation = location
    service.pending = true
    if (service.backend?.enabled) {
      if (!service.backend.ready) service.interrupted()
      else service.sendRequest()
      return
    }
    service.generation++
    action.command = ["env", "LC_ALL=C", "timeout", "--kill-after=2s", "45s", "nordvpn"]
      .concat([connect ? "connect" : "disconnect"])
      .concat(connect && location ? [location] : [])
    confirmationTimeout.restart()
    action.running = true
  }

  function finishAction(exitCode, output) {
    // Discard status requests begun before the command completed.
    service.generation++
    if (exitCode !== 0) {
      service.pending = false
      service.error = service.failureMessage(output, exitCode)
      confirmationTimeout.stop()
    }
    service.refresh()
  }

  function expireRequest() {
    service.pending = false
    service.error = "NordVPN did not confirm the requested connection. Refresh status before retrying."
    service.state = "unknown"
    service.refresh()
  }

  readonly property Process _probe: Process {
    command: ["sh", "-c", "command -v nordvpn >/dev/null 2>&1"]
    running: !service.channel.enabled
    onExited: exitCode => {
      service.installed = exitCode === 0
      service.refresh()
      if (service.monitoring)
        service.refreshLocations()
    }
  }

  readonly property Process _status: Process {
    id: status
    property int generation: 0
    command: ["env", "LC_ALL=C", "timeout", "--kill-after=2s", "10s", "nordvpn", "status"]
    stdout: StdioCollector { id: statusOutput }
    stderr: StdioCollector { id: statusErrors }
    onExited: (exitCode, exitStatus) => {
      service.applyStatus(statusOutput.text, exitCode || exitStatus, generation, statusErrors.text)
      if (generation !== service.generation)
        Qt.callLater(service.refresh)
    }
  }

  readonly property Process _action: Process {
    id: action
    stdout: StdioCollector { id: actionOutput }
    stderr: StdioCollector { id: actionErrors }
    onExited: exitCode => service.finishAction(exitCode, actionOutput.text + "\n" + actionErrors.text)
  }

  readonly property Timer _confirmationTimeout: Timer {
    id: confirmationTimeout
    interval: 60000
    onTriggered: service.expireRequest()
  }

  readonly property Timer _poll: Timer {
    interval: service.pending ? 2000 : 10000
    repeat: true
    running: !service.channel.enabled && service.installed && !action.running && (service.monitoring || service.pending)
    onTriggered: service.refresh()
  }

  readonly property Process _countries: Process {
    id: countries
    command: ["env", "LC_ALL=C", "timeout", "--kill-after=2s", "10s", "nordvpn", "countries"]
    stdout: StdioCollector { id: countriesOutput }
    stderr: StdioCollector { id: countriesErrors }
    onExited: exitCode => {
      if (exitCode !== 0) {
        service.locationsError = service.failureMessage(countriesOutput.text + "\n" + countriesErrors.text, exitCode)
        return
      }
      service.locations = service.clean(countriesOutput.text).split("\n").map(location => location.trim())
        .filter(location => /^[A-Za-z][A-Za-z _-]*$/.test(location) && location !== "Available countries")
        .map(location => location.replace(/\s+/g, "_"))
      service.locationsError = service.locations.length ? "" : "No VPN locations were returned."
    }
  }
}
