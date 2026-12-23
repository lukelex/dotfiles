pragma ComponentBehavior: Bound
import QtQml

PickerPlugin {
  id: devices
  required property var controller
  required property var targetScreen
  required property bool active
  required property bool displays
  keyword: displays ? "display" : "vpn"
  name: displays ? "Display profiles" : "NordVPN"
  icon: displays ? "monitor" : "network"
  description: displays ? "Try a saved display layout" : "Connect, switch country or disconnect"
  readonly property var service: displays ? controller.systemSettings?.monitors : controller.vpnService
  property bool started: false
  property var pending: null
  readonly property bool waiting: !service || (displays ? service.reading : service.refreshing)
  onWaitingChanged: if (!waiting && pending) Qt.callLater(resolve)
  onActiveChanged: if (!active) {
    started = false
    pending = null
    deadline.stop()
  }
  Timer {
    id: deadline
    interval: 12000
    onTriggered: devices.finish([], "Could not refresh " + devices.name, true)
  }
  function finish(rows, message, failed = false) {
    const job = pending
    pending = null
    deadline.stop()
    if (!job) return
    const words = job.text.toLowerCase().trim().split(/\s+/)
    const results = rows.filter(row => words.every(word => row.name.toLowerCase().includes(word)))
    job.respond(results, message, failed)
  }
  function resolve() {
    if (!pending || !service) return
    if (!started) {
      started = true
      if (!service.busy) {
        service.refresh()
        if (!displays) service.refreshLocations()
      }
      Qt.callLater(resolve)
      return
    }
    if (waiting && !service.busy) return
    const rows = []
    if (displays) {
      const blocked = service.busy || service.pending || service.dirty || !!service.error
      const snapshot = service.snapshot
      for (const profile of snapshot.profiles) {
        if (profile.session !== snapshot.session) continue
        const trial = !blocked && profile.available && !profile.current
        rows.push({name: profile.name, symbol: icon, trial, layout: JSON.stringify(profile.outputs),
          detail: trial ? "Try layout · Keep or revert in Displays"
            : (blocked ? "Review display settings" : profile.current ? "Current layout" : profile.reason || "Unavailable") + " · Open Displays"})
      }
      rows.push({name: "Manage display profiles", detail: service.error || "Open Displays", symbol: "settings", settings: true})
    } else {
      if (service.installed && service.statusKnown && !service.busy) {
        if (service.connected) rows.push({name: "Disconnect", connect: false, detail: service.statusText, symbol: icon})
        for (const option of service.locationOptions) {
          if (service.connected && option.value && option.label === service.country) continue
          rows.push({name: (service.connected ? "Switch to " : "Connect · ") + option.label,
            connect: true, location: option.value, detail: service.statusText, symbol: icon})
        }
      }
      rows.push({name: "VPN settings", settings: true, detail: service.statusError || service.locationsError || service.statusText, symbol: "settings"})
    }
    finish(rows, displays ? "No matching display profiles" : "No matching VPN locations")
  }
  query: (text, respond) => {
    if (!devices.controller.systemSettings) return respond([], "System Settings unavailable", true)
    if (devices.displays) devices.controller.systemSettings.prepareMonitors()
    else if (!devices.service) return respond([], "VPN service unavailable", true)
    devices.pending = {text, respond}
    deadline.restart()
    Qt.callLater(devices.resolve)
    return () => { devices.pending = null; deadline.stop() }
  }
  activate: row => {
    const service = devices.service
    if (devices.displays) {
      devices.controller.openSystemSettings(devices.targetScreen, "monitors")
      const profile = service?.snapshot.profiles.find(p => p.name === row.name)
      if (!row.trial || !profile?.available || profile.session !== service.snapshot.session
          || service.dirty || service.busy || service.pending || service.error
          || JSON.stringify(profile.outputs) !== row.layout) return
      if (row.review) service.chooseProfile(row.name)
      else service.activateProfile(row.name)
    } else {
      devices.controller.openSystemSettings(devices.targetScreen, "network")
      if (!service || row.settings || service.busy || !service.statusKnown) return
      if (row.connect && service.locationOptions.some(o => o.value === row.location))
        service.connectLocation(row.location)
      else if (row.connect === false && service.connected) service.startRequest(false, "")
    }
  }
}
