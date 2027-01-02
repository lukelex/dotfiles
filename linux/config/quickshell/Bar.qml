pragma ComponentBehavior: Bound

import Quickshell
import Quickshell.Io
import QtCore
import QtQuick
import "DesignTokens.js" as Design
import "LevelIcons.js" as LevelIcons
import "StatePaths.js" as State
import QtQuick.Controls as Controls

Scope {
  id: root

  OptionalModule {
    id: wmLoader
    module: root.hyprlandSession ? "HyprlandAdapter.qml" : "I3Adapter.qml"
    initialProperties: () => ({ controller: root })
  }
  readonly property var wm: wmLoader.item

  required property var notificationService
  readonly property FirmwareService firmware: FirmwareService { controller: root }
  required property var audioService
  required property var headsetService
  readonly property var gamepadService: gamepads
  BackendProbe {
    id: gamepads
    backend: root.preferences.backend
    module: "gamepads"
    active: true
    property var devices: []
    property bool available: false
    property bool lostReadings: false
    onSampled: (text, code) => {
      lostReadings = code !== 0 && (lostReadings || devices.length > 0)
      available = code === 0
      devices = available ? JSON.parse(text) : []
    }
  }
  required property var webcamService
  readonly property var captureService: captureLoader.item
  OptionalModule {
    id: captureLoader
    module: "CaptureService.qml"
    initialProperties: () => ({ controller: root })
  }
  required property var openEffectsService
  required property var timezoneService
  readonly property bool notificationCenterOpen: notificationCenterTarget !== null && notificationCenterTarget.visible
  readonly property bool controlCenterVisible: Object.values(root.panelsByScreen).some(panel => panel?.controlCenter?.visible)
  onControlCenterVisibleChanged: {
    if (!controlCenterVisible) {
      // Keep the last readings, but never average CPU usage across a closed panel.
      previousCpuTotal = -1
      previousCpuIdle = -1
      idleInhibited = null
    }
  }
  property var notificationCenterTarget: null
  property var todayCenterTarget: null
  property var connectivityTarget: null
  property var vpnTarget: null
  property var bluetoothTarget: null
  property var batteryTarget: null
  property var gamepadTarget: null
  property var accountTarget: null
  readonly property AccountService accounts: AccountService {}
  property var audioOutputTarget: null
  readonly property var clipboardService: applicationPicker?.clipboardService ?? null
  readonly property QtObject pickerClipboard: QtObject {
    readonly property string directory: decodeURIComponent(State.local("clipboard").slice(7))
    readonly property bool enabled: root.preferences.ready && root.preferences.value("desktop.clipboardEnabled", false)
    readonly property int limit: root.preferences.value("desktop.clipboardLimit", 100)
    readonly property int mib: root.preferences.value("desktop.clipboardMiB", 128)
  }
  readonly property var pickerBackend: preferences.backend
  readonly property string pickerAiAdapter: "opencode"
  readonly property var pickerSessionCommands: ({
    lock: ["u_exit", "lock"], suspend: ["u_exit", "suspend"],
    reboot: ["u_exit", "reboot"], shutdown: ["u_exit", "shutdown"],
    logout: ["u_exit", "logout"]
  })
  // Only these desktop capabilities are part of the external plugin host.
  readonly property QtObject pickerServices: QtObject {
    readonly property var settings: root.systemSettings
    readonly property var vpn: root.vpnService
    readonly property bool batteryAvailable: root.batteryAvailable
    function openSettings(screen, section) { root.openSystemSettings(screen, section) }
  }
  readonly property bool pickerReducedMotion: notificationService?.reduceMotion ?? true
  readonly property string pickerStoragePrefix: "dotfiles.picker"
  readonly property url pickerHistoryLocation: State.local("application-picker.conf")
  readonly property var applicationPicker: pickerLoader.instance?.picker ?? null
  OptionalModule {
    id: pickerLoader
    module: StandardPaths.writableLocation(StandardPaths.HomeLocation) + "/.local/opt/pickbolt/ui/"
      + (root.hyprlandSession ? "WaylandPickerWindow.qml" : "X11PickerWindow.qml")
    initialProperties: () => ({ controller: root })
  }
  readonly property var systemSettings: settingsLoader.item
  readonly property bool wifiSettingsOpen: root.systemSettings?.wifiDiscoveryActive ?? false
  property var panelsByScreen: ({})
  readonly property bool resizeMode: root.wm?.resizeMode ?? false

  readonly property var weatherService: weatherLoader.item
  OptionalModule {
    id: weatherLoader
    module: "WeatherService.qml"
    initialProperties: () => ({
      backend: root.preferences.backend,
      preferences: root.preferences,
      panelVisible: Qt.binding(() => root.todayCenterTarget !== null && root.todayCenterTarget.visible)
    })
  }
  OptionalModule {
    id: quoteLoader
    module: "QuoteService.qml"
    initialProperties: () => ({
      backend: root.preferences.backend,
      panelVisible: Qt.binding(() => root.todayCenterTarget !== null && root.todayCenterTarget.visible)
    })
  }

  function cancelPendingPanels() {
    for (const panel of Object.values(root.panelsByScreen))
      panel?.cancelPending()
  }

  function closeOtherCenters(destination = null) {
    root.cancelPendingPanels()
    for (const center of [root.notificationCenterTarget, root.todayCenterTarget,
        root.connectivityTarget, root.vpnTarget, root.bluetoothTarget, root.batteryTarget, root.gamepadTarget,
        root.accountTarget, root.audioOutputTarget, root.applicationPicker]) {
      if (center && center !== destination)
        center.requestClose()
    }
  }

  readonly property var connectivity: networkLoader.item
  readonly property var bluetooth: bluetoothLoader.item
  OptionalModule {
    module: "NetworkAgent.qml"
    initialProperties: () => ({ controller: root })
  }
  OptionalModule {
    id: networkLoader
    module: "ConnectivityService.qml"
    initialProperties: () => ({
      openWifiSettings: () => root.openSystemSettings(null, "wifi"),
      preferences: root.preferences,
      wifiScanningEnabled: Qt.binding(() => root.connectivityTarget !== null && root.connectivityTarget.visible),
      wifiDiscoveryEnabled: Qt.binding(() => root.wifiSettingsOpen),
      trafficMonitoringEnabled: Qt.binding(() => root.connectivityTarget !== null && root.connectivityTarget.visible)
    })
  }
  OptionalModule {
    id: bluetoothLoader
    module: "BluetoothService.qml"
    initialProperties: () => ({
      preferences: root.preferences,
      panelVisible: Qt.binding(() => !!root.bluetoothTarget?.visible),
      panelPinned: Qt.binding(() => !!root.bluetoothTarget?.pinned),
      power: Qt.binding(() => root.powerService),
      audio: Qt.binding(() => root.audioService)
    })
  }

  function focusedPanel() {
    const monitorName = root.wm?.focusedMonitorName
    const panel = monitorName ? root.panelsByScreen[monitorName] : null
    if (panel) return panel
    const screens = Quickshell.screens
    const primary = screens.find(screen => screen.x === 0 && screen.y === 0)
    return (primary && root.panelsByScreen[primary.name]) || root.panelsByScreen[screens[0]?.name]
      || Object.values(root.panelsByScreen)[0] || null
  }

  function openCalendarFromKeyboard() {
    const panel = root.focusedPanel()
    if (panel)
      panel.openDateTime(true)
  }

  function openConnectivityFromKeyboard() {
    const panel = root.focusedPanel()
    if (panel)
      panel.openConnectivity(true)
  }

  function openAudioOutputFromKeyboard() {
    const panel = root.focusedPanel()
    if (panel)
      panel.openAudioOutput(true)
  }

  function toggleDoNotDisturbFromKeyboard() {
    root.toggleDoNotDisturb()
  }

  property var appearance: ({})
  readonly property var designPalette: Design.palette(root.darkMode, root.appearance.border)
  readonly property var barMetrics: Design.barMetrics(preferences.value("desktop.density", "comfortable") === "compact")
  readonly property color foreground: designPalette.foreground
  readonly property color workspaceUrgent: designPalette.workspaceUrgent
  readonly property real workspaceEmptyOpacity: designPalette.workspaceEmptyOpacity
  readonly property color workspaceEdge: designPalette.workspaceEdge
  readonly property color urgent: designPalette.urgent
  readonly property color muted: designPalette.muted
  required property var preferences
  readonly property string fontFamily: root.appearance["font-name"]?.replace(/ \d+$/, "") || Design.typography.family
  readonly property int barFontSize: barMetrics.fontSize
  readonly property string quickshellScripts: Quickshell.env("HOME") + "/dotfiles/linux/config/quickshell/scripts"
  readonly property bool hyprlandSession: !!Quickshell.env("HYPRLAND_INSTANCE_SIGNATURE")
  readonly property var workspaceNumbers: [1, 2, 3, 4, 5, 6, 7, 8, 9, 10]
  readonly property int focusedWorkspaceNumber: root.wm?.focusedWorkspaceNumber ?? 0
  property bool layoutOsdArmed: false
  property string lastLayoutOsdLayout: ""

  readonly property var defaultAudioSink: root.audioService?.defaultAudioSink ?? null
  readonly property bool audioAvailable: !!root.audioService?.monitoringAvailable && !!root.defaultAudioSink
    && root.defaultAudioSink.ready && !!root.defaultAudioSink.audio
  readonly property real audioVolume: root.audioAvailable ? root.defaultAudioSink.audio.volume * 100 : 0
  readonly property bool audioMuted: root.audioAvailable && root.defaultAudioSink.audio.muted
  readonly property var defaultMicrophone: root.audioService?.defaultMicrophone ?? null
  readonly property bool microphoneAvailable: !!root.audioService?.monitoringAvailable && !!root.defaultMicrophone
    && root.defaultMicrophone.ready && !!root.defaultMicrophone.audio
  readonly property real microphoneVolume: root.microphoneAvailable ? root.defaultMicrophone.audio.volume * 100 : 0
  readonly property bool microphoneMuted: root.microphoneAvailable && root.defaultMicrophone.audio.muted
  property int pendingAudioVolume: -1
  property int pendingMicrophoneVolume: -1
  property var pendingAudioNode: null
  property var pendingMicrophoneNode: null
  property var audioFeedbackNode: null
  property var microphoneFeedbackNode: null
  property int audioFeedbackVolume: -1
  property int microphoneFeedbackVolume: -1
  property int audioFeedbackMute: -1
  property int microphoneFeedbackMute: -1
  property string audioControlError: ""
  property string microphoneControlError: ""

  onDefaultAudioSinkChanged: root.cancelAudioAdjustment()
  onAudioAvailableChanged: { if (!root.audioAvailable) root.cancelAudioAdjustment() }
  onDefaultMicrophoneChanged: root.cancelAudioAdjustment(true)
  onMicrophoneAvailableChanged: { if (!root.microphoneAvailable) root.cancelAudioAdjustment(true) }

  function cancelAudioAdjustment(microphone = false) {
    if (microphone) {
      root.microphoneControlError = ""
      root.pendingMicrophoneVolume = -1
      root.pendingMicrophoneNode = null
      root.microphoneFeedbackNode = null
      root.microphoneFeedbackVolume = -1
      root.microphoneFeedbackMute = -1
      microphoneApplyTimer.stop()
      microphoneFeedbackTimeout.stop()
    } else {
      root.audioControlError = ""
      root.pendingAudioVolume = -1
      root.pendingAudioNode = null
      root.audioFeedbackNode = null
      root.audioFeedbackVolume = -1
      root.audioFeedbackMute = -1
      audioApplyTimer.stop()
      audioFeedbackTimeout.stop()
    }
  }

  function applyAudioVolume() {
    if (root.pendingAudioVolume < 0)
      return
    const node = root.pendingAudioNode
    if (!root.audioAvailable || node !== root.defaultAudioSink) {
      root.cancelAudioAdjustment()
      return
    }
    root.audioFeedbackNode = node
    root.audioFeedbackVolume = root.pendingAudioVolume
    root.pendingAudioVolume = -1
    root.pendingAudioNode = null
    audioFeedbackTimeout.restart()
    node.audio.volume = root.audioFeedbackVolume / 100
    root.confirmAudioAdjustment()
  }

  function applyMicrophoneVolume() {
    if (root.pendingMicrophoneVolume < 0)
      return
    const node = root.pendingMicrophoneNode
    if (!root.microphoneAvailable || node !== root.defaultMicrophone) {
      root.cancelAudioAdjustment(true)
      return
    }
    root.microphoneFeedbackNode = node
    root.microphoneFeedbackVolume = root.pendingMicrophoneVolume
    root.pendingMicrophoneVolume = -1
    root.pendingMicrophoneNode = null
    microphoneFeedbackTimeout.restart()
    node.audio.volume = root.microphoneFeedbackVolume / 100
    root.confirmAudioAdjustment(true)
  }

  function confirmAudioAdjustment(microphone = false) {
    const node = microphone ? root.microphoneFeedbackNode : root.audioFeedbackNode
    const current = microphone ? root.defaultMicrophone : root.defaultAudioSink
    const volume = microphone ? root.microphoneFeedbackVolume : root.audioFeedbackVolume
    const mute = microphone ? root.microphoneFeedbackMute : root.audioFeedbackMute
    if (!node || node !== current || !node.ready || !node.audio)
      return
    if (volume >= 0 && Math.abs(node.audio.volume * 100 - volume) > 1)
      return
    if (mute >= 0 && node.audio.muted !== (mute === 1))
      return
    if (microphone) root.microphoneControlError = ""
    else root.audioControlError = ""
    root.notificationService?.showOsd(microphone ? "Microphone" : "Volume",
      node.audio.muted ? 0 : Math.round(node.audio.volume * 100),
      root.icon(microphone ? (node.audio.muted ? "mic-off" : "mic") : root.audioIcon()))
    if (microphone) {
      root.microphoneFeedbackNode = null
      root.microphoneFeedbackVolume = -1
      root.microphoneFeedbackMute = -1
      microphoneFeedbackTimeout.stop()
    } else {
      root.audioFeedbackNode = null
      root.audioFeedbackVolume = -1
      root.audioFeedbackMute = -1
      audioFeedbackTimeout.stop()
    }
  }

  function toggleMicrophone() {
    if (!root.microphoneAvailable)
      return
    const node = root.defaultMicrophone
    root.microphoneFeedbackNode = node
    root.microphoneFeedbackMute = node.audio.muted ? 0 : 1
    microphoneFeedbackTimeout.restart()
    root.audioService.setMicrophoneMuted(root.microphoneFeedbackMute === 1)
    root.confirmAudioAdjustment(true)
  }

  function setMicrophoneVolume(value) {
    if (!root.microphoneAvailable)
      return
    root.pendingMicrophoneVolume = Math.max(0, Math.min(100, Math.round(value)))
    root.pendingMicrophoneNode = root.defaultMicrophone
    if (!microphoneApplyTimer.running)
      microphoneApplyTimer.start()
  }
  OptionalModule {
    id: powerLoader
    module: "PowerService.qml"
    initialProperties: () => ({ backend: root.preferences.backend, quickshellScripts: root.quickshellScripts,
      notificationService: Qt.binding(() => root.notificationService) })
  }
  readonly property var powerService: powerLoader.instance
  function selectPowerProfile(name) { powerLoader.instance?.selectProfile(name) }
  readonly property var powerProfileChoices: powerService?.nativePowerProfilesAvailable
    ? powerService.profileChoices.map(profile => powerService.powerProfileName(profile))
    : powerService?.firmwareChoices ?? []
  readonly property string batteryState: powerLoader.instance?.batteryState ?? ""
  readonly property int batteryPercentage: powerLoader.instance?.batteryPercentage ?? 0
  readonly property string batteryTime: powerLoader.instance?.batteryTime ?? ""
  readonly property bool batteryAvailable: powerLoader.instance?.batteryAvailable ?? false
  readonly property real batteryCapacity: powerLoader.instance?.batteryCapacity ?? 0
  readonly property real batteryEnergy: powerLoader.instance?.batteryEnergy ?? 0
  readonly property real batteryHealth: powerLoader.instance?.batteryHealth ?? 0
  readonly property bool batteryHealthAvailable: powerLoader.instance?.batteryHealthAvailable ?? false
  readonly property real batteryWatts: powerLoader.instance?.batteryWatts ?? 0
  readonly property bool batteryRateAvailable: powerLoader.instance?.batteryRateAvailable ?? false
  readonly property bool powerProfileAvailable: powerLoader.instance?.powerProfileAvailable ?? false
  readonly property string powerProfile: powerLoader.instance?.powerProfile ?? ""
  readonly property string powerProfileDegradation: powerLoader.instance?.powerProfileDegradation ?? ""
  property var idleInhibited: null
  readonly property string idleLockStatus: root.formatIdleLockStatus(root.idleInhibited)
  readonly property bool doNotDisturb: root.notificationService?.doNotDisturb ?? false
  readonly property bool brightnessBusy: brightnessSet.running || brightnessChannel.applying
  property real brightness: NaN
  property bool darkMode: true
  readonly property bool themeBusy: themeToggle.running || themeAction.running
  property bool nightModeEnabled: false
  property bool nightModeAvailable: false
  property var nightModeTarget: null
  readonly property bool nightModeBusy: nightModeTarget !== null || nightModeToggle.running || nightAction.running
  property string nightModeError: ""
  property bool keepAwake: false
  readonly property bool keepAwakeBusy: keepAwakeProcess.running || awakeAction.running
  readonly property var vpnService: vpnLoader.item
  OptionalModule {
    id: vpnLoader
    module: "VpnService.qml"
    initialProperties: () => ({ backend: root.preferences.backend, monitoring: Qt.binding(() => !!root.vpnTarget?.visible
      || (!!root.systemSettings?.visible && root.systemSettings.section === "network")) })
  }
  property real cpuUsage: NaN
  property int memoryPercentage: 0
  property real memoryUsedGib: 0
  property var diskUsage: null
  property real memoryTotalGib: 0
  property real loadAverage: NaN
  property bool cpuTemperatureAvailable: false
  property real cpuTemperature: 0
  property bool gpuTemperatureAvailable: false
  property real gpuTemperature: 0
  property real gpuUsage: NaN
  property real previousCpuTotal: -1
  property real previousCpuIdle: -1
  readonly property date currentDate: clock.date

  readonly property color controlActive: designPalette.controlActive
  readonly property color controlActiveHover: designPalette.controlActiveHover
  readonly property color controlActivePressed: designPalette.controlActivePressed
  readonly property color controlPressed: designPalette.controlPressed
  readonly property color controlActiveIcon: designPalette.controlActiveIcon
  readonly property color forecastLow: designPalette.forecastLow
  readonly property color forecastHigh: designPalette.forecastHigh
  readonly property color controlDownloadIcon: designPalette.controlDownloadIcon
  readonly property color controlUploadIcon: designPalette.controlUploadIcon
  readonly property color controlWarningText: designPalette.controlWarningText
  readonly property color controlBackground: designPalette.controlBackground
  readonly property color controlPrimaryText: designPalette.controlPrimaryText
  readonly property color controlSecondaryText: designPalette.controlSecondaryText
  readonly property color controlSliderFill: designPalette.controlSliderFill
  readonly property color controlSliderTrack: designPalette.controlSliderTrack
  readonly property color controlSurface: designPalette.controlSurface
  readonly property color controlBorder: designPalette.controlBorder
  readonly property color controlSurfaceBorder: designPalette.controlSurfaceBorder
  readonly property color controlHover: designPalette.controlHover

  function icon(name) {
    return "file://" + Quickshell.env("HOME") + "/dotfiles/linux/config/lucide/svg/" + name + ".svg"
  }

  function layoutIconFor(layoutName) {
    switch (layoutName) {
    case "dwindle": return "columns-2"
    case "master": return "layout-panel-left"
    case "monocle": return "maximize"
    case "scrolling": return "gallery-horizontal-end"
    case "splith": return "columns-2"
    case "splitv": return "rows-2"
    case "tabbed": return "layout-panel-top"
    case "stacked": return "layout-list"
    default: return ""
    }
  }

  function layoutDisplayName(layoutName) {
    switch (layoutName) {
    case "dwindle": return "Dwindle"
    case "master": return "Master"
    case "monocle": return "Monocle"
    case "scrolling": return "Scrolling"
    case "splith": return "Split horizontal"
    case "splitv": return "Split vertical"
    case "tabbed": return "Tabbed"
    case "stacked": return "Stacked"
    default: return ""
    }
  }

  function armLayoutOsd(layout) {
    if (!root.layoutOsdArmed && root.layoutIconFor(layout))
      root.layoutOsdArmed = true
  }

  function maybeShowLayoutOsd(layout) {
    const iconName = root.layoutIconFor(layout)
    if (!iconName)
      return
    // The first resolved layout only arms the OSD; shell reloads and startup
    // must not flash it. Repeats of the last shown layout are suppressed even
    // across a transient unknown value.
    if (!root.layoutOsdArmed) {
      root.layoutOsdArmed = true
      return
    }
    if (layout === root.lastLayoutOsdLayout)
      return
    root.lastLayoutOsdLayout = layout
    root.notificationService?.showOsd("Layout", 0, iconName, root.layoutDisplayName(layout))
  }

  function audioIcon() {
    return LevelIcons.volume(root.audioAvailable ? root.audioVolume : NaN, root.audioMuted)
  }

  function bluetoothSummary(service) {
    if (!service) return "Bluetooth status unavailable"
    if (!service.bluetoothAvailable) return "No Bluetooth adapter"
    if (service.bluetoothChanging) return "Updating Bluetooth…"
    if (!service.bluetoothEnabled)
      return service.bluetoothBlocked ? "Bluetooth blocked by hardware" : "Bluetooth off"

    const devices = service.connectedBluetoothDevices
    const lines = [devices.length ? "Bluetooth · " + devices.length + " connected" : "Bluetooth on · No devices connected"]
    if (service.bluetoothConnecting) lines.push("Connecting…")
    if (service.bluetoothBlocked) lines.push("An adapter is hardware blocked")
    const low = []
    const other = []
    for (const device of devices) {
      const name = device.name.replace(/[\r\n\t]/g, " ").trim() || "Unnamed device"
      if (service.lowBattery(device)) low.push(name + " · Battery low")
      else other.push(name)
    }
    lines.push(...low.concat(other).slice(0, 3))
    if (devices.length > 3) lines.push("+" + (devices.length - 3) + " more")
    return lines.join("\n")
  }

  function networkSummary(network) {
    if (!network) return "Network status unavailable"
    const lines = []
    if (network.ethernetConnected) lines.push("Ethernet connected")
    if (network.wifiConnected) {
      const strength = network.wifiStrength
      const signal = strength > 0 && strength <= 1
        ? network.wifiStrengthText(strength) + " signal" : "Signal unknown"
      const name = network.wifiSsid.replace(/[\r\n\t]/g, " ")
      lines.push((name ? "Wi-Fi: " + name : "Wi-Fi connected") + " · " + signal)
    }
    if (network.wifiConnecting) lines.push("Wi-Fi connecting…")
    if (!lines.length) {
      lines.push(!network.wifiAvailable ? "Wi-Fi unavailable"
        : !network.wifiHardwareEnabled ? "Wi-Fi blocked by hardware"
        : !network.wifiEnabled ? "Wi-Fi off" : "Wi-Fi disconnected")
    }
    lines.push(network.internetStatus)
    return lines.join("\n")
  }

  function audioOutputSummary() {
    if (!root.audioAvailable) return "Output unavailable"
    const name = root.audioService.outputDescription(root.defaultAudioSink) || "Audio output"
    const level = Number.isFinite(root.audioVolume) && root.audioVolume >= 0
      ? Math.round(root.audioVolume) + "%" : "Volume unavailable"
    return name + " · " + (root.audioMuted ? "Muted · " : "") + level
  }

  function sensorTemperature(sensors, chipPattern) {
    for (const chipName of Object.keys(sensors)) {
      if (!chipPattern.test(chipName))
        continue

      for (const label of Object.keys(sensors[chipName])) {
        const value = Number(sensors[chipName][label]?.temp1_input)
        if (Number.isFinite(value))
          return value
      }
    }

    return null
  }

  function openNotificationCenter() {
    const panel = root.focusedPanel()
    if (panel)
      panel.toggleNotifications()
  }

  function openSystemSettings(targetScreen, section = "", field = "") {
    if (!root.systemSettings) return
    if (systemSettings.visible) systemSettings.remember()
    root.closeOtherCenters()
    for (const name of Object.keys(root.panelsByScreen))
      root.panelsByScreen[name]?.closeControlCenter()
    const panel = root.focusedPanel()
    if (!section)
      systemSettings.section = "system"
    else {
      systemSettings.section = section === "wifi" || section === "connectivityPreferences" ? "connectivity" : section
      if (systemSettings.section === "connectivity") {
        systemSettings.connectivityAnchor = section === "connectivityPreferences" ? "preferences" : "networks"
        systemSettings.connectivityAdvanced = false
      }
    }
    systemSettings.open(targetScreen || (panel ? panel.screen : null))
    if (field) systemSettings.showSetting(systemSettings.section, field)
  }

  OptionalModule {
    id: settingsLoader
    module: "SystemSettings.qml"
    // Compile the mixer off the first Sound opening without creating controls or polling.
    readonly property Component compiledMixer: root.audioService ? Qt.createComponent("SoundMixerControls.qml", Component.Asynchronous) : null
    initialProperties: () => ({ controller: root, service: Qt.binding(() => root.notificationService),
      connectivity: Qt.binding(() => root.connectivity), bluetooth: Qt.binding(() => root.bluetooth) })
  }

  function toggleDoNotDisturb() {
    root.notificationService?.setDoNotDisturb(!root.notificationService.doNotDisturb)
  }

  function toggleNightMode() {
    if (!root.nightModeAvailable || root.nightModeBusy) return
    root.nightModeError = ""
    root.nightModeTarget = !root.nightModeEnabled
    nightStatus.obsolete = nightStatus.running
    if (!nightAction.run(["helper", "nightmode", "toggle"], 12))
      nightModeToggle.running = true
  }

  function finishNightMode(success) {
    if (success) {
      nightConfirmation.restart()
    } else {
      root.nightModeTarget = null
      root.nightModeError = "Night mode change failed."
    }
    if (!root.preferences.backend.enabled) nightStatus.running = true
  }

  function toggleAudio() {
    if (!root.audioAvailable)
      return

    const node = root.defaultAudioSink
    root.audioFeedbackNode = node
    root.audioFeedbackMute = node.audio.muted ? 0 : 1
    audioFeedbackTimeout.restart()
    node.audio.muted = root.audioFeedbackMute === 1
    root.confirmAudioAdjustment()
  }

  function setAudioVolume(value) {
    if (!root.audioAvailable)
      return

    root.pendingAudioVolume = Math.max(0, Math.min(100, Math.round(value)))
    root.pendingAudioNode = root.defaultAudioSink
    if (!audioApplyTimer.running)
      audioApplyTimer.start()
  }

  function setBrightness(value) {
    if (root.brightnessBusy || !Number.isFinite(root.brightness) || !Number.isFinite(value))
      return

    const level = Math.max(0, Math.min(100, Math.round(value)))
    if (brightnessChannel.enabled) {
      if (!brightnessChannel.wanted || brightnessChannel.stopping || !brightnessChannel.generation) return
      brightnessChannel.applying = true
      if (!brightnessChannel.request({ id: ++brightnessChannel.sequence, op: "set", value: level }))
        root.finishBrightness("")
      return
    }
    brightnessSet.value = level
    brightnessSet.running = true
  }

  function finishBrightness(text) {
    brightnessStatus.obsolete = brightnessStatus.running
    root.brightness = root.readPercentage(text)
    brightnessChannel.applying = false
    if (Number.isFinite(root.brightness))
      root.notificationService?.showOsd("Brightness", root.brightness, "sun")
  }

  function lockScreen() {
    lockScreenProcess.startDetached()
  }

  function applyKeepAwake(value) {
    root.keepAwake = value
    if (root.hyprlandSession || root.keepAwakeBusy) return
    const args = ["helper", "keep-awake", value ? "on" : "off", String(root.preferences.value("idle.x11ScreenOffSeconds", 1200))]
    if (!awakeAction.run(args, 4)) keepAwakeProcess.running = true
  }

  function toggleKeepAwake() {
    if (root.keepAwakeBusy)
      return

    keepAwakeSettings.keepAwake = !root.keepAwake
  }

  function toggleTheme() {
    if (root.themeBusy)
      return
    if (!themeAction.run(["desktop", "theme", "toggle"], 15)) themeToggle.running = true
  }

  function syncTheme() {
    root.darkMode = themeState.text().trim() !== "light"
  }

  FileView {
    path: (Quickshell.env("XDG_CONFIG_HOME") || Quickshell.env("HOME") + "/.config") + "/system-settings/appearance.conf"
    watchChanges: true
    printErrors: false
    onFileChanged: reload()
    onLoaded: {
      const values = {}
      for (const line of text().split("\n")) {
        const separator = line.indexOf("=")
        if (separator > 0) values[line.slice(0, separator)] = line.slice(separator + 1)
      }
      root.appearance = values
    }
    onLoadFailed: root.appearance = ({})
  }
  FileView {
    id: themeState
    path: Quickshell.env("HOME") + "/.local/state/dotfiles/color-scheme"
    watchChanges: true
    onFileChanged: reload()
    onLoaded: root.syncTheme()
  }

  function readPercentage(text) {
    if (!text?.trim()) return NaN
    const value = Number(text)
    return Number.isFinite(value) && value >= 0 && value <= 100 ? value : NaN
  }

  BackendChannel {
    id: brightnessChannel
    backend: root.preferences.backend
    module: "brightness-set"
    active: root.controlCenterVisible || applying
    property bool applying: false
    property int sequence: 0
    // Hardware keys and other clients can change brightness while the panel is open.
    readonly property Timer sample: Timer {
      interval: 5000
      running: brightnessChannel.wanted && !brightnessChannel.applying
      repeat: true
      onTriggered: brightnessChannel.request({ id: ++brightnessChannel.sequence, op: "get" })
    }
    function refresh() {
      root.brightness = NaN
      request({ id: ++sequence, op: "get" })
    }
    onStarted: refresh()
    onInterrupted: {
      root.brightness = NaN
      applying = false
    }
    onReceived: reply => {
      if (reply?.id !== sequence) return
      const text = reply.error === "" && typeof reply.text === "string" ? reply.text : ""
      if (applying) {
        root.finishBrightness(text)
        if (wanted && !Number.isFinite(root.brightness)) refresh()
      } else {
        root.brightness = root.readPercentage(text)
      }
    }
  }
  BackendProbe {
    backend: root.preferences.backend
    module: "night-light"
    active: (root.controlCenterVisible || root.nightModeTarget !== null) && !nightModeToggle.running && !nightAction.running
    onSampled: (text, code) => root.applyNightStatus(code === 0 ? text : "")
  }
  StatusProbe {
    id: brightnessStatus
    probeCommand: [root.quickshellScripts + "/brightness", "get"]
    onSampled: text => {
      if (!root.brightnessBusy && !brightnessStatus.obsolete)
        root.brightness = root.readPercentage(text)
      brightnessStatus.obsolete = false
    }
    property bool obsolete: false
  }
  StatusProbe {
    id: nightStatus
    property bool obsolete: false
    probeCommand: ["systemctl", "--user", "show", "gammastep", "--property=LoadState,ActiveState"]
    onSampled: text => {
      if (!obsolete) root.applyNightStatus(text)
      else Qt.callLater(() => {
        if (!nightAction.running && !nightModeToggle.running && !root.preferences.backend.enabled)
          nightStatus.running = true
      })
      obsolete = false
    }
  }
  Timer {
    id: nightConfirmation
    interval: 6000
    onTriggered: {
      root.nightModeTarget = null
      root.nightModeError = "Could not confirm Night mode."
    }
  }
  function applyNightStatus(text) {
    const fields = text.trim().split("\n")
    const state = fields.find(field => field.startsWith("ActiveState="))?.slice(12)
    root.nightModeAvailable = fields.includes("LoadState=loaded") && !!state
    root.nightModeEnabled = root.nightModeAvailable && ["active", "activating", "reloading"].includes(state)
    if (root.nightModeTarget !== null && nightConfirmation.running) {
      nightConfirmation.stop()
      if (!root.nightModeAvailable || root.nightModeEnabled !== root.nightModeTarget)
        root.nightModeError = "Could not confirm Night mode."
      root.nightModeTarget = null
    }
  }

  Timer {
    id: audioApplyTimer
    interval: 30
    onTriggered: root.applyAudioVolume()
  }

  Timer {
    id: microphoneApplyTimer
    interval: 30
    onTriggered: root.applyMicrophoneVolume()
  }

  Timer {
    id: audioFeedbackTimeout
    interval: 1500
    onTriggered: {
      root.cancelAudioAdjustment()
      root.audioControlError = "Could not confirm the output adjustment."
    }
  }

  Timer {
    id: microphoneFeedbackTimeout
    interval: 1500
    onTriggered: {
      root.cancelAudioAdjustment(true)
      root.microphoneControlError = "Could not confirm the microphone adjustment."
    }
  }

  Connections {
    target: root.audioAvailable ? root.defaultAudioSink.audio : null
    function onVolumesChanged() { root.confirmAudioAdjustment() }
    function onMutedChanged() { root.confirmAudioAdjustment() }
  }

  Connections {
    target: root.microphoneAvailable ? root.defaultMicrophone.audio : null
    function onVolumesChanged() { root.confirmAudioAdjustment(true) }
    function onMutedChanged() { root.confirmAudioAdjustment(true) }
  }

  BackendAction {
    id: nightAction
    backend: root.preferences.backend
    onFinished: code => root.finishNightMode(code === 0)
  }

  Process {
    id: nightModeToggle
    command: ["timeout", "--kill-after=1s", "10s", root.quickshellScripts + "/nightmode", "toggle"]
    onExited: (code, status) => root.finishNightMode(code === 0 && status === 0)
  }

  Process {
    id: brightnessSet
    property int value: 0
    command: ["timeout", "--kill-after=1s", "10s", root.quickshellScripts + "/brightness", "set", value.toString()]
    stdout: StdioCollector { id: appliedBrightness }
    onExited: (code, status) => {
      root.finishBrightness(code === 0 && status === 0 ? appliedBrightness.text : "")
    }
  }

  Process {
    id: lockScreenProcess
    command: ["u_exit", "lock"]
  }

  BackendAction {
    id: awakeAction
    backend: root.preferences.backend
  }

  Process {
    id: keepAwakeProcess
    command: root.preferences.backend.enabled
      ? [Quickshell.shellPath("backend/target/release/qs-backend"), "helper", "keep-awake",
         root.keepAwake ? "on" : "off", String(root.preferences.value("idle.x11ScreenOffSeconds", 1200))]
      : ["timeout", "--kill-after=1s", "4s", "sh", "-c", root.keepAwake
      ? "xautolock -disable; xset s off -dpms"
      : "xautolock -enable; xset s on +dpms; xset dpms " + root.preferences.value("idle.x11ScreenOffSeconds", 1200) + " 0 0"]
  }

  property Settings keepAwakeStore: Settings {
    id: keepAwakeSettings
    location: State.existing("keep-awake.conf")
    property bool keepAwake: false
    onKeepAwakeChanged: root.applyKeepAwake(keepAwakeSettings.keepAwake)
  }

  BackendAction {
    id: themeAction
    backend: root.preferences.backend
  }

  Process {
    id: themeToggle
    command: ["timeout", "--kill-after=1s", "15s", "u_theme", "toggle"]
  }

  function readIdleInhibitors(text) {
    try {
      const entries = JSON.parse(text)
      if (!Array.isArray(entries) || !entries.every(entry => typeof entry?.what === "string" && entry.what))
        return null
      return entries.some(entry => entry.what.split(":").includes("idle"))
    } catch (_) {
      return null
    }
  }

  function formatIdleLockStatus(inhibited) {
    const seconds = root.preferences.value(root.hyprlandSession ? "idle.lockSeconds" : "idle.x11LockSeconds", null)
    if (!Number.isFinite(seconds) || seconds <= 0) return ""
    const duration = seconds % 60 ? seconds + " s" : seconds / 60 + " min"
    const status = inhibited === null ? "inhibitors unavailable" : inhibited ? "inhibitor active" : "no active inhibitor"
    return "Idle lock: " + duration + " · " + status
  }

  BackendProbe {
    backend: root.preferences.backend
    module: "inhibitors"
    active: root.controlCenterVisible
    onSampled: (text, code) => root.idleInhibited = root.readIdleInhibitors(code === 0 ? text : "")
  }
  BackendProbe {
    backend: root.preferences.backend
    module: "system"
    active: root.controlCenterVisible
    onSampled: (text, code) => {
      let data = {}
      try { if (code === 0) data = JSON.parse(text) } catch (_) {}
      root.applySystemSample(data.status ?? "", data.disk)
      root.applyTemperatures(data.sensors ?? {})
    }
  }
  StatusProbe {
    id: idleInhibitors
    probeCommand: ["systemd-inhibit", "--list", "--json=short"]
    onSampled: text => {
      if (root.controlCenterVisible) root.idleInhibited = root.readIdleInhibitors(text)
    }
  }

  function applySystemSample(text, disk) {
    const output = text.split("\n")
    const cpu = output[0].trim().split(/\s+/).map(Number)
    const memory = output[1]?.trim().split(/\s+/).map(Number)
    const load = output[2]?.trim() ? Number(output[2]) : NaN
    const valid = cpu.length === 2 && cpu.every(Number.isSafeInteger) && cpu[0] >= cpu[1] && cpu[1] >= 0
    const total = cpu[0] - root.previousCpuTotal
    const idle = cpu[1] - root.previousCpuIdle
    // The first valid sample establishes a baseline without replacing the displayed usage.
    if (!valid || root.previousCpuTotal >= 0) {
      root.cpuUsage = valid && total > 0 && idle >= 0 && idle <= total
        ? Math.round((1 - idle / total) * 100) : NaN
    }
    root.previousCpuTotal = valid ? cpu[0] : -1
    root.previousCpuIdle = valid ? cpu[1] : -1

    const hasMemory = memory?.length === 2 && memory.every(Number.isFinite)
      && memory[0] > 0 && memory[1] >= 0 && memory[1] <= memory[0]
    root.memoryTotalGib = hasMemory ? memory[0] / 1048576 : 0
    root.memoryUsedGib = hasMemory ? (memory[0] - memory[1]) / 1048576 : 0
    root.memoryPercentage = hasMemory ? Math.round(root.memoryUsedGib / root.memoryTotalGib * 100) : 0
    root.diskUsage = Number.isFinite(disk?.total) && disk.total > 0
      && Number.isFinite(disk.free) && disk.free >= 0 && disk.free <= disk.total
      ? { usedGib: (disk.total - disk.free) / 1073741824, totalGib: disk.total / 1073741824 }
      : null
    root.loadAverage = Number.isFinite(load) && load >= 0 ? load : NaN
    root.gpuUsage = Math.round(root.readPercentage(output[3]))
  }

  function applyTemperatures(sensors) {
    const cpuTemperature = root.sensorTemperature(sensors, /^(k10temp|coretemp|zenpower|cpu_thermal)/i)
    root.cpuTemperatureAvailable = Number.isFinite(cpuTemperature)
    if (root.cpuTemperatureAvailable)
      root.cpuTemperature = cpuTemperature
    const gpuTemperature = root.sensorTemperature(sensors, /^(amdgpu|nouveau|nvidia)/i)
    root.gpuTemperatureAvailable = Number.isFinite(gpuTemperature)
    if (root.gpuTemperatureAvailable)
      root.gpuTemperature = gpuTemperature
  }

  Timer {
    interval: 30000
    running: root.controlCenterVisible && !root.preferences.backend.enabled
    triggeredOnStart: true
    repeat: true
    onTriggered: idleInhibitors.running = true
  }
  Timer {
    interval: 5000
    running: root.controlCenterVisible && !root.preferences.backend.enabled
    triggeredOnStart: true
    repeat: true
    onTriggered: {
      if (!root.brightnessBusy) brightnessStatus.running = true
      if (!nightModeToggle.running && !nightAction.running) nightStatus.running = true
    }
  }

  IpcHandler {
    target: "notifications"

    function toggleCenter() {
      root.openNotificationCenter()
    }

    function clearVisible() {
      root.notificationService?.clearVisible()
    }
  }

  IpcHandler {
    target: "settings"
    function open(name: string): string {
      const route = root.systemSettings?.resolveRoute(name)
      if (!route) return "Unknown or unavailable setting: " + name
      root.openSystemSettings(null, route.section)
      if (route.key) root.systemSettings.showSetting(route.section, route.key)
      return "ok"
    }
    function search(query: string): string {
      if (!root.systemSettings) return "Settings unavailable"
      root.openSystemSettings(null)
      root.systemSettings.startSearch(query)
      return "ok"
    }
  }

  function openApplications(prefix = "") {
    const panel = root.focusedPanel()
    if (!panel?.prepareOpen(root.applicationPicker)) return "unavailable"
    return root.applicationPicker.open(panel.screen, prefix) ? "ok" : "unavailable"
  }

  function toggleApplications() {
    if (!root.applicationPicker?.host.visible) return root.openApplications()
    root.applicationPicker.requestClose()
    return "ok"
  }

  IpcHandler {
    target: "pickbolt"
    function doctor(): string { return root.applicationPicker?.registry.doctor() ?? "Picker unavailable" }
    function open(): string { return root.openApplications() }
    function close(): void { root.applicationPicker?.requestClose() }
    function toggle(): string { return root.toggleApplications() }
    function commands(): string {
      return Array.from(root.applicationPicker?.registry.routes.keys() ?? []).join(" ")
    }
  }

  // A connection is a single toggle request. Keep the shortcut off the Qt
  // command-line client's startup path, but share its focus and panel logic.
  SocketServer {
    id: pickerSocket
    readonly property string runtime: Quickshell.env("XDG_RUNTIME_DIR") || ""
    path: runtime ? runtime + "/quickshell-application-picker.sock" : ""
    active: !!path
    handler: Socket {
      onConnectionStateChanged: {
        if (connected) {
          write(root.toggleApplications() + "\n")
          flush()
          connected = false
        } else {
          // Quickshell 0.3 retains disconnected handlers until the server stops.
          pickerSocket.active = false
          pickerSocket.active = true
        }
      }
    }
  }

  IpcHandler {
    target: "bar"

    function openApplications(): string { return root.openApplications() }
    function openClipboard(): string { return root.openApplications("clip:") }
    function openCalendar() { root.openCalendarFromKeyboard() }
    function openSettings() { root.openSystemSettings(null) }
    function openConnectivity() { root.openConnectivityFromKeyboard() }
    function openVpn() { root.focusedPanel()?.openVpn(true) }
    function openBluetooth() {
      const panel = root.focusedPanel()
      if (panel)
        panel.openBluetooth(true)
    }
    function openAudioOutput() { root.openAudioOutputFromKeyboard() }
    function toggleDoNotDisturb() { root.toggleDoNotDisturbFromKeyboard() }
    function refreshLayout() {
      root.wm?.refreshLayout()
    }
  }

  SystemClock {
    id: clock
    precision: SystemClock.Minutes
  }

  Variants {
    model: Quickshell.screens

      PanelWindow {
        id: hostPanel

      required property var modelData
      readonly property var notificationCenter: notificationLoader.item
      readonly property var audioOutputCenter: audioLoader.item
      readonly property var controlCenter: controlLoader.item
      readonly property var todayCenter: todayLoader.item
      readonly property alias previewWindow: previewWindow

      MorphPopup {
        id: previewWindow
        property var currentPreview: null
        surface: currentPreview?.surface ?? null
        visible: currentPreview !== null
        grabFocus: false
      }

      TimezoneSuggestion {
        controller: root
        panel: hostPanel
        service: root.timezoneService
        primary: hostPanel.modelData === Quickshell.screens[0]
      }

      Timer {
        id: controlHoverTimer
        interval: root.preferences.value("desktop.hoverCloseDelayMs", 600)
        onTriggered: hostPanel.controlCenter?.requestClose(true)
      }
      function requestHoverClose() { controlHoverTimer.restart() }
      function cancelHoverClose() { controlHoverTimer.stop() }
      function closeControlCenter() {
        hostPanel.cancelHoverClose()
        controlLoader.pendingOpen = false
        controlCenter?.requestClose()
      }

      function toggleNotifications() {
        if (!notificationCenter) return
        if (notificationCenter.visible && notificationCenter.pinned && !notificationCenter.closePending)
          notificationCenter.requestClose()
        else
          hostPanel.showNotifications(true)
      }

      Timer {
        id: hoverIntent
        property var action
        property var area
        interval: 32
        onTriggered: if (area?.containsMouse) action()
      }
      function previewAfterPause(area, action) {
        hoverIntent.area = area
        hoverIntent.action = action
        hoverIntent.restart()
      }

      function cancelPending() {
        hoverIntent.stop()
        hostPanel.previewWindow.currentPreview?.surface.releaseOutgoing()
        controlLoader.pendingOpen = false
        todayLoader.pendingPin = null
        audioLoader.pendingPin = null
      }

      function prepareOpen(destination) {
        if (!destination) return false
        hostPanel.cancelHoverClose()
        root.closeOtherCenters(destination)
        // Control Center has its own hover timer on each screen.
        if (destination !== controlCenter)
          controlCenter?.requestClose()
        return true
      }

      function showNotifications(pin = false) {
        if (!hostPanel.prepareOpen(notificationCenter)) return
        root.notificationCenterTarget = notificationCenter
        notificationCenter.requestOpen(pin)
      }

      function openDateTime(pin = false) {
        root.cancelPendingPanels()
        todayLoader.acquire()
        if (!todayCenter) {
          todayLoader.pendingPin = pin
          return
        }
        if (!hostPanel.prepareOpen(todayCenter)) return
        root.todayCenterTarget = todayCenter
        todayCenter.requestOpen(pin)
      }

      function openConnectivity(pin = false) {
        if (!hostPanel.prepareOpen(connectivityCenter)) return
        root.connectivityTarget = connectivityCenter
        connectivityCenter.requestOpen(pin)
      }

      function openVpn(pin = false) {
        if (!hostPanel.prepareOpen(vpnCenter)) return
        root.vpnTarget = vpnCenter
        vpnCenter.requestOpen(pin)
      }

      function openBluetooth(pin = false) {
        if (!hostPanel.prepareOpen(bluetoothCenter)) return
        root.bluetoothTarget = bluetoothCenter
        bluetoothCenter.requestOpen(pin)
      }

      function openAccount(pin = false) {
        if (!hostPanel.prepareOpen(accountCenter)) return
        root.accountTarget = accountCenter
        accountCenter.requestOpen(pin)
      }

      function openGamepads(pin = false) {
        if (!gamepadWidget.visible || !hostPanel.prepareOpen(gamepadCenter)) return
        root.gamepadTarget = gamepadCenter
        gamepadCenter.requestOpen(pin)
      }

      function openBattery(pin = false) {
        if (!hostPanel.prepareOpen(batteryCenter)) return
        root.batteryTarget = batteryCenter
        batteryCenter.requestOpen(pin)
      }

      function openControlCenter() {
        root.cancelPendingPanels()
        controlLoader.acquire()
        // The first hover can arrive while the component is still compiling.
        if (!controlCenter) {
          controlLoader.pendingOpen = true
          return
        }
        if (hostPanel.prepareOpen(controlCenter))
          controlCenter.requestOpen()
      }

      function openAudioOutput(pin = false, source = null) {
        audioLoader.sourceWidget = source
        root.cancelPendingPanels()
        audioLoader.acquire()
        if (!audioOutputCenter) {
          audioLoader.pendingPin = pin
          return
        }
        if (!hostPanel.prepareOpen(audioOutputCenter)) return
        root.audioOutputTarget = audioOutputCenter
        audioOutputCenter.requestOpen(pin)
      }

      ConnectivityCenter {
        id: connectivityCenter
        trigger: networkWidget
        controller: root
        panel: hostPanel
        service: root.connectivity
      }

      StatusCenter {
        id: vpnCenter
        trigger: vpnWidget
        controller: root
        panel: hostPanel
        service: root.vpnService
        title: "VPN"
        settingsPage: "network"
        settingsField: "vpn"
        settingsDescription: "VPN settings"
        controlsModule: "VpnPanel.qml"
      }

      ConnectivityCenter {
        id: bluetoothCenter
        bluetoothOnly: true
        trigger: bluetoothWidget
        controller: root
        panel: hostPanel
        service: root.bluetooth
      }

      StatusCenter {
        id: accountCenter
        trigger: accountWidget
        surface.bodyLeft: Design.panel.gap
        controller: root
        panel: hostPanel
        service: root.accounts
        title: "Your account"
        settingsPage: "users"
        settingsDescription: "Manage users"
        controlsModule: "AccountControls.qml"
      }

      StatusCenter {
        id: gamepadCenter
        trigger: gamepadWidget
        controller: root
        panel: hostPanel
        service: gamepads
        title: gamepads.devices.length === 1 ? "Gamepad" : "Gamepads"
        subtitle: gamepads.lostReadings ? "" : gamepads.devices.length + " connected"
        settingsPage: "gamepads"
        settingsDescription: "Gamepad details and input testing"
        controlsModule: "GamepadDetails.qml"
      }

      StatusCenter {
        id: batteryCenter
        trigger: batteryWidget
        controller: root
        panel: hostPanel
        service: root.powerService
        title: "Power"
        settingsPage: "power"
        controlsModule: "PowerControls.qml"
        Timer {
          interval: 30000
          repeat: true
          triggeredOnStart: true
          running: batteryCenter.visible && root.batteryAvailable
          onTriggered: root.powerService?.refreshPanel()
        }
      }

      PanelLoader {
        id: audioLoader
        property Item sourceWidget: null
        property var pendingPin: null
        onLoaded: if (pendingPin !== null) hostPanel.openAudioOutput(pendingPin, sourceWidget)
        available: !!root.audioService
        onReleasing: center => { if (root.audioOutputTarget === center) root.audioOutputTarget = null }
        module: "AudioOutputCenter.qml"
        initialProperties: () => ({
          controller: root, panel: hostPanel, service: Qt.binding(() => root.audioService),
          trigger: Qt.binding(() => audioLoader.sourceWidget?.visible ? audioLoader.sourceWidget : volumeWidget),
          microphoneFirst: Qt.binding(() => !!audioLoader.sourceWidget)
        })
      }

      OptionalModule {
        active: root.hyprlandSession
        module: "WaylandIdleInhibitor.qml"
        initialProperties: () => ({ window: hostPanel, enabled: Qt.binding(() => root.keepAwake) })
      }

      screen: modelData
      color: "transparent"
      implicitHeight: root.barMetrics.height
      focusable: false
      aboveWindows: true

        anchors {
          left: true
          right: true
          top: true
        }

      PanelLoader {
        id: controlLoader
        property bool pendingOpen: false
        onLoaded: if (pendingOpen) hostPanel.openControlCenter()
        module: "ControlCenter.qml"
        initialProperties: () => ({ controller: root, panel: hostPanel, trigger: controlTrigger })
      }

      OptionalModule {
        id: notificationLoader
        active: !!root.notificationService
        module: "NotificationCenter.qml"
        initialProperties: () => ({ controller: root, panel: hostPanel, trigger: bellWidget, service: Qt.binding(() => root.notificationService) })
      }

      OptionalModule {
        active: !!root.notificationService
        module: "NotificationPopup.qml"
        initialProperties: () => ({ controller: root, panel: hostPanel, service: Qt.binding(() => root.notificationService) })
      }

      OptionalModule {
        active: !!root.notificationService
        module: "SystemOsd.qml"
        initialProperties: () => ({ controller: root, panel: hostPanel, service: Qt.binding(() => root.notificationService) })
      }

      PanelLoader {
        id: todayLoader
        property string playerKey: ""
        property var pendingPin: null
        onLoaded: {
          instance.selectedMediaPlayerKey = playerKey
          if (pendingPin !== null) hostPanel.openDateTime(pendingPin)
        }
        onReleasing: center => {
          playerKey = center.selectedMediaPlayerKey
          if (root.todayCenterTarget === center) root.todayCenterTarget = null
        }
        module: "TodayCenter.qml"
        initialProperties: () => ({
          controller: root, panel: hostPanel, trigger: centerContent,
          weather: Qt.binding(() => weatherLoader.item), quote: Qt.binding(() => quoteLoader.item)
        })
      }

      property string registeredScreen: ""
      Component.onCompleted: {
        // Separate X11 screens can report the same output name.
        let key = modelData.name
        for (let index = 2; root.panelsByScreen[key]; ++index)
          key = modelData.name + "#" + index
        registeredScreen = key
        root.panelsByScreen = Object.assign({}, root.panelsByScreen, { [registeredScreen]: hostPanel })
      }
      Component.onDestruction: {
        if (root.panelsByScreen[registeredScreen] === hostPanel) {
          const remaining = Object.assign({}, root.panelsByScreen)
          delete remaining[registeredScreen]
          root.panelsByScreen = remaining
        }
      }

      // i3's 32 - 6 px gap is in physical pixels. The rightmost SVG has
      // two units of padding on a 24-unit canvas.
      readonly property real iconInset: 26 / leftWidgets.Screen.devicePixelRatio - root.barFontSize / 12

      Row {
        id: leftWidgets
        // Each screen sees the same focus change. Only restart its own markers.
        property int workspaceTransition: 0

        anchors {
          left: parent.left
          leftMargin: root.hyprlandSession ? 12 : hostPanel.iconInset - (accountWidget.width - root.barFontSize) / 2
          verticalCenter: parent.verticalCenter
        }
        spacing: 8

        Item {
          id: accountWidget
          anchors.verticalCenter: parent.verticalCenter
          width: root.barFontSize + 4
          height: width
          visible: !!root.accounts.current
          AccountAvatar {
            anchors.fill: parent
            controller: root
            user: root.accounts.current
          }
          PanelTrigger {
            controller: root
            panelOpen: accountCenter.visible
            Accessible.role: Accessible.Button
            Accessible.name: "Your account: " + (root.accounts.current?.name ?? "")
            Accessible.onPressAction: hostPanel.openAccount(true)
            onEntered: if (root.preferences.value("desktop.hoverPreviews", true)) hostPanel.previewAfterPause(this, () => hostPanel.openAccount())
            onExited: accountCenter.scheduleClose()
            onClicked: hostPanel.openAccount(true)
            TapHandler { acceptedButtons: Qt.RightButton; onTapped: root.openSystemSettings(hostPanel.screen, "users") }
          }
        }

        Item {
          id: workspaceSlot
          width: workspaceStrip.implicitWidth
          height: workspaceStrip.implicitHeight
          anchors.verticalCenter: parent.verticalCenter

          // Keep markers on the dock so fullscreen windows cover them with the bar.
          WorkspaceStrip {
            id: workspaceStrip
            controller: root
            anchors.centerIn: parent
            Repeater {
              model: hostPanel.width < 620 ? [root.focusedWorkspaceNumber] : root.workspaceNumbers

              delegate: Item {
                id: workspaceItem

                required property int modelData

                readonly property int workspaceNumber: modelData
                readonly property var workspace: root.wm?.workspaceFor(workspaceNumber) ?? null
                readonly property bool selected: !!workspace && workspace.focused
                readonly property bool occupied: !!workspace && root.wm.isOccupied(workspace)
                readonly property string appId: workspaceStrip.style === "applications" && occupied
                  ? root.wm.workspaceAppId(workspace) : ""
                readonly property var app: appId ? DesktopEntries.heuristicLookup(appId) : null

                height: 26
                width: workspaceMarker.slotWidth
                WorkspaceIndicator {
                  id: workspaceMarker
                  anchors.centerIn: parent
                  controller: root
                  number: workspaceItem.workspaceNumber
                  appIcon: {
                    const name = workspaceItem.app?.icon
                    if (name) return name.startsWith("/") ? "file://" + name : Quickshell.iconPath(name, true)
                    return workspaceItem.appId ? Quickshell.iconPath(workspaceItem.appId.toLowerCase(), true) : ""
                  }
                  selected: workspaceItem.selected
                  hovered: workspaceMouse.containsMouse
                  occupied: workspaceItem.occupied
                  urgent: !!workspaceItem.workspace?.urgent
                  foreground: root.controlPrimaryText
                  fontSize: root.barFontSize
                  transitionTick: leftWidgets.workspaceTransition
                  onActivated: leftWidgets.workspaceTransition++
                }

                MouseArea {
                  id: workspaceMouse

                  anchors.fill: parent
                  cursorShape: Qt.PointingHandCursor
                  Accessible.role: Accessible.Button
                  Accessible.name: "Workspace " + workspaceItem.workspaceNumber
                  Accessible.selected: workspaceItem.selected
                  Accessible.description: (workspaceItem.selected ? "Current workspace, " : "")
                    + (workspaceItem.app?.name || workspaceItem.appId || (workspaceItem.occupied ? "occupied" : "empty"))
                    + (workspaceItem.workspace?.urgent ? ", urgent" : "")
                  Accessible.onPressAction: root.wm?.activateWorkspace(workspaceItem.workspaceNumber, workspaceItem.workspace)
                  hoverEnabled: true
                  onClicked: root.wm?.activateWorkspace(workspaceItem.workspaceNumber, workspaceItem.workspace)
                }
              }
            }
          }
        }

        Rectangle {
          anchors.verticalCenter: parent.verticalCenter
          color: root.controlActive
          height: 24
          radius: 8
          visible: root.resizeMode
          width: visible ? resizeModeContent.width + 14 : 0

          Row {
            id: resizeModeContent

            anchors.centerIn: parent
            spacing: 5

            LucideIcon {
              anchors.verticalCenter: parent.verticalCenter
              color: root.controlActiveIcon
              height: 14
              source: root.icon("scan-line")
              width: 14
            }

            Text {
              anchors.verticalCenter: parent.verticalCenter
              color: root.controlPrimaryText
              font.family: root.fontFamily
              font.pixelSize: 11
              text: "Resize"
            }
          }

          Accessible.name: "Window manager resize mode"
          Accessible.role: Accessible.Indicator
        }
      }

      Item {
        id: centerWidgets

        anchors.verticalCenter: parent.verticalCenter
        readonly property var bounds: Design.clockBounds(hostPanel.width,
          leftWidgets.x + leftWidgets.width, rightWidgets.x, timeText.implicitWidth)
        x: bounds.x
        width: bounds.width
        height: parent.height
        visible: width >= timeText.implicitWidth
        readonly property int iconSpace: root.barFontSize + 6
        readonly property bool showIcons: width >= timeText.implicitWidth + 2 * iconSpace + 16 + Math.ceil(fullDate.advanceWidth)
        TextMetrics {
          id: shortDate
          font: dateText.font
          text: Qt.formatDate(clock.date, "d MMM")
        }
        TextMetrics {
          id: fullDate
          font: dateText.font
          text: Qt.formatDate(clock.date, root.preferences.value("clock.dateFormat", "dd MMM - dddd"))
        }
        readonly property color textColor: hostPanel.todayCenter?.visible ? root.controlPrimaryText : root.foreground

        Row {
          id: centerContent
          HoverHandler {
            onHoveredChanged: {
              if (hovered) {
                if (root.preferences.value("desktop.hoverPreviews", true)) hostPanel.openDateTime()
              } else {
                if (!todayLoader.pendingPin) todayLoader.pendingPin = null
                hostPanel.todayCenter?.scheduleClose()
              }
            }
          }

          anchors.centerIn: parent
          width: timeItem.width + (dateItem.visible ? dateItem.width + spacing : 0)
          spacing: centerWidgets.showIcons ? 16 : 10

          Item {
            id: timeItem

            height: timeContent.height
            width: timeText.implicitWidth + (centerWidgets.showIcons ? centerWidgets.iconSpace : 0)
            clip: true

            Row {
              id: timeContent

              anchors.horizontalCenter: parent.horizontalCenter
              spacing: 6

              LucideIcon {
                visible: centerWidgets.showIcons
                height: root.barFontSize
                source: root.icon("clock")
                width: root.barFontSize
                color: centerWidgets.textColor
              }

              Text {
                id: timeText

                color: centerWidgets.textColor
                font.family: root.fontFamily
                font.pixelSize: root.barFontSize
                text: Qt.formatTime(clock.date, root.preferences.value("clock.hourFormat", "24") === "12" ? "h:mm AP" : "HH:mm")
                font.bold: true
              }
            }

            MouseArea {
              anchors.fill: parent
              anchors.margins: -4
              Accessible.role: Accessible.Button
              Accessible.name: "Open calendar and weather"
              Accessible.description: timeText.text + ", " + fullDate.text
              Accessible.onPressAction: hostPanel.openDateTime(true)
              cursorShape: Qt.PointingHandCursor
              onClicked: hostPanel.openDateTime(true)
              TapHandler { acceptedButtons: Qt.RightButton; onTapped: root.openSystemSettings(hostPanel.screen, "weather") }
            }
          }

          Item {
            id: dateItem

            height: dateContent.height
            readonly property real available: centerWidgets.width - timeItem.width - centerContent.spacing
              - (centerWidgets.showIcons ? centerWidgets.iconSpace : 0)
            visible: available >= dateText.implicitWidth
            width: dateText.implicitWidth + (centerWidgets.showIcons ? centerWidgets.iconSpace : 0)
            clip: true

            Row {
              id: dateContent

              anchors.horizontalCenter: parent.horizontalCenter
              spacing: 6

              LucideIcon {
                visible: centerWidgets.showIcons
                height: root.barFontSize
                source: root.icon("calendar")
                width: root.barFontSize
                color: centerWidgets.textColor
              }

              Text {
                id: dateText

                color: centerWidgets.textColor
                font.family: root.fontFamily
                font.pixelSize: root.barFontSize
                text: dateItem.available >= Math.ceil(fullDate.advanceWidth) ? fullDate.text : shortDate.text
              }
            }

            MouseArea {
              anchors.fill: parent
              Accessible.role: Accessible.Button
              Accessible.name: "Open calendar and weather"
              Accessible.description: fullDate.text
              Accessible.onPressAction: hostPanel.openDateTime(true)
              cursorShape: Qt.PointingHandCursor
              onClicked: hostPanel.openDateTime(true)
              TapHandler { acceptedButtons: Qt.RightButton; onTapped: root.openSystemSettings(hostPanel.screen, "weather") }
            }
          }
        }
      }

      Row {
        id: rightWidgets

        anchors {
          right: parent.right
          rightMargin: root.hyprlandSession ? (hostPanel.width < 900 ? 12 : 28) : hostPanel.iconInset
          verticalCenter: parent.verticalCenter
        }
        spacing: hostPanel.width < 900 ? 8 : root.barMetrics.statusGap

        LucideIcon {
          readonly property string missing: [!root.audioService?.monitoringAvailable ? "microphone" : "",
            !root.webcamService?.monitoringAvailable ? "webcam" : ""].filter(Boolean).join(" and ")
          visible: missing !== ""
          width: root.barFontSize
          height: root.barFontSize
          source: root.icon("info")
          color: root.controlWarningText
          Accessible.role: Accessible.StatusBar
          Accessible.name: "Privacy monitoring unavailable: " + missing
          HoverHandler { id: privacyHover }
          Controls.ToolTip.visible: privacyHover.hovered
          Controls.ToolTip.text: Accessible.name
        }

        Item {
          height: root.barFontSize
          width: root.barFontSize
          visible: root.audioService?.microphoneInUse ?? false
          LucideIcon {
            anchors.fill: parent
            source: root.icon((root.audioService?.recordingMicrophonesMuted ?? false) ? "mic-off" : "mic")
            color: microphoneHint.visible || (hostPanel.audioOutputCenter?.visible && hostPanel.audioOutputCenter.trigger === microphoneHover.parent)
              ? root.controlPrimaryText : (root.audioService?.recordingMicrophonesMuted ?? false) ? root.muted : root.controlActiveIcon
          }
          MouseArea {
            id: microphoneHover
            anchors.fill: parent
            anchors.margins: -4
            Accessible.role: Accessible.Button
            Accessible.name: "Microphone in use by " + microphoneHint.applications.join(", ")
              + (microphoneHint.muted ? "; inputs muted" : "")
            Accessible.description: microphoneHint.deviceSummary + ". Open Sound to manage inputs."
            Accessible.onPressAction: hostPanel.openAudioOutput(true, microphoneHover.parent)
            cursorShape: Qt.PointingHandCursor
            hoverEnabled: true
            onClicked: hostPanel.openAudioOutput(true, microphoneHover.parent)
            TapHandler { acceptedButtons: Qt.RightButton; onTapped: root.openSystemSettings(hostPanel.screen, "audio", "microphone") }
          }
          PrivacyHint {
            id: microphoneHint
            controller: root
            panel: hostPanel
            trigger: microphoneHover
            title: "Microphone"
            iconName: (root.audioService?.recordingMicrophonesMuted ?? false) ? "mic-off" : "mic"
            applications: Array.from(new Set((root.audioService?.recordingApplications ?? []).map(application => application.name)))
            applicationDetails: {
              const details = Object.create(null)
              for (const application of root.audioService?.recordingApplications ?? []) {
                const device = application.inputDescription || application.inputName || "Unknown microphone"
                const label = device + (application.muted && !microphoneHint.muted ? " · Muted" : "")
                details[application.name] = details[application.name]
                  ? details[application.name] + "\n" + label : label
              }
              return details
            }
            muted: (root.audioService?.recordingMicrophonesMuted ?? false)
          }
        }

        LucideIcon {
          height: root.barFontSize
          width: root.barFontSize
          visible: root.webcamService?.inUse ?? false
          source: root.icon("webcam")
          color: root.controlActiveIcon
          Accessible.role: Accessible.StatusBar
          Accessible.name: "Webcam in use by " + (root.webcamService?.recordingApplications ?? []).join(", ")
          Accessible.description: webcamHint.deviceSummary
          MouseArea {
            id: webcamHover
            anchors.fill: parent
            anchors.margins: -4
            hoverEnabled: true
            acceptedButtons: Qt.NoButton
          }
          PrivacyHint {
            id: webcamHint
            controller: root
            panel: hostPanel
            trigger: webcamHover
            title: "Webcam"
            iconName: "webcam"
            applications: root.webcamService?.recordingApplications ?? []
            applicationDetails: root.webcamService?.applicationDevices ?? ({})
          }
        }

        OptionalModule {
          module: "OpenEffectsButton.qml"
          active: !!root.openEffectsService
          visible: instance?.available ?? false
          initialProperties: () => ({ controller: root, service: Qt.binding(() => root.openEffectsService) })
        }

        Item {
          height: root.barFontSize
          width: root.barFontSize
          id: networkWidget
          readonly property string summary: root.networkSummary(root.connectivity)
          LucideIcon {
            anchors.fill: parent
            source: root.icon(!root.connectivity ? "info" : !root.connectivity.wifiConnected && root.connectivity.ethernetConnected ? "ethernet-port"
              : LevelIcons.wifiStatus(root.connectivity))
            color: connectivityCenter.visible ? root.controlPrimaryText
              : root.connectivity && (root.connectivity.wifiConnected || root.connectivity.ethernetConnected) ? root.foreground : root.muted
          }

          SettingsHint {
            controller: root
            requested: networkTrigger.containsMouse && !networkTrigger.panelOpen
              && !root.preferences.value("desktop.hoverPreviews", true)
            text: networkWidget.summary
          }
          PanelTrigger {
            id: networkTrigger
            controller: root
            panelOpen: connectivityCenter.visible
            Accessible.role: Accessible.Button
            Accessible.name: "Network connections"
            Accessible.description: networkWidget.summary
            Accessible.onPressAction: hostPanel.openConnectivity(true)
            onEntered: { if (root.preferences.value("desktop.hoverPreviews", true)) hostPanel.previewAfterPause(this, () => hostPanel.openConnectivity()) }
            onExited: connectivityCenter.scheduleClose()
            onClicked: hostPanel.openConnectivity(true)
            TapHandler { acceptedButtons: Qt.RightButton; onTapped: root.openSystemSettings(hostPanel.screen,
              root.connectivity?.ethernetConnected && !root.connectivity.wifiConnected ? "network" : "wifi") }
          }
        }

        Item {
          id: vpnWidget
          height: root.barFontSize
          width: root.barFontSize
          LucideIcon {
            anchors.fill: parent
            source: root.icon("shield")
            color: vpnCenter.visible ? root.controlPrimaryText : root.foreground
          }
          PanelTrigger {
            controller: root
            panelOpen: vpnCenter.visible
            Accessible.role: Accessible.Button
            Accessible.name: "VPN and WireGuard"
            Accessible.onPressAction: hostPanel.openVpn(true)
            onEntered: { if (root.preferences.value("desktop.hoverPreviews", true)) hostPanel.previewAfterPause(this, () => hostPanel.openVpn()) }
            onExited: vpnCenter.scheduleClose()
            onClicked: hostPanel.openVpn(true)
            TapHandler { acceptedButtons: Qt.RightButton; onTapped: root.openSystemSettings(hostPanel.screen, "network", "vpn") }
          }
        }

        Item {
          height: root.barFontSize
          width: root.barFontSize
          id: bluetoothWidget
          readonly property string summary: root.bluetoothSummary(root.bluetooth)
          LucideIcon {
            anchors.fill: parent
            source: root.icon(!root.bluetooth?.bluetoothAvailable ? "info" : !root.bluetooth.bluetoothEnabled
              ? "bluetooth-off" : root.bluetooth.connectedBluetoothDevices.length ? "bluetooth-connected" : "bluetooth")
            color: !root.bluetooth ? root.muted : root.bluetooth.connectedBluetoothDevices.some(device => root.bluetooth.lowBattery(device))
              ? (bluetoothCenter.visible ? root.controlWarningText : Design.warningYellow) : bluetoothCenter.visible ? root.controlPrimaryText : root.bluetooth.connectedBluetoothDevices.length > 0 ? root.foreground : root.muted
          }
          SettingsHint {
            controller: root
            requested: bluetoothTrigger.containsMouse && !bluetoothTrigger.panelOpen
              && !root.preferences.value("desktop.hoverPreviews", true)
            text: bluetoothWidget.summary
          }
          PanelTrigger {
            id: bluetoothTrigger
            controller: root
            panelOpen: bluetoothCenter.visible
            Accessible.role: Accessible.Button
            Accessible.name: "Bluetooth"
            Accessible.description: bluetoothWidget.summary
            Accessible.onPressAction: hostPanel.openBluetooth(true)
            onEntered: { if (root.preferences.value("desktop.hoverPreviews", true)) hostPanel.previewAfterPause(this, () => hostPanel.openBluetooth()) }
            onExited: bluetoothCenter.scheduleClose()
            onClicked: hostPanel.openBluetooth(true)
            TapHandler { acceptedButtons: Qt.RightButton; onTapped: root.openSystemSettings(hostPanel.screen, "bluetooth") }
          }
        }

        Item {
          id: batteryWidget
          height: root.barFontSize
          width: root.batteryAvailable ? barBattery.width : height
          visible: root.batteryAvailable || root.powerProfileAvailable
          onVisibleChanged: if (!visible) batteryCenter.requestClose(true)
          readonly property color tint: batteryCenter.visible ? root.controlPrimaryText : root.foreground

          BatteryIcon {
            id: barBattery
            height: parent.height
            width: charging ? implicitWidth : height
            visible: root.batteryAvailable
            percentage: root.batteryPercentage
            controller: root
            charging: root.batteryState === "charging" || root.batteryState === "pending-charge"
            color: low ? (batteryCenter.visible ? root.controlWarningText : Design.warningYellow) : batteryWidget.tint
          }

          LucideIcon {
            anchors.fill: parent
            visible: !root.batteryAvailable
            source: root.icon("gauge")
            color: batteryWidget.tint
          }

          PanelTrigger {
            controller: root
            panelOpen: batteryCenter.visible
            Accessible.role: Accessible.Button
            Accessible.name: root.batteryAvailable ? "Battery " + root.batteryPercentage + "%"
              + (root.batteryState === "discharging" ? ", discharging"
                : root.batteryState === "charging" ? ", charging" : root.batteryState === "pending-charge" ? ", charging paused" : "")
              + (root.batteryTime ? ", " + root.batteryTime
                + (root.batteryState === "charging" ? " until full" : root.batteryState === "discharging" ? " remaining" : "") : "")
              : "Power profile: " + root.powerProfile
            Accessible.onPressAction: hostPanel.openBattery(true)
            onEntered: { if (root.preferences.value("desktop.hoverPreviews", true)) hostPanel.previewAfterPause(this, () => hostPanel.openBattery()) }
            onExited: batteryCenter.scheduleClose()
            onClicked: hostPanel.openBattery(true)
            TapHandler { acceptedButtons: Qt.RightButton; onTapped: root.openSystemSettings(hostPanel.screen, "power") }
          }
        }
        Item {
          id: gamepadWidget
          visible: gamepads.devices.length > 0 || gamepads.lostReadings
          width: gamepads.lostReadings ? root.barFontSize : gamepadReadings.implicitWidth
          height: root.barFontSize
          onVisibleChanged: if (!visible) gamepadCenter.requestClose(true)
          HeadphoneBatteryModule {
            id: gamepadReadings
            visible: !gamepads.lostReadings
            controller: root
            deviceIcon: "gamepad-2"
            devices: gamepads.devices
            showTooltip: false
          }
          LucideIcon {
            anchors.fill: parent
            visible: gamepads.lostReadings
            source: root.icon("gamepad-2")
            color: root.controlWarningText
          }
          PanelTrigger {
            controller: root
            panelOpen: gamepadCenter.visible
            Accessible.role: Accessible.Button
            Accessible.name: gamepads.lostReadings ? "Gamepad status unavailable"
              : "Gamepad details: " + gamepads.devices.map(device => device.name).join(", ")
            Accessible.onPressAction: hostPanel.openGamepads(true)
            onEntered: if (root.preferences.value("desktop.hoverPreviews", true)) hostPanel.previewAfterPause(this, () => hostPanel.openGamepads())
            onExited: gamepadCenter.scheduleClose()
            onClicked: hostPanel.openGamepads(true)
            TapHandler { acceptedButtons: Qt.RightButton; onTapped: root.openSystemSettings(hostPanel.screen, "gamepads") }
          }
        }
        OptionalModule {
          module: "HeadphoneBatteryModule.qml"
          initialProperties: () => ({
            controller: root,
            devices: Qt.binding(() => root.headsetService?.devices ?? [])
          })
        }

        Item {
          id: volumeWidget
          readonly property string summary: root.audioOutputSummary()
          readonly property string deviceIcon: root.audioAvailable && !root.audioMuted
            ? root.audioService.outputIcon(root.defaultAudioSink) : ""
          readonly property bool showDevice: ["headphones", "bluetooth", "monitor"].includes(deviceIcon)

          height: root.barFontSize
          width: root.barFontSize

          LucideIcon {
            id: outputIcon
            anchors.horizontalCenter: parent.horizontalCenter
            height: parent.height - (volumeWidget.showDevice ? 3 : 0)
            width: height
            source: root.icon(volumeWidget.showDevice ? volumeWidget.deviceIcon : root.audioIcon())
            color: hostPanel.audioOutputCenter?.visible && hostPanel.audioOutputCenter.trigger === volumeWidget
              ? root.controlPrimaryText : root.audioAvailable && !root.audioMuted ? root.foreground : root.muted
          }
          Item {
            visible: volumeWidget.showDevice && Number.isFinite(root.audioVolume) && root.audioVolume >= 0
            anchors.bottom: parent.bottom
            anchors.horizontalCenter: parent.horizontalCenter
            width: parent.width - 2
            height: 2
            Rectangle { anchors.fill: parent; radius: 1; color: outputIcon.color; opacity: 0.3 }
            Rectangle {
              height: parent.height
              width: parent.visible ? parent.width * Math.min(1, root.audioVolume / 100) : 0
              radius: 1
              color: outputIcon.color
            }
          }

          SettingsHint {
            controller: root
            requested: volumeTrigger.containsMouse && !hostPanel.audioOutputCenter?.visible
              && !root.preferences.value("desktop.hoverPreviews", true)
            text: volumeWidget.summary
          }
          PanelTrigger {
            id: volumeTrigger
            controller: root
            panelOpen: !!hostPanel.audioOutputCenter?.visible && hostPanel.audioOutputCenter.trigger === volumeWidget
            Accessible.role: Accessible.Button
            Accessible.name: "Select sound devices"
            Accessible.description: volumeWidget.summary
            Accessible.onPressAction: hostPanel.openAudioOutput(true)
            onEntered: { if (root.preferences.value("desktop.hoverPreviews", true)) hostPanel.previewAfterPause(this, () => hostPanel.openAudioOutput()) }
            onExited: {
              if (!audioLoader.pendingPin) audioLoader.pendingPin = null
              hostPanel.audioOutputCenter?.scheduleClose()
            }
            onClicked: hostPanel.openAudioOutput(true)
            TapHandler { acceptedButtons: Qt.RightButton; onTapped: root.openSystemSettings(hostPanel.screen, "audio") }
          }
        }

        Item {
          height: root.barFontSize
          width: root.barFontSize

          visible: !!root.notificationService
          id: bellWidget
          readonly property int popups: root.notificationService?.popup.length ?? 0
          readonly property int unread: root.notificationService?.unreadIds.size ?? 0
          readonly property string summary: [
            popups + (popups === 1 ? " active notification" : " active notifications") + " · " + unread + " unread in history",
            root.notificationService?.dndScheduleStatus
          ].filter(Boolean).join("\n")
          SettingsHint {
            controller: root
            requested: bellTrigger.containsMouse && !bellTrigger.panelOpen
              && !root.preferences.value("desktop.hoverPreviews", true)
            text: "Do Not Disturb " + (root.doNotDisturb ? "on" : "off") + " · Click to toggle\n"
              + bellWidget.summary + "\nHistory: Super+Ctrl+N"
          }
          LucideIcon {
            anchors.fill: parent
            source: root.icon(root.doNotDisturb ? "bell-off" : "bell")
            color: root.doNotDisturb ? root.controlActiveIcon : hostPanel.notificationCenter?.visible ? root.controlPrimaryText : root.foreground
          }

          Rectangle {
            anchors {
              right: parent.right
              top: parent.top
            }
            border.color: root.controlSurfaceBorder
            border.width: 1
            color: root.urgent
            height: 6
            radius: 3
            visible: (root.notificationService?.popup.length ?? 0) > 0
            width: 6
            z: 1
          }

          PanelTrigger {
            id: bellTrigger
            property bool dndAtPress: false
            controller: root
            panelOpen: !!hostPanel.notificationCenter?.visible
            Accessible.role: Accessible.CheckBox
            Accessible.checkable: true
            Accessible.checked: root.doNotDisturb
            Accessible.name: "Toggle Do Not Disturb"
            Accessible.description: bellWidget.summary
            Accessible.onPressAction: root.toggleDoNotDisturb()
            onEntered: {
              if (root.preferences.value("desktop.hoverPreviews", true))
                hostPanel.previewAfterPause(this, () => hostPanel.showNotifications())
            }
            onExited: hostPanel.notificationCenter?.scheduleClose()
            onPressed: dndAtPress = root.doNotDisturb
            onClicked: if (dndAtPress === root.doNotDisturb) root.toggleDoNotDisturb()
            TapHandler { acceptedButtons: Qt.RightButton; onTapped: root.openSystemSettings(hostPanel.screen, "notifications") }
          }
        }

        LucideIcon {
          height: root.barFontSize
          visible: controlLoader.status !== Loader.Error
          source: root.icon("sliders")
          width: root.barFontSize
          color: hostPanel.controlCenter?.visible
            ? root.controlPrimaryText : root.foreground

          PanelTrigger {
            id: controlTrigger
            controller: root
            panelOpen: !!hostPanel.controlCenter?.visible
            Accessible.role: Accessible.Button
            Accessible.name: "Control Center"
            Accessible.onPressAction: hostPanel.openControlCenter()
            onEntered: {
              if (root.preferences.value("desktop.hoverPreviews", true)) hostPanel.previewAfterPause(this, () => hostPanel.openControlCenter())
              else if (hostPanel.controlCenter?.visible) hostPanel.controlCenter.resumeHover()
            }
            onExited: {
              controlLoader.pendingOpen = false
              hostPanel.requestHoverClose()
            }
            onClicked: hostPanel.openControlCenter()
            TapHandler { acceptedButtons: Qt.RightButton; onTapped: root.openSystemSettings(hostPanel.screen, "system") }
          }
        }
      }
    }
  }
}
