pragma ComponentBehavior: Bound

import QtCore
import QtQml
import Quickshell
import Quickshell.Services.Pipewire
import "CaptureHistory.js" as History

QtObject {
  id: service
  required property var controller
  readonly property var mic: controller.audioService
  readonly property var camera: controller.webcamService
  readonly property Settings store: Settings {
    id: history
    location: "file://" + Quickshell.env("HOME") + "/.local/state/dotfiles/capture-history.conf"
    property int days: 0
    property string records: "[]"
  }
  readonly property int days: history.days
  readonly property bool watching: days > 0 || (!!controller.systemSettings?.visible && controller.systemSettings.section === "privacy")
  readonly property var video: watching ? Pipewire.linkGroups.values.filter(group =>
    group.source?.type === PwNodeType.VideoSource && group.target) : []
  readonly property PwObjectTracker tracker: PwObjectTracker {
    objects: service.video.concat(service.video.map(group => group.source), service.video.map(group => group.target))
  }
  readonly property var sharing: Array.from(new Set(video.filter(group =>
    group.state === PwLinkState.Active && History.screenSource(group.source)).map(group =>
      group.target.properties?.["application.name"] || group.target.properties?.["application.process.binary"]
        || group.target.name || "Unknown application")))
  readonly property var active: ({
    "Microphone": mic?.monitoringAvailable ? mic.recordingApplications.map(app => app.name) : null,
    "Camera": camera?.monitoringAvailable || camera?.inUse ? camera.recordingApplications : null,
    "Screen sharing": Pipewire.ready ? sharing : null
  })
  property var events: []
  property var previous: ({})
  property bool initialized: false
  function save(items) {
    events = History.retained(items, days, Date.now())
    const json = JSON.stringify(events)
    if (history.records !== json) history.records = json
    history.sync()
  }
  function setDays(value) {
    if (![0, 1, 7, 30].includes(value)) return
    history.days = value
    save(events)
    if (!value) previous = ({})
    else settle.restart()
  }
  Component.onCompleted: {
    let saved = []
    try { saved = JSON.parse(history.records) } catch (_) {}
    save(saved)
    initialized = true
    if (days) settle.restart()
  }
  onActiveChanged: if (initialized && days) settle.restart()
  readonly property Timer debounce: Timer {
    id: settle
    interval: 300
    onTriggered: {
      if (!service.days) return
      const additions = History.changes(service.previous, service.active, Date.now())
      service.previous = service.active
      if (additions.length) service.save(additions.concat(service.events))
    }
  }
  readonly property Timer expiry: Timer {
    interval: 60000
    running: service.days > 0 && service.events.length > 0
    repeat: true
    onTriggered: service.save(service.events)
  }
}
