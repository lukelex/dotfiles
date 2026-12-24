pragma ComponentBehavior: Bound

import QtQml
import Quickshell
import Quickshell.Io
import Quickshell.Services.Pipewire

QtObject {
  id: service
  required property var backend

  readonly property var cameraNodes: Pipewire.nodes.values.filter(node => node.type === PwNodeType.VideoSource)
  readonly property var cameraLinks: Pipewire.linkGroups.values.filter(group => service.isCamera(group.source) && !service.isEffectsDaemon(group.target))
  readonly property bool inUse: directInUse || cameraLinks.some(group => group.state === PwLinkState.Active)
  property bool directMonitorReady: false
  readonly property bool monitoringAvailable: Pipewire.ready && directMonitorReady
  property var directUsage: []
  readonly property bool directInUse: directUsage.length > 0
  readonly property var recordingApplications: Object.keys(applicationDevices).sort((left, right) => left.localeCompare(right))
  readonly property var applicationDevices: service.collectApplicationDevices(service.cameraLinks, service.directUsage)

  function collectApplicationDevices(groups, direct) {
    const applications = new Map()
    function add(name, path, description) {
      if (!applications.has(name))
        applications.set(name, new Map())
      applications.get(name).set(path || description, description !== path && path
        ? description + " · " + path : description)
    }
    for (const entry of direct)
      add(entry.name, entry.devicePath, entry.deviceName)
    for (const group of groups) {
      if (group.state !== PwLinkState.Active || !service.isCamera(group.source))
        continue
      const stream = group.target
      const properties = stream.properties || {}
      const name = properties["application.name"] || properties["application.process.binary"]
        || stream.description || stream.name || "Unknown application"
      const camera = group.source
      const metadata = camera.properties || {}
      const path = metadata["api.v4l2.path"] || metadata["api.libcamera.path"] || ""
      const description = camera.description || metadata["node.description"]
        || metadata["device.description"] || camera.name || path || "Unknown webcam"
      add(name, path, description)
    }
    const details = Object.create(null)
    for (const [name, devices] of applications)
      details[name] = Array.from(devices.values()).sort().join("\n")
    return details
  }

  function isCamera(node) {
    if (node.type !== PwNodeType.VideoSource)
      return false
    const properties = node.properties || {}
    return properties["device.api"] === "v4l2" || properties["device.api"] === "libcamera"
      || !!properties["api.v4l2.path"] || !!properties["api.libcamera.path"]
      || node.name === "openeffects" || properties["node.name"] === "openeffects"
  }

  function isEffectsDaemon(node) {
    const properties = node.properties || {}
    return properties["application.process.binary"] === "openeffectsd"
  }

  // Metadata/link subscriptions do not create a capture stream.
  readonly property PwObjectTracker tracker: PwObjectTracker {
    objects: service.cameraNodes.concat(service.cameraLinks, service.cameraLinks.map(group => group.target))
  }

  function acceptUsage(usage) {
    watchdog.restart()
    const valid = Array.isArray(usage) && usage.every(entry => entry && typeof entry.name === "string"
      && entry.name.length > 0 && typeof entry.devicePath === "string" && typeof entry.deviceName === "string")
    directMonitorReady = valid
    const next = valid ? usage : []
    if (JSON.stringify(next) !== JSON.stringify(directUsage)) directUsage = next
  }

  // Direct V4L2 users (including browsers on X11) do not appear in PipeWire.
  readonly property BackendChannel channel: BackendChannel {
    backend: service.backend
    module: "webcam"
    active: true
    onReceived: payload => service.acceptUsage(payload)
    onInterrupted: service.acceptUsage(null)
  }
  readonly property Process directAccess: Process {
    command: [Quickshell.shellPath("backend/target/release/qs-backend"), "webcam"]
    running: !service.backend.enabled
    onExited: {
      service.directMonitorReady = false
      service.directUsage = []
      service.retry.restart()
    }
    stdout: SplitParser {
      property string previous: ""
      onRead: line => {
        service.watchdog.restart()
        if (service.directMonitorReady && line === previous) return
        previous = line
        try {
          service.acceptUsage(JSON.parse(line))
        } catch (error) {
          service.directMonitorReady = false
          service.directUsage = []
        }
      }
    }
  }

  readonly property Timer retry: Timer {
    interval: 1000
    onTriggered: if (!service.backend.enabled) service.directAccess.running = true
  }

  // Each sample is a heartbeat, including when no camera is connected.
  readonly property Timer watchdog: Timer {
    interval: 5000
    running: true
    repeat: true
    onTriggered: {
      service.directMonitorReady = false
      service.directUsage = []
      if (service.backend.enabled) {
        if (service.backend.ready) service.backend.restart()
      } else if (service.directAccess.running)
        service.directAccess.signal(9)
      else
        service.retry.restart()
    }
  }
}
