pragma ComponentBehavior: Bound

import Quickshell.Io
import Quickshell
import Quickshell.Services.Pipewire
import QtQml

QtObject {
  id: service

  property var backend: null
  readonly property bool rust: channel.enabled
  property string _switchKind: ""
  property BackendChannel channel: BackendChannel {
    backend: service.backend
    module: "audio"
    active: service.activePanels > 0 || service.mixerSettingsActive || service.busy || !!service.mixer?.pendingTarget
    onStarted: service.refresh(true)
    onReceived: data => service.receive(data)
    onInterrupted: {
      service.loading = false
      service.errorTarget = ""
      service.error = "Audio devices are unavailable."
      if (service._switchKind)
        service.finishSwitch(1)
      const mixer = service.mixer
      if (mixer) {
        mixer.loading = false
        mixer.queue = []
        if (mixer.pendingTarget)
          mixer.finishAction("", true, "Could not confirm the audio change.")
        else if (!mixer.errorTarget)
          mixer.error = "Application audio is unavailable."
      }
    }
  }

  function receive(data) {
    if (Number.isInteger(data.switch) && service._switchKind)
      service.finishSwitch(data.switch)
    if (data.devices) {
      service._accept(JSON.stringify(data.devices))
      service.loading = false
    }
    const mixer = service.mixer
    if (!mixer)
      return
    if (typeof data.changed === "boolean" && mixer.pendingTarget) {
      mixer.loading = false
      mixer.finishAction(JSON.stringify(data.mixer), !data.changed, data.error || "")
    } else if (mixer.active && data.mixer && !mixer.pendingTarget) {
      mixer.loading = false
      mixer.accept(JSON.stringify(data.mixer))
    }
  }

  function switchDevice(kind, name) {
    service._switchKind = kind
    if (!channel.request({ op: "switch", kind, name }))
      service.finishSwitch(1)
  }

  function finishSwitch(code, input = service._switchKind === "source") {
    service._switchKind = ""
    service._settingInput = false
    if (code === 2)
      service._selectionWarning = (input ? "Input" : "Output") + " changed, but some applications could not be moved. Check Advanced sound settings."
    else if (code !== 0) {
      if (input) {
        service.pendingSource = ""
        service.inputSelectionTimeout.stop()
      } else {
        service.pendingSink = ""
        service.outputSelectionTimeout.stop()
      }
      service.errorTarget = input ? "source" : "sink"
      service.error = input ? "Could not switch input device." : "Could not switch output device."
    }
  }

  readonly property bool monitoringAvailable: Pipewire.ready
  readonly property var defaultAudioSink: Pipewire.defaultAudioSink
  readonly property var defaultMicrophone: Pipewire.defaultAudioSource
  property PwObjectTracker defaultNodes: PwObjectTracker {
    objects: [service.defaultAudioSink, service.defaultMicrophone].filter(node => node !== null)
  }

  property var outputs: []
  property var inputs: []
  property string defaultSink: ""
  property string defaultSource: ""
  property string pendingSink: ""
  property string pendingSource: ""
  property string error: ""
  property string errorTarget: ""
  property bool loading: false
  property bool loaded: false
  property bool _readSucceeded: false
  property bool _refreshQueued: false
  property int activePanels: 0
  property bool mixerSettingsActive: false
  onMixerSettingsActiveChanged: {
    if (mixerSettingsActive || (rust && channel.active)) service.refresh(true)
  }
  readonly property var mixer: mixerLoader.item
  property OptionalModule mixerLoader: OptionalModule {
    module: "AudioMixer.qml"
    initialProperties: () => ({
      active: Qt.binding(() => service.mixerSettingsActive),
      channel: service.channel,
      deviceLabel: (device, input) => input ? service.inputDescription(device) : service.outputDescription(device)
    })
  }
  property string _requestedSink: ""
  property string _requestedSource: ""
  property string _selectionWarning: ""
  readonly property bool busy: pendingSink !== "" || pendingSource !== ""
    || setOutputProcess.running || _settingInput || _switchKind !== ""
  property bool _settingInput: false
  readonly property var microphoneNodes: Pipewire.nodes.values.filter(node => node.type === PwNodeType.AudioSource)
  readonly property var bluetoothNodes: activePanels > 0 ? Pipewire.nodes.values.filter(node =>
    (node.type === PwNodeType.AudioSink || node.type === PwNodeType.AudioSource)
    && node.name.startsWith("bluez_")) : []
  property PwObjectTracker bluetoothTracker: PwObjectTracker { objects: service.bluetoothNodes }
  readonly property bool allMicrophonesMuteRequested: muteIntent.allInputs
  readonly property bool allMicrophonesMuted: service.allMicrophonesMuteRequested
    && service.microphoneNodes.length > 0
    && service.microphoneNodes.every(node => node.ready && node.audio && node.audio.muted)
  property string microphoneMuteError: ""
  property bool _muteIntentReady: false
  property var _muteSource: null
  property bool _mutePending: false
  readonly property var captureStreams: Pipewire.nodes.values.filter(node => node.type === PwNodeType.AudioInStream)
  readonly property var captureLinks: Pipewire.linkGroups.values.filter(group =>
    group.source.type === PwNodeType.AudioSource && group.target.type === PwNodeType.AudioInStream)
  readonly property var recordingApplications: service.collectRecordingApplications(service.captureLinks)
  readonly property bool microphoneInUse: service.recordingApplications.length > 0
  readonly property var playbackLinks: service.activePanels > 0 ? Pipewire.linkGroups.values.filter(group =>
    group.source.type === PwNodeType.AudioOutStream && group.target.type === PwNodeType.AudioSink) : []
  property PwObjectTracker playbackTracker: PwObjectTracker {
    objects: Array.from(new Set(service.playbackLinks.concat(
      service.playbackLinks.map(group => group.source), service.playbackLinks.map(group => group.target))))
  }
  readonly property var playbackApplications: service.collectPlaybackApplications(service.playbackLinks)

  function collectPlaybackApplications(groups) {
    const routes = new Map()
    for (const group of groups) {
      const stream = group.source
      const sink = group.target
      if (group.state !== PwLinkState.Active || !stream.ready || !sink.ready)
        continue
      const properties = stream.properties || {}
      const name = properties["application.name"] || properties["application.process.binary"]
        || stream.description || stream.name || "Unknown application"
      const device = service.outputs.find(output => output.name === sink.name)
      routes.set(name + "\u0000" + sink.name, {
        name, outputName: sink.name,
        outputDescription: device?.description || sink.description || sink.name,
      })
    }
    return Array.from(routes.values()).sort((a, b) => a.name.localeCompare(b.name)
      || a.outputName.localeCompare(b.outputName))
  }
  readonly property bool recordingMicrophonesMuted: service.microphoneInUse
    && service.recordingApplications.every(application => application.muted)

  property PwObjectTracker recordingTracker: PwObjectTracker {
    objects: service.captureStreams.concat(service.captureLinks)
  }

  function collectRecordingApplications(groups) {
    const applications = new Map()
    for (const group of groups) {
      const input = group.source
      const stream = group.target
      if (group.state !== PwLinkState.Active || !input.ready || !stream.ready
          || input.type !== PwNodeType.AudioSource || stream.type !== PwNodeType.AudioInStream)
        continue
      const properties = stream.properties || {}
      // Peak/monitor streams observe levels; they are not application recordings.
      const truthy = value => value === true || value === "true"
      if (truthy(properties["stream.monitor"]) || truthy(properties["resample.peaks"])
          || properties["media.category"] === "Monitor"
          || properties["application.name"] === "Quickshell Peak Detect")
        continue
      const name = properties["application.name"] || properties["application.process.binary"]
        || stream.description || stream.name || "Unknown application"
      const key = name + "\u0000" + input.name
      const existing = applications.get(key)
      if (existing) {
        existing.streams.add(stream.id)
        continue
      }
      const device = service.inputs.find(candidate => candidate.name === input.name)
      applications.set(key, {
        name,
        inputName: input.name,
        inputDescription: device?.description || service.friendlyDescription(input, true) || input.description || input.name,
        muted: !!input.audio?.muted,
        streams: new Set([stream.id]),
      })
    }
    return Array.from(applications.values()).map(application => ({
      name: application.name,
      inputName: application.inputName,
      inputDescription: application.inputDescription,
      muted: application.muted,
      streamCount: application.streams.size,
    })).sort((left, right) => left.name.localeCompare(right.name)
      || left.inputName.localeCompare(right.inputName))
  }

  property PersistentProperties muteIntent: PersistentProperties {
    reloadableId: "audioMicrophoneMuteIntent"
    property bool initialized: false
    property bool muted: false
    property bool allInputs: false
    onLoaded: {
      service._muteIntentReady = true
      service.syncMicrophoneMute()
    }
  }

  property PwObjectTracker microphoneTracker: PwObjectTracker {
    objects: service.microphoneNodes
  }

  property Variants microphoneWatchers: Variants {
    model: service.microphoneNodes
    delegate: QtObject {
      required property var modelData
      property Connections readiness: Connections {
        target: modelData
        function onReadyChanged() { service.syncMicrophoneMute() }
      }
      property Connections muteChanges: Connections {
        target: modelData.ready ? modelData.audio : null
        function onMutedChanged() { service.observeMicrophoneMute(modelData) }
      }
    }
  }

  function syncMicrophoneMute() {
    if (!service._muteIntentReady)
      return
    const node = Pipewire.defaultAudioSource
    if (node && node.ready && node.audio && node !== service._muteSource) {
      if (!muteIntent.initialized) {
        muteIntent.muted = node.audio.muted
        muteIntent.initialized = true
      }
      service._muteSource = node
      service._mutePending = node.audio.muted !== muteIntent.muted
      if (service._mutePending) {
        muteConfirmationTimeout.restart()
        node.audio.muted = muteIntent.muted
      }
    }
    if (muteIntent.allInputs) {
      for (const input of service.microphoneNodes) {
        if (input.ready && input.audio && !input.audio.muted) {
          muteConfirmationTimeout.restart()
          input.audio.muted = true
        }
      }
    }
  }

  function observeMicrophoneMute(node) {
    if (!service._muteIntentReady || !node.ready || !node.audio)
      return
    if (node === service._muteSource) {
      if (service._mutePending && node.audio.muted !== muteIntent.muted)
        return
      service._mutePending = false
      muteIntent.muted = node.audio.muted
      muteIntent.initialized = true
      if (!node.audio.muted)
        muteIntent.allInputs = false
    } else if (muteIntent.allInputs && !node.audio.muted) {
      muteConfirmationTimeout.restart()
      node.audio.muted = true
    }
    service.confirmMicrophoneMute()
  }

  function setMicrophoneMuted(muted) {
    const node = Pipewire.defaultAudioSource
    if (!service._muteIntentReady || !node || !node.ready || !node.audio)
      return
    service.microphoneMuteError = ""
    muteIntent.initialized = true
    muteIntent.muted = muted
    if (!muted)
      muteIntent.allInputs = false
    service._muteSource = node
    service._mutePending = node.audio.muted !== muted
    muteConfirmationTimeout.restart()
    node.audio.muted = muted
    service.confirmMicrophoneMute()
  }

  function muteAllMicrophones() {
    if (!service._muteIntentReady || service.microphoneNodes.length === 0)
      return
    service.microphoneMuteError = ""
    muteIntent.initialized = true
    muteIntent.muted = true
    muteIntent.allInputs = true
    service.setMicrophoneMuted(true)
    service.syncMicrophoneMute()
    muteConfirmationTimeout.restart()
    service.confirmMicrophoneMute()
  }

  function confirmMicrophoneMute() {
    if (service._mutePending)
      return
    if (muteIntent.allInputs && service.microphoneNodes.some(node => !node.ready || !node.audio || !node.audio.muted))
      return
    service.microphoneMuteError = ""
    muteConfirmationTimeout.stop()
  }

  property Timer muteConfirmationTimeout: Timer {
    interval: 1500
    onTriggered: {
      service.microphoneMuteError = muteIntent.allInputs
        ? "Could not confirm that all microphones are muted."
        : "Could not carry the microphone mute state to the selected input."
    }
  }

  function refresh(force = false) {
    if (service.rust) {
      service.loading = channel.request({ op: "refresh", mixer: service.mixerSettingsActive })
      return
    }
    if (service.loading) {
      if (force)
        service._refreshQueued = true
      return
    }

    // A new read covers events already waiting for the debounce timer.
    service.queuedRefresh.stop()
    service.loading = true
    service._readSucceeded = false
    listOutputsProcess.running = true
  }

  function panelOpened() {
    service.activePanels++
  }

  function panelClosed() {
    service.activePanels = Math.max(0, service.activePanels - 1)
  }

  function outputIcon(sink) {
    const properties = sink.properties && typeof sink.properties === "object" ? sink.properties : {}
    const activePort = Array.isArray(sink.ports)
      ? sink.ports.find(port => port.name === sink.active_port) : null
    const details = [
      sink.name,
      sink.description,
      properties["node.nick"],
      properties["device.product.name"],
      properties["device.profile.description"],
      properties["device.icon_name"],
      properties["device.bus"],
      activePort?.name,
      activePort?.description,
      activePort?.type,
    ].filter(value => typeof value === "string").join(" ").toLowerCase()
    const bus = typeof properties["device.bus"] === "string" ? properties["device.bus"].toLowerCase() : ""

    if (bus === "bluetooth" || /bluetooth|bluez/.test(details))
      return "bluetooth"
    if (/\bhdmi\b|displayport|monitor|television|\btv\b/.test(details))
      return "monitor"
    if (/headphones?|headsets?|earbuds?|airpods?/.test(details))
      return "headphones"
    if (bus === "usb" || /\busb\b/.test(details))
      return "usb"
    return "speaker"
  }

  function inputIcon(source) {
    const properties = source.properties && typeof source.properties === "object" ? source.properties : {}
    const activePort = Array.isArray(source.ports)
      ? source.ports.find(port => port.name === source.active_port) : null
    const details = [
      source.name,
      source.description,
      properties["node.nick"],
      properties["device.product.name"],
      properties["device.profile.description"],
      properties["device.icon_name"],
      properties["device.bus"],
      activePort?.name,
      activePort?.description,
      activePort?.type,
    ].filter(value => typeof value === "string").join(" ").toLowerCase()
    const bus = typeof properties["device.bus"] === "string" ? properties["device.bus"].toLowerCase() : ""

    if (bus === "bluetooth" || /bluetooth|bluez/.test(details))
      return "bluetooth"
    if (/headphones?|headsets?|earbuds?|airpods?/.test(details))
      return "headphones"
    if (bus === "usb" || /\busb\b/.test(details))
      return "usb"
    return "mic"
  }

  function inputDescription(source) {
    const friendly = service.friendlyDescription(source, true)
    if (friendly)
      return friendly
    const properties = source.properties && typeof source.properties === "object" ? source.properties : {}
    const description = typeof source.description === "string" && source.description.trim()
      ? source.description : properties["node.nick"] || source.name
    const activePort = Array.isArray(source.ports)
      ? source.ports.find(port => port.name === source.active_port) : null
    const portDescription = activePort && typeof activePort.description === "string"
      ? activePort.description.trim() : ""
    if (portDescription && /mic|headset|input/i.test(portDescription)
        && !description.toLowerCase().includes(portDescription.toLowerCase()))
      return portDescription + " — " + description
    return description
  }

  function outputDescription(sink) {
    return service.friendlyDescription(sink) || (typeof sink.description === "string" && sink.description.trim()
      ? sink.description : sink.properties?.["node.nick"] || sink.name)
  }

  function friendlyDescription(device, input = false) {
    const name = String(device.name || "")
    if (/usb-ACTIONS_Pebble_V3/.test(name) && !input)
      return "Pebble speakers"
    if (/TONOR_TC30/.test(name) && input)
      return "TONOR microphone"
    if (/Audeze_Maxwell/.test(name))
      return input ? "Maxwell microphone" : "Maxwell headphones"
    const port = Array.isArray(device.ports)
      ? device.ports.find(candidate => candidate.name === device.active_port) : null
    if (port?.name === "analog-input-internal-mic" && input)
      return "Internal Microphone"
    if (port?.name === "analog-output-speaker" && !input)
      return "Internal speakers"
    if (port?.name === "analog-output-headphones" && !input)
      return "Wired headphones"
    const display = port?.properties?.["device.product.name"]
      || (port?.type === "HDMI" ? device.properties?.["node.nick"] : "")
    if (!input && typeof display === "string" && display.trim())
      return display + " (HDMI / DisplayPort)"
    return ""
  }

  function _accept(text) {
    try {
      const { outputs: sinks, inputs: sources, defaults } = JSON.parse(text)
      const nextDefaultSink = defaults.default_sink_name === null ? "" : defaults.default_sink_name
      const nextDefaultSource = defaults.default_source_name === null ? "" : defaults.default_source_name
      if (!Array.isArray(sinks) || !Array.isArray(sources)
          || typeof nextDefaultSink !== "string" || typeof nextDefaultSource !== "string")
        throw new Error("Invalid audio device lists")

      const nextOutputs = sinks
        .filter(sink => sink && typeof sink.name === "string" && sink.name.trim())
        .map(sink => ({
          name: sink.name,
          description: service.outputDescription(sink),
          bus: sink.properties?.["device.bus"] || "",
          iconName: service.outputIcon(sink),
        }))
        .sort((left, right) => left.description.localeCompare(right.description)
          || left.name.localeCompare(right.name))
      const nextInputs = sources
        .filter(source => {
          if (!source || typeof source.name !== "string" || !source.name.trim())
            return false
          const properties = source.properties && typeof source.properties === "object" ? source.properties : {}
          return properties["device.class"] !== "monitor" && properties["media.class"] !== "Audio/Sink"
            && (source.monitor_of_sink == null || source.monitor_of_sink === "" || source.monitor_of_sink === 4294967295)
            && !source.name.endsWith(".monitor")
        })
        .map(source => ({
          name: source.name,
          description: service.inputDescription(source),
          internalMic: /(^|-)internal-mic($|-)/.test(source.active_port || ""),
          bus: source.properties?.["device.bus"] || "",
          iconName: service.inputIcon(source),
        }))
        .sort((left, right) => left.description.localeCompare(right.description)
          || left.name.localeCompare(right.name))

      const outputsUnchanged = nextOutputs.length === service.outputs.length
        && nextOutputs.every((output, index) => output.name === service.outputs[index].name
          && output.description === service.outputs[index].description
          && output.bus === service.outputs[index].bus
          && output.iconName === service.outputs[index].iconName)
      const inputsUnchanged = nextInputs.length === service.inputs.length
        && nextInputs.every((input, index) => input.name === service.inputs[index].name
          && input.description === service.inputs[index].description
          && input.internalMic === !!service.inputs[index].internalMic
          && input.bus === service.inputs[index].bus
          && input.iconName === service.inputs[index].iconName)
      if (!outputsUnchanged)
        service.outputs = nextOutputs
      if (!inputsUnchanged)
        service.inputs = nextInputs

      service.defaultSink = nextDefaultSink
      service.defaultSource = nextDefaultSource
      service.loaded = true
      service._readSucceeded = true
      if (service.error === "Audio devices are unavailable.")
        service.error = ""

      // The device lists and defaults are separate reads; a stale default alone
      // cannot confirm a target that disappeared during a switch.
      if (service.pendingSink && !service._switchKind && !setOutputProcess.running
          && !nextOutputs.some(output => output.name === service.pendingSink)) {
        service.pendingSink = ""
        service.errorTarget = "sink"
        service.error = "That output device is no longer available."
        service.outputSelectionTimeout.stop()
      } else if (service.pendingSink && !service._switchKind && service.pendingSink === nextDefaultSink && !setOutputProcess.running) {
        service.pendingSink = ""
        service.errorTarget = service._selectionWarning ? "sink" : ""
        service.error = service._selectionWarning
        service.outputSelectionTimeout.stop()
      }

      if (service.pendingSource && !service._switchKind && !setInputProcess.running
          && !nextInputs.some(input => input.name === service.pendingSource)) {
        service.pendingSource = ""
        service.errorTarget = "source"
        service.error = "That input device is no longer available."
        service.inputSelectionTimeout.stop()
      } else if (service.pendingSource && !service._switchKind && service.pendingSource === nextDefaultSource && !setInputProcess.running) {
        service.pendingSource = ""
        service.errorTarget = service._selectionWarning ? "source" : ""
        service.error = service._selectionWarning
        service.inputSelectionTimeout.stop()
      }
    } catch (_) {
      service.errorTarget = ""
      service.error = "Audio devices are unavailable."
    }
  }

  function setDefaultSink(name) {
    if (service.busy || name === service.defaultSink
        || !service.outputs.some(output => output.name === name))
      return

    service.errorTarget = ""
    service.error = ""
    service._requestedSink = name
    service._selectionWarning = ""
    service.pendingSink = name
    service.outputSelectionTimeout.restart()
    if (service.rust)
      service.switchDevice("sink", name)
    else
      setOutputProcess.running = true
  }

  function setDefaultSource(name) {
    if (service.busy || name === service.defaultSource
        || !service.inputs.some(input => input.name === name))
      return

    service.errorTarget = ""
    service.error = ""
    // Apply the intent before migrating recording streams to an existing input.
    const node = service.microphoneNodes.find(input => input.name === name)
    if (muteIntent.initialized && node && node.ready && node.audio)
      node.audio.muted = muteIntent.muted
    service._requestedSource = name
    service._selectionWarning = ""
    service.pendingSource = name
    service._settingInput = true
    service.inputSelectionTimeout.restart()
    if (service.rust)
      service.switchDevice("source", name)
    else
      setInputProcess.running = true
  }

  function _finishRefresh(exitCode) {
    if (exitCode !== 0 || !service._readSucceeded) {
      service.errorTarget = ""
      service.error = "Audio devices are unavailable."
    }

    service.loading = false
    if (service._refreshQueued) {
      service._refreshQueued = false
      queuedRefresh.restart()
    }
  }

  property Process listOutputsProcess: Process {
    command: ["timeout", "--kill-after=1s", "4s", "sh", "-c", "printf '{\"outputs\":' && pactl -f json list sinks && printf ',\"inputs\":' && pactl -f json list sources && printf ',\"defaults\":' && pactl -f json info && printf '}'"]
    stdout: StdioCollector { id: devicesOutput }
    onExited: (code, status) => {
      if (code === 0 && status === 0) service._accept(devicesOutput.text)
      service._finishRefresh(code || status)
    }
  }

  property Process setOutputProcess: Process {
    command: ["timeout", "--kill-after=1s", "4s", Quickshell.shellPath("scripts/audio-switch"), "sink", service._requestedSink]
    onExited: (exitCode, status) => {
      service.finishSwitch(status || exitCode, false)
      service.refresh(true)
    }
  }

  property Process setInputProcess: Process {
    command: ["timeout", "--kill-after=1s", "4s", Quickshell.shellPath("scripts/audio-switch"), "source", service._requestedSource]
    onExited: (exitCode, status) => {
      service.finishSwitch(status || exitCode, true)
      service.refresh(true)
    }
  }

  property Timer queuedRefresh: Timer {
    interval: 100
    onTriggered: {
      if (service.activePanels > 0 || service.mixerSettingsActive || service.pendingSink || service.pendingSource)
        service.refresh(true)
    }
  }

  property Timer outputSelectionTimeout: Timer {
    interval: 5000
    onTriggered: {
      if (!service.pendingSink)
        return
      service.pendingSink = ""
      service.errorTarget = "sink"
      service.error = "Could not confirm the output device change."
      service.refresh(true)
    }
  }

  property Timer inputSelectionTimeout: Timer {
    interval: 5000
    onTriggered: {
      if (!service.pendingSource)
        return
      service.pendingSource = ""
      service.errorTarget = "source"
      service.error = "Could not confirm the input device change."
      service.refresh(true)
    }
  }

  property Timer refreshTimer: Timer {
    interval: service.rust ? 30000 : 5000
    running: service.activePanels > 0 || service.mixerSettingsActive
    repeat: true
    onTriggered: service.refresh()
  }

  property Connections nodeConnections: Connections {
    target: Pipewire.nodes
    function onValuesChanged() {
      service.syncMicrophoneMute()
      if (service.rust) return
      if (service.mixerSettingsActive)
        service.mixer?.refresh()
      if (service.activePanels > 0 || service.mixerSettingsActive)
        queuedRefresh.restart()
    }
  }

  property Connections pipewireConnections: Connections {
    target: Pipewire
    function onDefaultAudioSinkChanged() {
      if (!service.rust && (service.activePanels > 0 || service.mixerSettingsActive))
        service.refresh(true)
    }
    function onDefaultAudioSourceChanged() {
      service._muteSource = null
      service._mutePending = false
      service.syncMicrophoneMute()
      if (!service.rust && (service.activePanels > 0 || service.mixerSettingsActive))
        service.refresh(true)
    }
  }
}
