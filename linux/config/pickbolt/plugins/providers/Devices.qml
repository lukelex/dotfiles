pragma ComponentBehavior: Bound
import QtQml

QtObject {
  id: devices
  readonly property int apiVersion: 1
  property var host
  readonly property var service: displays ? host?.services.settings?.monitors ?? null : host?.services.vpn ?? null
  function openSettings() { host.services.openSettings(host.screen, displays ? "monitors" : "network") }
  readonly property bool active: host?.prefix === keyword + ":"
  required property bool displays
  readonly property string keyword: displays ? "display" : "vpn"
  readonly property string name: displays ? "Display profiles" : "NordVPN"
  readonly property string icon: displays ? "monitor" : "network"
  function plugin(api) {
    host = api
    return {
      keyword, name, icon,
      description: displays ? "Try a saved display layout" : "Connect, switch country or disconnect",
      available: Qt.binding(() => !!api.services.settings && (devices.displays || !!devices.service)),
      query: (text, respond) => devices.search(text, respond),
      activate: row => devices.apply(row),
      secondaryActions: (row, menu) => {
        if (devices.displays) {
          if (row.trial) menu.add("Review layout before applying", "launch", {review: true}, "monitor")
          if (row.settings) menu.copy("Copy display status", row.detail)
          else {
            menu.copy("Copy profile name", row.name)
            menu.settings("Open Displays", "monitors")
          }
        } else {
          if (row.location) menu.copy("Copy country", row.location.replace(/_/g, " "))
          if (!row.settings) menu.settings("Open Network settings", "network")
          menu.copy("Copy VPN status", row.detail)
        }
      }
    }
  }
  property bool started: false
  property var pending: null
  readonly property bool waiting: !service || (displays ? service.reading : service.refreshing)
  onWaitingChanged: if (!waiting && pending) Qt.callLater(resolve)
  onActiveChanged: if (!active) {
    started = false
    pending = null
    deadline.stop()
  }
  readonly property Timer deadline: Timer {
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
  function search(text, respond) {
    if (displays) host.services.settings.prepareMonitors()
    if (!devices.displays && !devices.service) return respond([], "VPN service unavailable", true)
    devices.pending = {text, respond}
    deadline.restart()
    Qt.callLater(devices.resolve)
    return () => { devices.pending = null; deadline.stop() }
  }
  function apply(row) {
    const service = devices.service
    if (devices.displays) {
      devices.openSettings()
      const profile = service?.snapshot.profiles.find(p => p.name === row.name)
      if (!row.trial || !profile?.available || profile.session !== service.snapshot.session
          || service.dirty || service.busy || service.pending || service.error
          || JSON.stringify(profile.outputs) !== row.layout) return
      if (row.review) service.chooseProfile(row.name)
      else service.activateProfile(row.name)
    } else {
      devices.openSettings()
      if (!service || row.settings || service.busy || !service.statusKnown) return
      if (row.connect && service.locationOptions.some(o => o.value === row.location))
        service.connectLocation(row.location)
      else if (row.connect === false && service.connected) service.startRequest(false, "")
    }
  }
}
