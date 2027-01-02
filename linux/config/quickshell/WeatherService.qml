pragma ComponentBehavior: Bound

import QtQml
import Quickshell
import Quickshell.Io

QtObject {
  id: service

  required property var backend

  readonly property bool available: _snapshot.available === true
  property bool loading: false
  property bool panelVisible: false
  property var preferences: null
  property string preferencesKey: preferences && preferences.ready ? JSON.stringify(preferences.data.weather) : ""
  property bool preferencesRefreshPending: false
  property string appliedWeatherKey: ""
  onPreferencesKeyChanged: {
    if (preferencesKey) {
      const initial = !appliedWeatherKey
      appliedWeatherKey = preferencesKey
      if (initial)
        return
      preferencesRefreshPending = true
      if (!service.loading) {
        service._lastAttempt = 0
        service.preferencesRefreshPending = false
        service.refresh(true)
      }
    }
  }
  onPanelVisibleChanged: service._now = Date.now() / 1000
  readonly property int retryAfter: Math.max(0, Math.ceil(60 - (_now - _lastAttempt)))
  readonly property bool stale: _failed || _snapshot.stale !== false
    || _now - Math.min(updatedAt, _snapshot.forecastUpdatedAt || 0, _snapshot.locationUpdatedAt || 0) >= 1200
  readonly property string error: _failure || _snapshot.error || ""
  readonly property string failure: _failed ? "unavailable" : (_snapshot.failure || "")
  readonly property real updatedAt: _snapshot.updatedAt || 0
  readonly property string city: _snapshot.city || ""
  readonly property string locationMode: _snapshot.locationMode || ""
  readonly property string country: _snapshot.country || ""
  readonly property string units: _snapshot.units || "metric"
  readonly property var temperature: _snapshot.temperature ?? null
  readonly property var low: _snapshot.low ?? null
  readonly property var high: _snapshot.high ?? null
  readonly property var precipitationProbability: _now < _snapshot.precipitationUntil
    ? _snapshot.precipitationProbability : null
  readonly property var precipitationHour: _snapshot.precipitationHour ?? null
  readonly property var feelsLike: _snapshot.feelsLike ?? null
  readonly property string description: _snapshot.description || ""
  readonly property var humidity: _snapshot.humidity ?? null
  readonly property var wind: _snapshot.wind ?? null
  readonly property string conditionIcon: _snapshot.conditionIcon || "cloud-sun"
  readonly property var forecast: _snapshot.forecast || []

  property var _snapshot: ({})
  property bool _failed: false
  property string _failure: ""
  property real _now: Date.now() / 1000
  property real _lastAttempt: 0
  property bool _force: false

  function refresh(force = false) {
    const now = Date.now() / 1000
    service._now = now
    if (service.loading || now - service._lastAttempt < 60)
      return
    if (!force && !service.stale && now - service._lastAttempt < 1200
        && now < (service._snapshot.precipitationUntil || Infinity))
      return
    service._lastAttempt = now
    service._force = force
    service.loading = true
    if (!service._action?.run(force ? ["weather", "snapshot", "--refresh"] : ["weather", "snapshot"], 75))
      service._process.running = true
  }

  readonly property BackendAction _action: BackendAction {
    backend: service.backend
    onFinished: (code, text, error) => service._finish(text, code !== 0)
  }

  function _accept(text) {
    try {
      const data = JSON.parse(text)
      if (!data || typeof data.available !== "boolean" || typeof data.stale !== "boolean"
          || !Number.isFinite(data.updatedAt) || data.updatedAt < 0 || !Array.isArray(data.forecast)
          || data.forecast.length > 3
          || !data.forecast.every(row => row && typeof row.date === "string"
            && /^\d{4}-\d{2}-\d{2}$/.test(row.date)
            && new Date(row.date + "T00:00:00Z").toISOString().slice(0, 10) === row.date
            && Number.isFinite(row.low) && Number.isFinite(row.high) && row.low <= row.high
            && ["sun", "moon", "cloud-sun", "cloud-moon", "cloud", "cloud-rain",
              "cloud-snow", "cloud-fog", "cloud-lightning", "cloud-drizzle"].includes(row.icon)
            && typeof row.condition === "string" && row.condition.trim().length > 0
            && /^[^<>\u0000-\u001f\u007f]{1,200}$/.test(row.condition))
          || (data.available && (!Number.isFinite(data.temperature) || !Number.isFinite(data.feelsLike))))
        throw new Error("Invalid snapshot")
      service._snapshot = data
      service._failed = false
      service._failure = ""
    } catch (_) {
      service._failed = true
      service._failure = "Weather snapshot unavailable."
    }
    service.loading = false
    service._now = Date.now() / 1000
  }

  readonly property var _weatherCommand: Quickshell.env("QS_BACKEND") === "rust"
    ? [Quickshell.shellPath("backend/target/release/qs-backend"), "weather", "snapshot"]
    : [Quickshell.shellPath("scripts/weather"), "snapshot"]

  function _finish(text, failed) {
    // A preference change supersedes the entire result, including any error.
    if (service.preferencesRefreshPending) {
      service.preferencesRefreshPending = false
      service.loading = false
      service._lastAttempt = 0
      service.refresh(true)
    } else if (service.loading) {
      if (!failed) {
        service._accept(text)
        return
      }
      service._now = Date.now() / 1000
      service._failed = true
      service._failure = "Weather process failed."
      service.loading = false
    }
  }

  readonly property Process _process: Process {
    command: service._force ? [...service._weatherCommand, "--refresh"] : service._weatherCommand
    stdout: StdioCollector { id: output }
    onExited: (exitCode, exitStatus) => service._finish(output.text, exitCode !== 0 || exitStatus !== 0)
  }

  function _tick() {
    service._now = Date.now() / 1000
    const oldest = Math.min(service.updatedAt, service._snapshot.forecastUpdatedAt || 0,
      service._snapshot.locationUpdatedAt || 0)
    if (service._lastAttempt > 0
        && (service._now - oldest >= 1200 || service._now - service._lastAttempt >= 1200
          || service._now >= (service._snapshot.precipitationUntil || Infinity)))
      service.refresh()
  }

  function _refreshDelay() {
    const oldest = Math.min(service.updatedAt, service._snapshot.forecastUpdatedAt || 0,
      service._snapshot.locationUpdatedAt || 0)
    // Recompute the remaining peak from cache when its hour ends, without forcing a fetch.
    const expiry = Math.min(oldest + 1200, service._lastAttempt + 1200,
      service._snapshot.precipitationUntil || Infinity)
    // Mark the snapshot stale at expiry even when another fetch must wait.
    const deadline = expiry > service._now ? expiry : service._lastAttempt + 60
    return Math.max(1, Math.ceil((deadline - service._now) * 1000))
  }

  // Wake at cache expiry, or the cooldown deadline when expired data needs a retry.
  readonly property Timer _refreshTimer: Timer {
    interval: service._refreshDelay()
    running: service._lastAttempt > 0 && !service.loading
    repeat: true
    onTriggered: service._tick()
  }

  readonly property Timer _countdown: Timer {
    interval: 1000
    running: service.panelVisible && !service.loading && service.retryAfter > 0
      && (!service.available || service.stale || !!service.error)
    repeat: true
    onTriggered: service._now = Date.now() / 1000
  }

  // Also bounds lock contention and a process that fails to start or finish.
  readonly property Timer _timeout: Timer {
    interval: 75000
    running: service.loading && !service._action.running
    onTriggered: {
      service._now = Date.now() / 1000
      service._failed = true
      service._failure = "Weather request timed out."
      service.loading = false
      service._process.running = false
    }
  }
}
