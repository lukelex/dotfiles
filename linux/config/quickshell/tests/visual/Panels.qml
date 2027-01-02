pragma ComponentBehavior: Bound
import QtQuick
import QtTest
import "../../DesignTokens.js" as Design

TestCase {
  id: test
  name: "Panels"
  width: 700
  height: 1060
  visible: true
  when: windowShown
  property bool dark: true
  property bool empty: false
  property bool problem: false
  property string powerState: "discharging"
  property int screenWidth: 456
  property bool applyingBrightness: false
  property var brightnessRequests: []
  property int nightRequests: 0
  property string quickRequest: ""
  QtObject { id: firstSink }
  QtObject { id: secondSink }
  property bool replacedSink: false
  property var volumeEdits: []
  property string micState: ""
  readonly property var theme: Object.assign({}, Design.palette(dark), {
    icon: name => Qt.resolvedUrl("icons/" + name + ".svg"),
    fontFamily: Design.typography.family, currentDate: new Date(2026, 11, 27, 14, 32),
    preferences: { value: (key, fallback) => fallback }, doNotDisturb: problem,
    toggleDoNotDisturb: () => test.quickRequest = "dnd",
    connectivity: network, vpnService: vpn,
    darkMode: dark, keepAwake: problem, brightnessBusy: problem || applyingBrightness, brightness: empty ? NaN : 72,
    themeBusy: problem, keepAwakeBusy: problem,
    toggleTheme: () => test.quickRequest = "darkMode",
    toggleKeepAwake: () => test.quickRequest = "keepAwake",
    lockScreen: () => test.quickRequest = "lock",
    openSystemSettings: (screen, section, field) => test.quickRequest = screen !== panel.screen
      ? "wrong screen" : section === "weather" && field ? field : "settings",
    setBrightness: value => {
      test.brightnessRequests.push(value)
      test.applyingBrightness = true
    },
    nightModeAvailable: !empty, nightModeEnabled: dark, idleLockStatus: "Idle lock: 10 min",
    nightModeBusy: problem, nightModeError: dataNightError ? "Could not confirm Night mode." : "",
    toggleNightMode: () => test.nightRequests++,
    cpuUsage: empty ? NaN : 21, cpuTemperatureAvailable: !empty, cpuTemperature: 54,
    memoryTotalGib: empty ? 0 : 32, memoryUsedGib: 12, memoryPercentage: 37.5,
    diskUsage: empty ? null : problem ? { usedGib: 120000, totalGib: 128000 } : { usedGib: 450, totalGib: 512 },
    loadAverage: empty ? NaN : 0.42,
    gpuUsage: empty ? NaN : 35, gpuTemperatureAvailable: !empty, gpuTemperature: 58,
    snapshot: { profiles: empty ? [] : [{ name: "Office", uuid: "work", vpn: true,
      active: problem, activation: problem ? "/active/1" : "", pending: false }] },
    run: (action, args) => test.tunnel = [action, args.uuid, args.activation].join(":"),
    notificationService: notices, batteryAvailable: !empty, batteryPercentage: problem ? 12 : 76,
    batteryState: powerState, batteryTime: "4 hr 32 min",
    batteryRateAvailable: !problem, batteryWatts: 8.4, batteryCapacity: 60, batteryEnergy: 45.6,
    batteryHealthAvailable: true, batteryHealth: 94, powerProfileAvailable: true, powerProfile: "balanced",
    powerProfileChoices: ["power-saver", "balanced", "performance"], powerProfileDegradation: "",
    powerService: { requestedProfile: problem ? "performance" : "", panelBusy: false, onBattery: powerState === "discharging",
      panelData: { device: "sample", limit: 80, limited: true,
        input: { watts: 24, limit: 65 },
        samples: Array.from({ length: 60 }, (_, i) => [-i * 30, 7 + 3 * Math.sin(i), powerState === "charging" ? 1 : 2]) } },
    audioAvailable: !empty, audioIcon: () => "volume-2", audioMuted: problem, audioVolume: 64,
    defaultAudioSink: replacedSink ? secondSink : firstSink,
    toggleAudio: () => test.quickRequest = "output",
    toggleMicrophone: () => test.quickRequest = "input",
    setAudioVolume: value => test.volumeEdits.push(value),
    microphoneAvailable: !empty, microphoneMuted: micState === "muted", defaultMicrophone: null, microphoneVolume: 42,
    audioControlError: "", microphoneControlError: problem ? "Could not confirm the microphone adjustment." : ""
  })
  readonly property var audio: ({
    panelOpened: () => {}, panelClosed: () => {}, refresh: () => {}, loading: false,
    errorTarget: problem ? "sink" : "", error: problem ? "Could not switch output device." : "",
    defaultSink: "hp", defaultSource: "mic", pendingSource: "", pendingSink: "", busy: false,
    outputs: empty ? [] : [{ name: "hp", description: "Wireless headphones", bus: "bluetooth" },
      { name: "usb", description: "USB monitor" }],
    inputs: empty ? [] : [{ name: "mic", description: "Built-in microphone" }],
    playbackApplications: empty ? [] : [{ name: "Browser", outputName: "hp", outputDescription: "Headphones" },
      { name: "Player", outputName: "hp", outputDescription: "Headphones" },
      { name: "Calls", outputName: "usb", outputDescription: "USB monitor" }],
    recordingApplications: empty ? [] : [{ name: "Calls", inputName: "mic", inputDescription: "Built-in microphone",
      muted: micState === "muted" }, ...(problem ? [{ name: "Calls", inputName: "desk", inputDescription: "Desk microphone", muted: true }] : [])],
    microphoneNodes: empty ? [] : [{}], allMicrophonesMuted: micState === "muted",
    allMicrophonesMuteRequested: !!micState,
    microphoneMuteError: micState === "mute-error" ? "Could not confirm that all microphones are muted." : "",
    muteAllMicrophones: () => test.quickRequest = "all"
  })
  QtObject {
    id: home
    property string name: "Home network"
    property bool connected: true
    property var device: ({ name: "wifi0" })
    property real signalStrength: 0.82
  }
  property string tunnel: ""
  property string selectedVpn: ""
  property string vpnState: ""
  property string vpnAction: ""
  readonly property var vpn: ({
    recentLocations: ["Sweden", "Canada", "United_States"],
    locations: vpnState === "locations" ? [] : ["Sweden", "United_States"],
    selectLocation: location => test.selectedVpn = location,
    connectLocation: location => test.vpnAction = location,
    refreshLocations: () => test.vpnAction = "locations",
    refresh: () => test.vpnAction = "status",
    installed: !empty, busy: vpnState === "pending", connected: vpnState === "edited", statusKnown: !problem,
    pending: vpnState === "pending", requestedConnected: true, requestedLocation: "United_States",
    refreshing: false, destinationEdited: vpnState === "edited",
    statusText: problem ? "Status unavailable" : vpnState === "edited" ? "Connected / Sweden" : "Disconnected",
    error: "", locationsError: vpnState === "locations" ? "Could not load destinations." : "",
    statusError: problem ? "Check the NordVPN daemon." : "",
    selectedLocation: ["edited", "pending"].includes(vpnState) ? "United_States" : "",
    locationOptions: [{ value: "", label: "Recommended" }, { value: "United_States", label: "United States" }]
  })
  property string joined: ""
  QtObject {
    id: officeNetwork
    property string name: "Office"
    property real signalStrength: 0.65
    property var device: ({ name: "wifi0" })
    property int state: -1
    property bool connected: false
  }
  readonly property var network: ({
    connectDiscoveredNetwork: (entry, password) => {
      if (password === "fixture123") test.joined = entry.name
      return true
    },
    discoveredNetworks: empty ? [] : [{ name: "Cafe", signalStrength: 0.85, device: { name: "wifi0" } }],
    wifiCanConnectDiscovered: () => true, wifiNeedsPassphrase: () => true,
    internetStatus: problem ? "Sign-in required" : empty ? "Offline" : "Internet connected",
    wifiConnected: !empty, wifiSsid: "Home network", wifiAvailable: true, wifiHardwareEnabled: true,
    wifiEnabled: !empty, wifiStrength: 0.82, wifiConnecting: false, ethernetBusy: false, ethernetError: "",
    wifiError: problem ? "Connection failed." : "", wifiErrorNetwork: problem ? officeNetwork : null,
    activeNetwork: empty ? null : home, _wiredDevices: [],
    ethernetStatus: () => "No Ethernet adapter", connectionSpeed: () => 100,
    formatSpeed: () => "123.4 KiB/s", savedNetworks: empty ? [] : [home, officeNetwork,
      { name: "Guest", signalStrength: 0.35, device: { name: "wifi0" }, state: -1, connected: false }]
  })
  readonly property var weather: ({
    units: problem ? "imperial" : "metric",
    available: !empty, stale: problem, city: "London", country: "UK", temperature: 14, feelsLike: 12,
    low: problem ? -12 : 8, high: problem ? 103 : 18,
    locationMode: problem ? "fixed" : "automatic",
    precipitationProbability: problem ? null : 40,
    precipitationHour: problem ? null : 20,
    updatedAt: empty ? 0 : theme.currentDate.getTime() / 1000 - (problem ? 7200 : 240),
    humidity: problem ? null : 50, wind: problem ? 0 : 3, conditionIcon: "cloud-sun", description: "Partly cloudy", loading: false,
    retryAfter: 0, error: problem ? "Refresh failed" : "", refresh: () => {},
    forecast: [28, 29, 30].map(day => ({ date: "2026-12-" + day, condition: "Cloudy", icon: "cloud-sun",
      precipitationProbability: [0, problem ? null : 30, 80][day - 28],
      low: problem && day === 29 ? -12 : 6, high: problem && day === 30 ? 103 : 14 }))
  })
  QtObject {
    id: notices
    property bool longText: false
    property int lastRead: 0
    function markRead(id) { lastRead = id }
    function appKey(record) { return record.appName.toLowerCase() }
    property var temporaryMutes: test.problem ? [{ key: "mail", name: "Mail", until: now + 1800000 }] : []
    property int duration: 0
    function muteApplication(key, minutes) { if (key === "mail") duration = minutes }
    property bool reduceMotion: true
    property bool notificationSoundsMuted: false
    function setNotificationSoundsMuted(value) { notificationSoundsMuted = value }
    property bool scheduledDndActive: test.problem
    property bool allowCriticalDuringDnd: true
    property string dndScheduleStatus: test.problem ? "Quiet hours active" : ""
    property double now: test.theme.currentDate.getTime()
    property var activationPendingId: null
    property var activationErrorId: null
    property string activationError: ""
    property var live: ({})
    property var clearedHistory: []
    function undoClearHistory() { clearedHistory = [] }
    property bool read: false
    property var unreadIds: new Set(test.empty || read ? [] : [1, 2])
    property var history: test.empty ? [] : [1, 2, 3].map(id => ({ id, appName: id === 1 ? "Browser"
      : longText ? "Mail and calendar for the engineering department" : "Mail",
      summary: id === 1 ? (longText ? "Download complete: all project documents and supporting material are ready to review in the shared folder" : "Download complete") : "New message",
      body: id === 1 ? "Report.pdf" : "Hello",
      time: now - id * 60000, urgency: test.problem && id === 1 ? "critical" : "normal" }))
    property var historyGroups: test.empty ? [] : [{ key: "app", records: history.slice(0, 1) }, { key: "mail", records: history.slice(1) }]
    function iconFor(record) { return { kind: "lucide", source: "bell" } }
    function timeAgo(record) { return "2m" }
    function exactTime(record) { return "14:30" }
    function canActivate(record) { return false }
    function displayBody(record) { return record.body }
  }
  Item {
    id: panel
    function cancelHoverClose() {}
    function requestHoverClose() {}
    property var notificationCenter: notices
    property bool historyPinned: false
    function showNotifications(pin) { historyPinned = pin }
    property var previewWindow: null
    MouseArea { id: trigger }
    property Item contentItem: canvas
    width: test.screenWidth
    height: 40
    property var screen: ({ width, height: test.height })
  }
  Rectangle {
    id: canvas
    color: test.theme.controlBackground
    radius: Design.radius.panel
  }
  QtObject {
    id: zones
    property string currentZone: "Europe/London"
    property string suggestedZone: ""
    property string error: ""
    property bool checking: false
    property bool applying: false
    property string result: ""
    function accept() { result = suggestedZone }
    function reject() { result = "keep" }
  }
  function test_timezone_data() {
    const cases = []
    for (const palette of ["light", "dark"])
      for (const size of [300, 370])
        cases.push({ tag: ["Timezone", palette, size].join("-"), palette, size })
    return cases
  }
  function test_timezone(data) {
    failOnWarning(/.*/)
    dark = data.palette === "dark"
    zones.suggestedZone = "America/Argentina/Buenos_Aires"
    zones.result = ""
    canvas.width = data.size
    const component = Qt.createComponent("../../TimezonePrompt.qml")
    compare(component.status, Component.Ready, component.errorString())
    const prompt = createTemporaryObject(component, canvas, {
      controller: theme, service: zones, x: 16, y: 16, width: data.size - 32
    })
    waitForRendering(canvas, 250)
    canvas.height = prompt.implicitHeight + 32
    waitForRendering(canvas, 250)
    const zone = findChild(prompt, "suggested")
    verify(zone.paintedWidth <= zone.width + 1 && !zone.truncated)
    grabImage(canvas).save(data.tag + ".png")
    const change = findChild(prompt, "change")
    mousePress(change)
    verify(change.pressed)
    zones.suggestedZone = "Asia/Tokyo"
    mouseRelease(change)
    compare(zones.result, "")
    zones.checking = true
    verify(!change.enabled)
    zones.checking = false
    waitForRendering(canvas, 250)
    mouseClick(change)
    compare(zones.result, "Asia/Tokyo")
    zones.applying = true
    verify(!change.enabled && !findChild(prompt, "keep").enabled)
    prompt.forceActiveFocus()
    keyClick(Qt.Key_Escape)
    compare(zones.result, "Asia/Tokyo")
    zones.applying = false
    keyClick(Qt.Key_Escape)
    compare(zones.result, "keep")
  }
  function test_privacy_data() {
    const rows = []
    for (const palette of ["dark", "light"])
      for (const size of [240, 300])
        for (const state of ["webcam", "mixed", "muted"])
          rows.push({ tag: ["Privacy", palette, size, state].join("-"), palette, size, state })
    return rows
  }
  function test_privacy(data) {
    failOnWarning(/.*/)
    dark = data.palette === "dark"
    screenWidth = data.size + 24
    const camera = data.state === "webcam"
    const muted = data.state === "muted"
    const apps = camera ? ["Calls"] : ["Calls", "Browser"]
    const devices = camera ? { Calls: "Desk camera · /dev/video0" }
      : { Calls: "Built-in microphone", Browser: "USB headset" + (muted ? "" : " · Muted") }
    const component = Qt.createComponent("../../PrivacyHint.qml")
    compare(component.status, Component.Ready, component.errorString())
    const hint = createTemporaryObject(component, test, {
      controller: theme, panel, trigger: trigger, title: camera ? "Webcam" : "Microphone",
      iconName: camera ? "webcam" : muted ? "mic-off" : "mic", muted,
      applications: apps, applicationDetails: devices
    })
    hint.shown = true
    canvas.width = hint.width
    waitForRendering(canvas, 250)
    canvas.height = hint.height
    waitForRendering(canvas, 250)
    compare(labels(canvas, camera ? "1 app" : "2 apps").length, 1)
    compare(labels(canvas, "All active inputs muted").length, muted ? 1 : 0)
    for (const app of apps) {
      verify(hint.deviceSummary.includes(devices[app]))
      const detail = labels(canvas, devices[app])[0]
      verify(detail.mapToItem(canvas, 0, detail.height).y <= canvas.height)
    }
    grabImage(canvas).save(data.tag + ".png")
    hint.applications = []
    verify(!hint.visible)
  }
  property bool dataNightError: false
  function test_render_data() {
    const rows = []
    for (const type of ["VPN", "Power", "Sound", "Network", "Today", "Notifications", "Gamepads", "Control"])
      for (const palette of ["light", "dark"])
        for (const size of type === "Today" ? [300, 432, 640] : ["Control", "Notifications"].includes(type) ? [300, 360, 432] : [300, 432])
          for (const state of ["normal", "empty", "problem", ...(type === "Power" ? ["charging", "pending-charge"]
            : type === "VPN" ? ["edited", "pending", "locations"] : type === "Gamepads" ? ["failed", "receiver"]
            : type === "Sound" ? ["muting", "muted", "mute-error"]
            : type === "Control" ? ["night-error"] : type === "Notifications" ? ["long"] : [])])
            rows.push({ tag: [type, palette, size, state].join("-"), type, size, palette, state })
    return rows
  }
  function labels(item, text) {
    if (!item.visible) return []
    let matches = item.text === text ? [item] : []
    for (const child of item.children)
      matches = matches.concat(labels(child, text))
    return matches
  }
  property int toggles: 0
  property string trayAction: ""
  property int padChecks: 0
  QtObject {
    id: menuApp
    property string id: "app0"
    property string title: ""
    property string icon: ""
    property int status: 0
    property bool onlyMenu: false
    property bool hasMenu: true
    property QtObject menu: QtObject {}
    function activate() { test.trayAction = "activate" }
    function secondaryActivate() { test.trayAction = "secondary" }
  }
  component Player: QtObject {
    required property string identity
    property string dbusName: identity
    property bool ready: true
    property bool canControl: true
    property bool isPlaying: false
    property string trackTitle: "Evening playlist"
    property string trackArtist: "Local library"
    property string trackArtUrl: ""
    property bool canTogglePlaying: true
    property bool canGoPrevious: true
    property bool canGoNext: true
    property bool canSeek: true
    property bool positionSupported: !test.problem
    property bool lengthSupported: !test.problem
    property int length: 200
    property int position: 85
    signal trackChanged()
    function togglePlaying() { test.toggles++ }
  }
  Player { id: music; identity: "Music"; isPlaying: test.problem }
  Player { id: browser; identity: "Browser"; isPlaying: true }
  function test_render(data) {
    failOnWarning(/.*/)
    notices.read = false
    notices.longText = data.state === "long"
    notices.lastRead = 0
    notices.notificationSoundsMuted = data.type === "Notifications" && data.state === "problem"
    dark = data.palette === "dark"
    empty = data.state === "empty"
    problem = data.state === "problem"
    micState = data.type === "Sound" && data.state.startsWith("mut") ? data.state : ""
    dataNightError = data.state === "night-error"
    vpnState = data.type === "VPN" ? data.state : ""
    powerState = ["charging", "pending-charge"].includes(data.state) ? data.state : "discharging"
    screenWidth = data.size + 24
    if (data.type === "Control") {
      const tray = Qt.createComponent("../../Quickshell/Services/SystemTray/TrayFixture.qml")
      compare(tray.status, Component.Ready, tray.errorString())
      const fixture = createTemporaryObject(tray, test)
      fixture.setItems(Array.from({ length: empty ? 0 : problem ? 28 : 4 }, (_, index) => index === 0 ? menuApp : ({
        id: "app" + index, title: "App " + index, tooltipTitle: "", tooltipDescription: "",
        status: index % 3, onlyMenu: false, icon: theme.icon(["bell", "moon", "wifi", "globe"][index % 4]),
        activate: () => test.trayAction = "activate", secondaryActivate: () => test.trayAction = "secondary"
      })))
    }
    const media = Qt.createComponent("../../Quickshell/Services/Mpris/PlayerFixture.qml")
    compare(media.status, Component.Ready, media.errorString())
    const player = createTemporaryObject(media, test)
    toggles = 0
    player.setPlayers(empty ? [] : problem ? [music, browser] : [music])
    const types = {
      Control: ["ControlCenter", { trigger: trigger }],
      Gamepads: ["StatusCenter", { title: "Gamepads", controlsModule: "GamepadDetails.qml", settingsPage: "gamepads",
        service: { available: data.state !== "failed", reading: false, refresh: () => test.padChecks++,
          devices: empty || data.state === "failed" ? [] : data.state === "receiver"
          ? [{ id: "sample", name: "Wireless controller", connection: "2.4 GHz USB receiver", hardwareId: "2dc8:3013", percentage: null }]
          : [{ id: "sample", name: "Wireless controller", connection: "Bluetooth",
          percentage: problem ? 8 : 74, charging: false }] } }],
      VPN: ["StatusCenter", { title: "VPN", controlsModule: "VpnPanel.qml", settingsPage: "network", settingsField: "vpn", service: vpn }],
      Power: ["StatusCenter", { title: "Power", controlsModule: "PowerControls.qml", settingsPage: "power", service: theme.powerService }],
      Network: ["ConnectivityCenter", { service: network }],
      Sound: ["AudioOutputCenter", { service: audio }],
      Notifications: ["NotificationCenter", { service: notices }],
      Today: ["TodayCenter", { weather, quote: { available: true, loading: false, retryAfter: 0, error: "",
        quote: "A quiet moment before the day begins.", refresh: () => {} } }]
    }
    const [name, options] = types[data.type]
    const component = Qt.createComponent("../../" + name + ".qml")
    compare(component.status, Component.Ready, component.errorString())
    const controller = ["Control", "Sound"].includes(data.type) ? Qt.binding(() => test.theme) : theme
    const popup = createTemporaryObject(component, test, Object.assign({ controller, panel }, options))
    verify(!!popup)
    if (data.type === "Control") popup.requestOpen()
    else popup.requestOpen(true)
    if (data.type === "Gamepads" && empty)
      tryVerify(() => labels(canvas, "No gamepads connected").length === 1, 500)
    else tryVerify(() => popup.height > 90, 500)
    waitForRendering(canvas, 250)
    canvas.width = popup.width
    waitForRendering(canvas, 250)
    canvas.height = popup.height
    if (data.type === "Control") {
      // The tray grid reflows when the outer scrollbar releases its gutter.
      waitForRendering(canvas, 250)
      canvas.height = popup.height
    }
    compare(canvas.width, data.size)
    verify(canvas.height <= height)
    waitForRendering(canvas, 250)
    if (data.type === "Power" && !empty) {
      if (powerState === "discharging") {
        const now = labels(canvas, problem ? "Now Unavailable" : "Now 8.4 W")[0]
        verify(now && !now.truncated)
        compare(labels(canvas, "Charger input").length, 0)
        if (problem) compare(labels(canvas, "Switching to Performance…").length, 1)
      } else {
        compare(labels(canvas, "24.0 W").length, 1)
        compare(labels(canvas, powerState === "charging" ? "15.6 W" : "Charging paused · 80% limit").length, 1)
      }
    }
    if (data.type === "Control") {
      compare(labels(canvas, "System").length, 1)
      const disk = labels(canvas, "Disk (/)")[0]
      const metric = disk.parent.parent
      if (empty) {
        compare(metric.Accessible.name, "Disk (/): Unavailable")
        compare(metric.height, disk.parent.height)
      } else {
        const value = labels(canvas, problem ? "120000.0 / 128000.0 GiB" : "450.0 / 512.0 GiB")[0]
        const point = value.mapToItem(disk, 0, 0)
        verify(point.y >= disk.height || point.x >= disk.width)
        verify(value.paintedWidth <= value.width + 1)
        compare(metric.stacked, problem && data.size === 300)
      }
      compare(labels(canvas, "System tray").length, empty ? 0 : 1)
      if (problem) compare(labels(canvas, "28 items").length, 1)
      compare(canvas.height, popup.height)
      if (!empty) compare(labels(canvas, "Load (1m)  0.42").length, 1)
    }
    if (data.type === "Gamepads" && data.state === "failed") {
      compare(labels(canvas, "Gamepad status unavailable").length, 1)
      compare(labels(canvas, "No gamepads connected").length, 0)
      padChecks = 0
      mouseClick(findChild(canvas, "retryGamepads"))
      compare(padChecks, 1)
    } else if (data.type === "Gamepads" && data.state === "receiver") {
      compare(labels(canvas, "Connect over Bluetooth to check the charge.").length, 1)
      for (const text of ["Battery: Unavailable", "2.4 GHz USB receiver"])
        compare(labels(canvas, text)[0].lineCount, 1)
    } else if (data.type === "Gamepads" && !empty) {
      compare(labels(canvas, "Wireless controller").length, 1)
      compare(labels(canvas, problem ? "Battery: 8% · Low" : "Battery: 74%").length, 1)
    }
    if (data.type === "Notifications" && empty) verify(canvas.height < 200)
    if (data.type === "Notifications" && !empty) {
      verify(!labels(canvas, "Notifications")[0].truncated)
      if (problem) {
        const status = "2 unread · Quiet hours active" + (data.size === 300 ? " · Sounds muted" : "")
        compare(labels(canvas, status).length, 1)
      }
      for (const title of ["Do not disturb", "Mute sounds", "Clear all"]) {
        const controls = labels(canvas, title).filter(item => item.truncated !== undefined)
        compare(controls.length, data.size === 300 ? 0 : 1)
        if (controls.length) verify(!controls[0].truncated)
      }
      compare(labels(canvas, "Show more").length, notices.longText ? 1 : 0)
      const sender = labels(canvas, "Browser")[0]
      const age = labels(canvas, "2m")[0]
      verify(!sender.truncated && age.mapToItem(sender, 0, 0).x >= sender.width)
    }
    if (data.type === "Network" && !empty) {
      const add = findChild(canvas, "addHiddenNetwork")
      verify(add.visible && add.mapToItem(canvas, 0, 0).y < 52)
      compare(add.text, data.size === 300 ? "" : "Hidden network…")
      compare(add.Accessible.name, "Add hidden Wi-Fi network…")
      compare(labels(canvas, "Cafe").length, 1)
      compare(labels(canvas, "Home network").length, 1)
      const quality = labels(canvas, "Excellent")
      compare(quality.length, 1)
      verify(!quality[0].truncated)
      const office = labels(canvas, "Office")[0]
      const signal = labels(canvas, "Good")[0]
      verify(Math.abs(office.mapToItem(signal, 0, 0).y) < 4)
      if (problem) {
        const failure = labels(canvas, network.wifiError)
        compare(failure.length, 1)
        verify(failure[0].mapToItem(office, 0, 0).y >= office.height)
        verify(failure[0].mapToItem(labels(canvas, "Guest")[0], 0, failure[0].height).y <= 0)
      }
    }
    if (data.type === "Sound") {
      compare(labels(canvas, "64%").length, empty ? 0 : 1)
      compare(labels(canvas, "Playing · USB monitor").length, empty ? 0 : 1)
      if (!empty) {
        compare(findChild(canvas, "audioRoute:usb:Calls").Accessible.name, "Calls, playing through USB monitor")
        compare(findChild(canvas, "audioRoute:mic:Calls").Accessible.name,
          (micState === "muted" ? "Calls (muted)" : "Calls") + ", recording from Built-in microphone")
        if (problem) compare(findChild(canvas, "audioRoute:desk:Calls").Accessible.name,
          "Calls (muted), recording from Desk microphone")
      }
      if (problem) {
        const mic = labels(canvas, "Built-in microphone")[0]
        verify(labels(canvas, audio.error)[0].mapToItem(mic, 0, 0).y < 0)
        verify(labels(canvas, theme.microphoneControlError)[0].mapToItem(mic, 0, 0).y > 0)
      }
    }
    if (data.type === "Today" && !empty) {
      const forecast = findChild(canvas, "forecast:2026-12-28")
      compare(labels(canvas, "Forecast · low / high").length, 0)
      for (const day of [28, 29, 30]) {
        const row = findChild(canvas, "forecast:2026-12-" + day)
        const weekday = findChild(row, "forecastWeekday")
        const condition = findChild(row, "forecastCondition")
        const low = findChild(row, "forecastLow")
        const high = findChild(row, "forecastHigh")
        const chance = findChild(row, "forecastPrecipitation")
        compare(low.mapToItem(row, 0, 0).y < high.mapToItem(row, 0, 0).y, data.size !== 432)
        compare(chance.text, ["0%", problem ? "—" : "30%", "80%"][day - 28])
        verify(chance.mapToItem(row, 0, 0).y > high.mapToItem(row, 0, 0).y)
        compare(row.y, forecast.y)
        verify(Math.abs(row.x - forecast.x - (day - 28) * forecast.width) < 1)
        verify(weekday.y + weekday.height <= condition.y)
        verify(Math.abs(condition.x + condition.width / 2 - row.width / 2) < 1)
        for (const arrow of [low, high]) {
          const pos = arrow.parent.mapToItem(row, 0, 0)
          verify(pos.y >= condition.y + condition.height)
          verify(pos.x >= -1 && pos.x + arrow.parent.width <= row.width + 1)
        }
        verify(low.source.toString().endsWith("arrow-down.svg") && low.color.b > low.color.r)
        verify(high.source.toString().endsWith("arrow-up.svg") && high.color.r > high.color.b)
      }
      const unit = problem ? "°F" : "°C"
      compare(forecast.Accessible.name, "Monday, 28 December · Cloudy, low 6" + unit + ", high 14" + unit
        + ", Highest chance of precipitation: 0%")
      const todayRain = findChild(canvas, "todayPrecipitation")
      compare(todayRain.Accessible.name, problem ? "Today, Remaining precipitation probability unavailable"
        : "Today, Highest remaining chance of precipitation: 40% during the hour starting 20:00 in London")
      compare(findChild(todayRain, "forecastPrecipitation").text, problem ? "—" : "40%")
      verify(todayRain.x + todayRain.width <= todayRain.parent.width + 1)
      const todayRange = findChild(canvas, "todayRange")
      compare(todayRange.Accessible.name, "Today, low " + weather.low + unit + ", high " + weather.high + unit)
      verify(todayRange.visible && todayRange.width <= todayRange.parent.width)
      compare(labels(canvas, "Evening playlist").length, problem ? 2 : 1)
      compare(labels(canvas, problem ? "Last updated 2 h ago" : "Updated 4 min ago").length, 1)
    }
    if (data.type === "Today" && empty) {
      compare(labels(canvas, "Weather unavailable").length, 1)
      const retry = findChild(canvas, "weatherRetry")
      verify(retry.visible && retry.enabled)
      compare(retry.text, "Retry")
    }
    grabImage(canvas).save(data.tag + ".png")
    if (data.type === "Today" && empty) {
      const edit = findChild(canvas, "weatherLocation")
      verify(!edit.visible)
      for (const [failure, message, target] of [
        ["cityNotFound", "Location not found", "weather.city"],
        ["automaticLocation", "Couldn't determine location", "weather.locationMode"],
        ["provider", "Couldn't update weather", ""]
      ]) {
        popup.weather = Object.assign({}, weather, { failure })
        waitForRendering(canvas, 250)
        compare(labels(canvas, message).length, 1)
        compare(edit.visible, !!target)
        if (target) {
          const retry = findChild(canvas, "weatherRetry")
          const initial = edit.mapToItem(canvas, 0, 0)
          const width = retry.width
          for (const retryAfter of [60, 9, 0]) {
            popup.weather = Object.assign({}, weather, { failure, retryAfter })
            waitForRendering(canvas, 250)
            compare(retry.width, width)
            compare(edit.mapToItem(canvas, 0, 0), initial)
          }
          mouseClick(edit)
          compare(quickRequest, target)
        }
      }
    }
    if (data.type === "Sound" && !empty) {
      const all = findChild(canvas, "muteAllInputs")
      const canMute = !micState || micState === "mute-error"
      compare(all.enabled, canMute)
      compare(all.text, micState === "mute-error" ? "Retry muting all" : micState === "muting"
        ? "Muting all microphones…" : micState === "muted" ? "All microphones muted" : "Mute all microphones")
      quickRequest = ""
      mouseClick(all)
      compare(quickRequest, canMute ? "all" : "")
      const mute = findChild(canvas, "mute:Output")
      quickRequest = ""
      mousePress(mute)
      replacedSink = true
      mouseRelease(mute)
      compare(quickRequest, "")
      mouseClick(mute)
      compare(quickRequest, "output")
      replacedSink = false
      const level = findChild(canvas, "volume:Output")
      volumeEdits = []
      mousePress(level, level.width / 2, 18)
      mouseMove(level, level.width / 4, 18)
      verify(volumeEdits.length > 0)
      const applied = volumeEdits.length
      replacedSink = true
      mouseMove(level, level.width - 4, 18)
      mouseRelease(level, level.width - 4, 18)
      compare(volumeEdits.length, applied)
      compare(level.value, 64)
      mouseClick(level, level.width / 2, 18)
      verify(volumeEdits.length > applied)
      replacedSink = false
      findChild(canvas, "mute:Microphone").forceActiveFocus()
      keyClick(Qt.Key_Enter)
      compare(quickRequest, "input")
      const output = findChild(canvas, "audioPicker:Output")
      const mic = findChild(canvas, "audioPicker:Microphone")
      verify(output.Accessible.expandable && !mic.Accessible.expandable)
      compare(output.Accessible.description, "Bluetooth")
      mouseClick(output)
      verify(output.Accessible.expanded)
      const selected = findChild(canvas, "audioDevice:hp")
      verify(selected.Accessible.checked)
      verify(!findChild(canvas, "audioDevice:usb").Accessible.checked)
      selected.forceActiveFocus()
      keyClick(Qt.Key_Return)
      verify(!output.Accessible.expanded && output.activeFocus)
      keyClick(Qt.Key_Space)
      keyClick(Qt.Key_Down)
      verify(findChild(canvas, "audioDevice:hp").activeFocus)
      keyClick(Qt.Key_Down)
      verify(findChild(canvas, "audioDevice:usb").activeFocus)
      keyClick(Qt.Key_Up)
      verify(findChild(canvas, "audioDevice:hp").activeFocus)
      keyClick(Qt.Key_Escape)
      verify(popup.visible && !output.Accessible.expanded && output.activeFocus)
    }
    if (notices.longText) {
      const hint = findChild(canvas, "groupPreviewHint")
      const app = labels(canvas, notices.history[1].appName)[0]
      verify(app.truncated)
      mouseMove(app, 4, 4)
      tryVerify(() => hint.visible)
      compare(hint.text, notices.history[1].appName)
      mouseMove(canvas, 2, 2)
      tryVerify(() => !hint.visible)
      const summary = labels(canvas, notices.history[0].summary)[0]
      verify(summary.truncated)
      mouseClick(labels(canvas, "Show more")[0])
      tryCompare(summary, "truncated", false)
      compare(notices.lastRead, 1)
      canvas.height = popup.height
      waitForRendering(canvas, 250)
      mouseClick(labels(canvas, "Show less")[0])
      tryCompare(summary, "truncated", true)
    }
    if (data.type === "Today") {
      const firstDay = findChild(canvas, "calendarDay:0")
      compare(firstDay.Accessible.name, "Monday, 30 November 2026")
      compare(findChild(canvas, "calendarDay:27").Accessible.name, "Today, Sunday, 27 December 2026")
      compare(findChild(canvas, "calendarDay:41").Accessible.name, "Sunday, 10 January 2027")
      popup.changeMonth(-3)
      compare(firstDay.Accessible.name, "Monday, 31 August 2026")
      const month = findChild(canvas, "calendarMonth")
      tryVerify(() => month.Accessible.name === "September 2026")
      waitForRendering(canvas, 250)
      verify(!month.truncated)
      popup.goToday()
      waitForRendering(canvas, 250)
      const next = findChild(canvas, "calendarNext")
      next.forceActiveFocus()
      keyClick(Qt.Key_PageDown)
      tryCompare(month.Accessible, "name", "January 2027")
      keyClick(Qt.Key_Home)
      verify(popup.currentMonth)
      keyClick(Qt.Key_PageUp)
      verify(!popup.currentMonth)
      findChild(canvas, "calendarToday").forceActiveFocus()
      keyClick(Qt.Key_Space)
      verify(popup.currentMonth && next.activeFocus)
    }
    if (data.type === "Today" && !empty) {
      verify(!findChild(canvas, "weatherDetails"))
      const firstForecast = findChild(canvas, "forecast:2026-12-28")
      const city = findChild(canvas, "weatherCity")
      compare(city.Accessible.description, problem ? "Fixed location" : "Automatically detected from your IP address")
      city.forceActiveFocus()
      keyClick(Qt.Key_Tab)
      verify(findChild(canvas, "todayPrecipitation").activeFocus)
      keyClick(Qt.Key_Tab)
      verify(firstForecast.activeFocus)
      keyClick(Qt.Key_Tab)
      verify(findChild(canvas, "forecast:2026-12-29").activeFocus)
      keyClick(Qt.Key_Tab)
      keyClick(Qt.Key_Tab)
      const credit = findChild(canvas, "weatherCredit")
      verify(credit.activeFocus && credit.contentItem.font.underline)
      compare(labels(canvas, "Humidity").length, problem ? 0 : 1)
      compare(labels(canvas, "50%").length, problem ? 0 : 1)
      compare(labels(canvas, problem ? "0 mph" : "3 m/s").length, 1)
      if (problem) {
        mouseClick(labels(canvas, "Control Browser")[0])
        compare(popup.activeMediaPlayer.identity, "Browser")
        compare(toggles, 0)
      }
      const title = findChild(canvas, "mediaTitle")
      const current = popup.activeMediaPlayer
      if (!problem) {
        const seek = findChild(canvas, "mediaSeek")
        mousePress(seek, 10, 8)
        verify(seek.previewing)
        current.position = 0
        current.trackChanged()
        verify(!seek.previewing)
        mouseRelease(seek, 10, 8)
        compare(current.position, 0)
        mouseClick(seek, seek.width / 2, 8)
        verify(Math.abs(current.position - 100) <= 1)
        current.position = 85
      }
      current.trackTitle = "An exceptionally long title that cannot fit in a single line even on the widest calendar panel"
      tryVerify(() => title.truncated && title.activeFocusOnTab)
      title.forceActiveFocus()
      verify(title.activeFocus)
      const play = findChild(canvas, "playPause")
      play.forceActiveFocus()
      current.trackTitle = "Evening playlist"
      tryVerify(() => !title.truncated && !title.activeFocusOnTab)
      mousePress(play)
      verify(play.pressed)
      player.setPlayers(problem ? [music] : [browser])
      mouseRelease(play)
      compare(toggles, 0)
      waitForRendering(canvas, 250)
      mouseClick(play)
      compare(toggles, 1)
    }
    if (data.type === "Control") {
      const track = findChild(canvas, "brightnessTrack")
      compare(labels(canvas, "Applying…").length, problem ? 2 : 0)
      for (const name of ["darkMode", "keepAwake"]) {
        const toggle = findChild(canvas, name + "Toggle")
        quickRequest = ""
        compare(toggle.enabled, !problem)
        mouseClick(toggle)
        compare(quickRequest, problem ? "" : name)
      }
      const night = findChild(canvas, "nightModeToggle")
      compare(night.enabled, !empty && !problem)
      if (dataNightError) compare(labels(canvas, "Could not confirm Night mode.").length, 1)
      nightRequests = 0
      mouseClick(night)
      compare(nightRequests, empty || problem ? 0 : 1)
      brightnessRequests = []
      if (empty) {
        verify(!track.visible)
      } else if (problem) {
        mouseClick(track)
        compare(brightnessRequests.length, 0)
      } else {
        const edge = track.thumbSize / 2
        mousePress(track, edge, 3)
        compare(labels(canvas, "0%").length, 1)
        mouseMove(track, track.width - edge, 3)
        compare(labels(canvas, "100%").length, 1)
        compare(brightnessRequests.length, 0)
        mouseRelease(track, track.width - edge, 3)
        compare(brightnessRequests, [100])
        mouseClick(track)
        compare(brightnessRequests, [100])
        applyingBrightness = false
        compare(labels(canvas, "72%").length, 1)
      }
      if (!empty) {
        const cell = findChild(canvas, "tray:app0")
        compare(cell.Accessible.name, "app0")
        trayAction = ""
        mouseClick(cell)
        compare(trayAction, "activate")
        mouseClick(cell, 16, 16, Qt.MiddleButton)
        compare(trayAction, "secondary")
        cell.forceActiveFocus()
        keyClick(Qt.Key_Right)
        const second = findChild(canvas, "tray:app1")
        verify(second.activeFocus)
        keyClick(Qt.Key_Left)
        verify(cell.activeFocus)
        if (problem) {
          const grid = cell.parent
          const scroll = grid.parent.parent
          keyClick(Qt.Key_Down)
          verify(findChild(canvas, "tray:app" + grid.columns).activeFocus)
          keyClick(Qt.Key_Up)
          verify(cell.activeFocus)
          keyClick(Qt.Key_End)
          const last = findChild(canvas, "tray:app27")
          verify(last.activeFocus)
          verify(last.mapToItem(scroll, 0, last.height).y <= scroll.height)
          keyClick(Qt.Key_Home)
          verify(cell.activeFocus && scroll.contentY === 0)
        }
        compare(trayAction, "secondary")
        keyClick(Qt.Key_Enter)
        compare(trayAction, "activate")
        const anchor = findChild(canvas, "trayMenuAnchor")
        trayAction = ""
        keyClick(Qt.Key_F10, Qt.ShiftModifier)
        compare(anchor.anchor.item, cell)
        verify(findChild(canvas, "systemTray").menuOpen)
        tryCompare(anchor, "visible", true)
        keyClick(Qt.Key_Escape)
        verify(!anchor.visible && cell.activeFocus)
        keyClick(Qt.Key_Menu)
        tryCompare(anchor, "visible", true)
        keyClick(Qt.Key_Escape)
        compare(trayAction, "")
      }
      panel.historyPinned = false
      const history = findChild(canvas, "notificationHistory")
      const lock = findChild(canvas, "controlLock")
      const settings = findChild(canvas, "controlSettings")
      compare(history.text, data.size >= 360 ? "History" : "")
      compare(lock.text, data.size === 432 ? "Lock" : "")
      verify(history.x + history.width < lock.x && lock.x + lock.width < settings.x)
      quickRequest = ""
      mouseClick(lock)
      compare(quickRequest, "lock")
      mouseClick(settings)
      compare(quickRequest, "settings")
      verify(!panel.historyPinned)
      verify(history.visible)
      verify(!labels(canvas, "Control Center")[0].truncated)
      if (empty) verify(!labels(canvas, "Night mode unavailable\nIdle lock: 10 min")[0].truncated)
      mouseClick(history)
      verify(panel.historyPinned)
    }
    if (data.type === "VPN") {
      compare(labels(canvas, "NordVPN").length, empty ? 0 : 1)
      compare(labels(canvas, "No saved VPN profiles.").length, empty ? 1 : 0)
      if (!empty) {
        tunnel = ""
        selectedVpn = ""
        vpnAction = ""
        compare(labels(canvas, "Canada").length, 0)
        const choice = findChild(canvas, "vpnDestination")
        if (vpnState === "edited") {
          compare(choice.displayText, "United States")
          verify(!choice.contentItem.truncated)
          compare(labels(canvas, "Connected / Sweden").length, 1)
          mouseClick(findChild(canvas, "applyVpnLocation"))
          compare(vpnAction, "United_States")
        } else if (vpnState === "pending") {
          verify(!choice.enabled)
          const status = labels(canvas, "Connecting to United States…")[0]
          verify(status && !status.truncated && status.paintedWidth <= status.width + 1)
        } else if (vpnState === "locations") {
          mouseClick(findChild(canvas, "retryVpnLocations"))
          compare(vpnAction, "locations")
        } else {
          mouseClick(labels(canvas, "United States")[0])
          compare(selectedVpn, "United_States")
          compare(vpnAction, "")
          if (problem) {
            mouseClick(labels(canvas, "Retry")[0])
            compare(vpnAction, "status")
          }
        }
        compare(tunnel, "")
        mouseClick(labels(canvas, problem ? "Disconnect" : "Connect")[0])
        compare(tunnel, problem ? "vpn:work:/active/1" : "vpn:work:")
      }
    }
    if (data.type === "Network" && data.state === "normal") {
      joined = ""
      mouseClick(labels(canvas, "Cafe")[0])
      tryVerify(() => labels(canvas, "Password for Cafe").length > 0)
      const field = test.Window.window.activeFocusItem as TextInput
      verify(!!field)
      compare(field.echoMode, TextInput.Password)
      field.text = "fixture123"
      keyClick(Qt.Key_Escape)
      tryCompare(field, "text", "")
      compare(joined, "")
      waitForRendering(canvas, 250)
      mouseClick(labels(canvas, "Cafe")[0])
      tryCompare(field, "activeFocus", true)
      field.text = "fixture123"
      keyClick(Qt.Key_Return)
      tryCompare(test, "joined", "Cafe")
      compare(field.text, "")
    }
    if (data.type === "Notifications" && data.size === 300 && !empty) {
      const more = findChild(canvas, "notificationOverflow")
      const item = title => labels(test.Window.window.contentItem, title)[0]
      const sounds = problem ? "Unmute notification sounds" : "Mute notification sounds"
      const dnd = problem ? "Turn off Do Not Disturb" : "Turn on Do Not Disturb"
      quickRequest = ""
      mouseClick(more)
      tryVerify(() => !!item(sounds))
      mouseClick(item(sounds))
      tryCompare(notices, "notificationSoundsMuted", !problem)
      compare(quickRequest, "")
      mouseClick(more)
      tryVerify(() => !!item(dnd))
      mouseClick(item(dnd))
      tryCompare(test, "quickRequest", "dnd")
      compare(notices.notificationSoundsMuted, !problem)
      notices.notificationSoundsMuted = problem
    }
    if (data.type === "Notifications" && empty) {
      const initialHeight = popup.height
      for (const count of [1, 3]) {
        notices.clearedHistory = Array(count).fill({})
        tryVerify(() => popup.height > initialHeight)
        canvas.height = popup.height
        waitForRendering(canvas, 250)
        const undo = findChild(canvas, "undoClear")
        verify(undo.Accessible.name.includes(count === 1 ? "1 notification cleared." : "3 notifications cleared."))
        verify(undo.mapToItem(canvas, 0, undo.height).y <= canvas.height)
        mouseClick(undo)
        tryCompare(popup, "height", initialHeight)
      }
    }
    if (data.type === "Notifications" && data.state === "normal") {
      const groupTime = labels(canvas, "1 unread · 2m")[0]
      const timestampHint = findChild(canvas, "groupPreviewHint")
      mouseMove(groupTime, 5, 5)
      tryVerify(() => timestampHint.visible)
      compare(timestampHint.text, "14:30")
      mouseMove(canvas, 2, 2)
      tryVerify(() => !timestampHint.visible)
      const group = groupTime.parent.parent
      group.forceActiveFocus()
      tryVerify(() => timestampHint.visible)
      verify(group.Accessible.name.includes("1 unread"))
      verify(!group.Accessible.description.includes("unread"))
      verify(group.Accessible.description.includes("14:30"))
      compare(labels(canvas, "2 unread").length, 1)
      notices.read = true
      compare(labels(canvas, "0 unread").length, 1)
      notices.duration = 0
      popup.openSender("Mail", "mail")
      const menu = () => labels(test.Window.window.contentItem, "Mute for 30 minutes")
      tryVerify(() => menu().length > 0)
      mouseClick(menu()[0])
      tryCompare(notices, "duration", 30)
    }
  }
}
