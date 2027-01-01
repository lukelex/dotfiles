pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls.Basic as Controls
import QtTest
import Quickshell
import "Schema.js" as Schema
import "DesignTokens.js" as Design

TestCase {
  id: test
  name: "SettingsPages"
  visible: true
  when: windowShown
  width: 960
  height: 760
  property bool dark: false
  property bool narrow: false
  property bool laptop: false
  readonly property color background: Design.palette(dark).controlBackground
  readonly property var theme: Object.assign({}, Design.palette(dark), {
    controlBackground: background,
    preferences: prefs, audioService: audio, connectivity: connection,
    clipboardService: {ready: true, count: 25, size: 98432, busy: false, problem: ""},
    applicationPicker: { questionHistory: { available: true, remember: !test.narrow,
      limits: [10, 25, 50, 100, 250, 500], limit: 100, error: "", entries: [{question: "Example"}] } },
    captureService: { sharing: [], days: 0, events: [] },
    vpnService: { installed: true, connected: false, statusKnown: true, busy: false,
      statusText: "Disconnected", selectedLocation: "", locationOptions: [{ value: "", label: "Recommended" }] },
    currentDate: new Date(2026, 0, 15, 14, 32),
    timezoneService: {checked: true, detectedZone: "Europe/Copenhagen", suppressed: zone => false, observeZone: zone => {}},
    icon: name => Qt.resolvedUrl("icons/" + name + ".svg"), fontFamily: Design.typography.family,
    batteryAvailable: laptop, batteryState: "discharging",
    batteryPercentage: 60, batteryTime: "2 hr", batteryHealthAvailable: true, batteryHealth: 91,
    batteryCapacity: 60, batteryEnergy: 36,
    batteryWatts: 12, batteryRateAvailable: true, powerProfile: "balanced",
    powerProfileAvailable: true, powerProfileDegradation: ""
  })
  QtObject {
    id: prefs
    signal profileFinished(int id, string text, string diagnostics)
    property var fields: Schema.fields
    property bool ready: true
    property bool busy: false
    property string error: ""
    property var errorKeys: []
    property var retryCommand: []
    property var activeKeys: []
    property var overrides: ({})
    function setValue(key, next) {
      overrides = Object.assign({}, overrides, { [key]: next })
    }
    function matches(values) {
      return Object.keys(values).every(key => value(key) === values[key])
    }
    function guardedEdit(expected, changes) {
      if (busy || !matches(expected)) return false
      busy = true
      Qt.callLater(() => {
        overrides = Object.assign({}, overrides, changes)
        busy = false
      })
      return true
    }
    property var x11Input: ({ keys: [], error: "" })
    function value(key, fallback) {
      const field = fields.find(f => f.key === key)
      const fixed = { "wallpaper.folder": "~/Pictures", "weather.city": "Example,DK",
        "desktop.density": test.narrow ? "compact" : "comfortable",
        "power.lowThreshold": 20, "power.criticalThreshold": 15, "power.urgentThreshold": 10, "power.finalThreshold": 5 }
      return overrides[key] ?? fixed[key] ?? field?.resetValue ?? (field?.kind === "boolean" ? true : field?.values[0] ?? fallback)
    }
  }
  readonly property var microphone: ({ kind: "input", name: "mic", description: "Desk microphone",
    token: "mic1", muted: false, volume: 65, channels: [{ name: "mono", value: 65 }], ports: [] })
  readonly property var speakers: ({ kind: "output", name: "speakers", description: "Stereo speakers",
    token: "out1", muted: false, volume: 40, channels: [{ name: "front-left", value: 40 }, { name: "front-right", value: 40 }], ports: [] })
  AudioMixer {
    id: mixer
    devices: test.laptop ? [test.microphone, test.speakers] : []
  }
  QtObject {
    id: audio
    property bool mixerSettingsActive
    property var mixer: test.fixtureMixer
    property bool busy: false
    property bool loaded: true
    property string error: ""
    property string defaultSink: "speakers"
    property string defaultSource: "mic"
    property var defaultMicrophone: ({ name: "mic", ready: true, peak: 0.5, audio: { muted: false } })
    property var outputs: test.laptop ? [test.speakers] : []
    property var inputs: test.laptop ? [test.microphone] : []
  }
  readonly property var fixtureMixer: mixer
  QtObject {
    id: connection
    property bool ethernetAvailable: true
    property bool ethernetConnected: true
    property string ethernetName: "Ethernet"
    property bool wifiEnabled: test.laptop
    property bool addHiddenRequested: false
    property var connectingNetwork: null
    property bool wifiAvailable: test.laptop
    property bool wifiHardwareEnabled: test.laptop
    property bool wifiRescanSuspended: false
    property var _wifiDevices: []
    property var knownNetworks: test.laptop ? [sampleNetwork] : []
    property QtObject sampleNetwork: QtObject {
      property string name: "Example network"
      property var device: ({ name: "wlan0" })
      property bool connected: true
      property bool known: true
      property int security: 3
      property real signalStrength: 0.87
    }
    function wifiStrengthText(strength) { return "Excellent" }
    property var discoveredNetworks: []
    property string wifiError: ""
    property bool bluetoothAvailable: false
    property bool multipleAdapters: false
    property bool someAdaptersOff: false
    property var devices: []
    property var connectedBluetoothDevices: []
    property var savedDevices: []
    property var recentDevices: []
    property bool bluetoothEnabled: false
    property bool bluetoothChanging: false
    property bool bluetoothBlocked: false
    property string bluetoothError: ""
    property bool settingsActive: false
    readonly property var manager: ({
      ready: true, scanning: false, seen: [], error: "", message: "", scanError: "",
      pendingPath: "", pendingAction: "", resultPath: "", prompt: null
    })
  }
  readonly property var notifications: ({
    applications: [{ key: "system", appName: "System", enabled: true, sound: true }],
    popupMonitor: "all", popupCorner: "top-right", popupDurationSeconds: 20, popupPreviews: true,
    doNotDisturb: false, notificationSoundsMuted: false, reduceMotion: true, allowCriticalDuringDnd: true,
    dndScheduleEnabled: true, dndScheduleDays: 31, dndStartMinutes: 1320, dndEndMinutes: 480,
    dndScheduleStatus: "", dndScheduleError: "", lockScreenPrivacy: "redact", historyRetentionDays: 7,
    customNotificationSoundPath: "", notificationSoundPath: "", notificationSoundName: "Chime",
    soundPreviewPlaying: false, soundSelectionError: "", stopSoundPreview: () => {},
    formatScheduleTime: value => value === 480 ? "08:00" : "22:00"
  })
  Component {
    id: settings
    SystemSettings {
      controller: test.theme
      service: test.notifications
      connectivity: connection
      bluetooth: connection
      width: test.narrow ? 420 : 960
      height: test.narrow ? 480 : 760
    }
  }
  function button(item, label) {
    if (item.visible && item.text === label && item.clicked) return item
    for (const child of item.children) {
      const found = button(child, label)
      if (found) return found
    }
    return null
  }
  Component {
    id: meter
    MicrophoneTest {
      width: 300
      controller: test.theme
      device: test.microphone
    }
  }
  function test_sidebarLabels() {
    narrow = false
    const app = createTemporaryObject(settings, test)
    app.open(null)
    const enabled = app.bluetooth.bluetoothEnabled
    try {
      app.bluetooth.bluetoothEnabled = true
      waitForRendering(app)
      for (const name of ["Bluetooth", "Wi-Fi", "Power & battery"]) {
        const row = button(app, name)
        verify(!!row, name)
        const labels = row.contentItem.children.filter(child => child.visible && child.text)
        compare(labels.length, 1, name)
        compare(labels[0].text, name)
        verify(!labels[0].truncated, name)
      }
    } finally {
      app.bluetooth.bluetoothEnabled = enabled
    }
  }
  function test_timeZones() {
    narrow = true
    const app = createTemporaryObject(settings, test)
    app.open(null)
    app.navigate("dateTime")
    tryVerify(() => !!app.currentPage?.desktopPage?.snapshot)
    const page = app.currentPage.desktopPage
    button(page, "Set Home").click()
    const picker = findChild(page, "zonePicker")
    tryCompare(picker, "opened", true)
    const search = findChild(picker.contentItem, "zoneSearch")
    const commit = findChild(picker.contentItem, "commitZone")
    compare(picker.selected, "Europe/Copenhagen")
    commit.click()
    compare(prefs.value("dateTime.homeZone"), "Europe/Copenhagen")
    verify(!findChild(page, "switchHome").visible)
    button(page, "Set Away").click()
    tryCompare(picker, "opened", true)
    verify(!commit.enabled)
    search.text = "missing"
    verify(!commit.enabled)
    search.clear()
    compare(picker.selected, "Europe/Copenhagen")
    keyClick(Qt.Key_Down)
    compare(picker.selected, "UTC")
    keyClick(Qt.Key_Up)
    verify(!commit.enabled)
    search.text = "Japan"
    compare(picker.selected, "Asia/Tokyo")
    commit.click()
    compare(prefs.value("dateTime.awayZone"), "Asia/Tokyo")
    compare(page.request.command[5], "read")
    compare(page.snapshot.zone, "Europe/Copenhagen")
    app.revealField("dateTime.awayZone")
    tryCompare(page, "revealKey", "")
    findChild(page, "switchAway").click()
    compare(page.request.command[5], "zone")
    compare(JSON.parse(page.request.input).value, "Asia/Tokyo")
    tryCompare(page, "busy", false)
    // Fixture returns the unchanged zone, so a successful exit alone cannot confirm the switch.
    compare(page.failedZone, "Asia/Tokyo")
    verify(!!button(page, "Retry"))
    page.requestedZone = "Asia/Tokyo"
    page.snapshot = Object.assign({}, page.snapshot, {zone: "Asia/Tokyo"})
    verify(!findChild(page, "switchAway").visible)
    verify(!button(page, "Retry"))
    button(page, "Change system time zone…").click()
    tryCompare(picker, "opened", true)
    search.text = "Sao Paulo"
    compare(picker.selected, "America/Sao_Paulo")
    keyClick(Qt.Key_Escape)
    tryCompare(picker, "opened", false)
    verify(app.visible)
    findChild(page, "manageAway").click()
    tryVerify(() => !!button(test.Window.contentItem, "Edit Away"))
    button(test.Window.contentItem, "Edit Away").click()
    tryCompare(picker, "opened", true)
    compare(picker.selected, "Asia/Tokyo")
    search.text = "Brazil"
    keyClick(Qt.Key_Return)
    compare(prefs.value("dateTime.awayZone"), "Asia/Tokyo")
    keyClick(Qt.Key_Return)
    compare(prefs.value("dateTime.awayZone"), "America/Sao_Paulo")
    findChild(page, "manageAway").click()
    tryVerify(() => !!button(test.Window.contentItem, "Clear Away"))
    button(test.Window.contentItem, "Clear Away").click()
    compare(prefs.value("dateTime.awayZone"), "")
    verify(!!button(page, "Set Away"))
    prefs.setValue("dateTime.homeZone", "")
  }
  function test_users() {
    narrow = true
    const app = createTemporaryObject(settings, test)
    app.open(null)
    app.navigate("users")
    tryVerify(() => !!app.currentPage?.desktopPage?.snapshot)
    const page = app.currentPage.desktopPage
    verify(!button(page, "Remove account…"))
    const header = findChild(page, "account:jordan")
    header.click()
    button(page, "Remove account…").click()
    compare(page.confirmation, "remove")
    verify(button(page, "Remove account").destructive)
    button(page, "Cancel").click()
    compare(page.confirmation, "")
    page.submit("read")
    tryVerify(() => !page.busy)
    compare(findChild(page, "account:jordan"), header)
    verify(!!button(page, "Add to wheel…"))
    button(page, "Add user…").click()
    const name = findChild(page, "newUsername")
    const create = button(page, "Create account")
    for (const value of ["", "-bad", "alice smith", "alex", "jordan"]) {
      name.text = value
      verify(!create.enabled)
    }
    name.text = "alice"
    verify(create.enabled)
    page.action = "create"
    page.finish(1, "", "Authentication cancelled.")
    compare(name.text, "alice")
    const alice = Object.assign({}, page.users[1], {name: "alice", uid: 1002})
    page.finish(0, JSON.stringify(Object.assign({}, page.snapshot, {users: page.users.concat([alice])})), "")
    compare(page.expandedKey, "1002:alice")
    verify(!page.adding)
    tryVerify(() => button(page, "Set password in terminal…")?.activeFocus === true)
    waitForRendering(app)
    checkLayout(app.viewport, app.viewport.contentItem, "created account")
    button(page, "Add to wheel…").click()
    keyClick(Qt.Key_Escape)
    compare(page.confirmation, "")
    verify(findChild(page, "account:alice").activeFocus)
    keyClick(Qt.Key_Escape)
    compare(page.expandedKey, "")
    button(page, "Add user…").click()
    name.text = "draft"
    keyClick(Qt.Key_Escape)
    verify(!page.adding)
    compare(name.text, "")
    page.action = "read"
    page.snapshot = {users: [], manage: false}
    compare(page.others.count, 0)
    verify(!button(page, "Add user…"))
    verify(!button(page, "Change password in terminal…"))
  }
  function test_networkDrafts() {
    narrow = true
    const app = createTemporaryObject(settings, test)
    app.open(null)
    app.navigate("network")
    tryVerify(() => !!app.currentPage?.desktopPage?.snapshot)
    const page = app.currentPage.desktopPage
    const save = button(page, "Save IPv4 DNS")
    verify(!!save && !save.enabled)
    const servers = save.parent.children[0]
    servers.text = "192.0.2.53"
    verify(save.enabled)
    compare(page.request.command[5], "read")
    save.clicked()
    const dns = JSON.parse(page.request.input)
    compare(dns.uuid, "wired")
    compare(dns.previous.version, 4)
    compare(dns.servers, "192.0.2.53")
    compare(dns.ignore, false)
    tryCompare(page, "busy", false)
    button(page, "Apply proxy").clicked()
    const proxy = JSON.parse(page.request.input)
    compare(proxy.mode, "manual")
    compare(proxy.endpoints.http.host, "proxy.example")
    compare(proxy.endpoints.http.port, "8080")
    verify(!page.request.command.join(" ").includes("proxy.example"))
    tryCompare(page, "busy", false)
    button(page, "Connect").clicked()
    compare(JSON.parse(page.request.input).uuid, "work")
    tryCompare(page, "busy", false)
  }

  function test_zoom() {
    narrow = false
    const app = createTemporaryObject(settings, test)
    app.open(null)
    waitForRendering(app)
    keyClick(Qt.Key_Equal, Qt.ControlModifier)
    compare(app.zoomPercent, 110)
    keyClick(Qt.Key_0, Qt.ControlModifier)
    compare(app.zoomPercent, 100)
  }
  function test_pageEdges() {
    narrow = true
    const app = createTemporaryObject(settings, test)
    app.open(null)
    app.navigate("notifications")
    tryVerify(() => app.scrollablePage)
    waitForRendering(app)
    keyClick(Qt.Key_End, Qt.AltModifier)
    tryVerify(() => app.viewport.atYEnd)
    keyClick(Qt.Key_Home, Qt.AltModifier)
    tryVerify(() => app.viewport.atYBeginning)
    app.navigate("weather")
    tryVerify(() => app.scrollablePage)
    keyClick(Qt.Key_End, Qt.AltModifier)
    tryVerify(() => app.viewport.atYEnd)
    keyClick(Qt.Key_Home, Qt.AltModifier)
    tryVerify(() => app.viewport.atYBeginning)
  }
  function test_keyboardSearch() {
    narrow = true
    const app = createTemporaryObject(settings, test)
    app.open(null)
    waitForRendering(app)
    app.startSearch("Night temperature")
    keyClick(Qt.Key_Return)
    tryCompare(app, "section", "display")
    tryVerify(() => test.Window.activeFocusItem?.Accessible.name.includes("Night temperature"))
    const editor = test.Window.activeFocusItem
    keyClick(Qt.Key_Tab)
    verify(test.Window.activeFocusItem !== editor)
    keyClick(Qt.Key_Tab, Qt.ShiftModifier)
    compare(test.Window.activeFocusItem, editor)
    keyClick(Qt.Key_F, Qt.ControlModifier | Qt.ShiftModifier)
    compare((test.Window.activeFocusItem as SettingsSearch).placeholderText, "Search this page")
    keyClick(Qt.Key_Escape)
    app.startSearch("dark mode")
    keyClick(Qt.Key_Return)
    tryCompare(app, "section", "appearance")
    tryVerify(() => button(app, "Light")?.activeFocus === true)
    app.startSearch("user services")
    keyClick(Qt.Key_Return)
    tryCompare(app, "section", "startup")
    tryVerify(() => test.Window.activeFocusItem?.Accessible.name === "Filter services")
    app.navigate("environment")
    tryVerify(() => !!app.currentPage.desktopPage?.snapshot)
    keyClick(Qt.Key_F, Qt.ControlModifier | Qt.ShiftModifier)
    const local = test.Window.activeFocusItem as SettingsSearch
    local.text = "Add variable"
    tryCompare(local, "text", "Add variable")
    keyClick(Qt.Key_Return)
    tryVerify(() => test.Window.activeFocusItem?.Accessible.name === "Variable name")
    app.startSearch("default browser")
    keyClick(Qt.Key_Return)
    tryCompare(app, "section", "defaults")
    tryVerify(() => test.Window.activeFocusItem?.Accessible.name === "Browser")
    app.startSearch("mute notifications")
    keyClick(Qt.Key_Return)
    tryCompare(app, "section", "notifications")
    tryVerify(() => button(app, "Do Not Disturb")?.activeFocus === true)
  }
  Component {
    id: history
    SettingsEdits { preferences: prefs; active: true }
  }
  Component {
    id: profileCard
    SettingsProfiles {
      width: 320
      expanded: true
      controller: test.theme
      fields: test.theme.preferences.fields.filter(field => !field.session)
      history: SettingsEdits { preferences: test.theme.preferences; active: true }
    }
  }
  function test_import() {
    const card = createTemporaryObject(profileCard, test)
    const original = prefs.value("audio.volumeStep")
    card.review({ "audio.volumeStep": 9, "idle.x11LockSeconds": 120 })
    compare(card.preview.rows.length, 1)
    compare(prefs.value("audio.volumeStep"), original)
    waitForRendering(card)
    mouseClick(button(card, "Apply profile"))
    tryVerify(() => card.history.canUndo)
    compare(prefs.value("audio.volumeStep"), 9)
    card.history.undo()
    tryVerify(() => card.history.canRedo)
    compare(prefs.value("audio.volumeStep"), original)
    prefs.overrides = {}
  }
  function test_history() {
    const edits = createTemporaryObject(history, test)
    const field = { key: "audio.volumeStep", label: "Volume step" }
    edits.edit(field, 6)
    edits.clearFeedback()
    tryVerify(() => edits.canUndo)
    compare(edits.message, "")
    edits.edit(field, 7)
    tryVerify(() => edits.canUndo)
    edits.undo()
    tryVerify(() => edits.canRedo)
    compare(prefs.value(field.key), 6)
    edits.undo()
    tryVerify(() => edits.canRedo)
    compare(prefs.value(field.key), 2)
    edits.redo()
    tryVerify(() => edits.canUndo)
    edits.edit(field, 10)
    tryVerify(() => edits.canUndo)
    verify(!edits.canRedo)
    prefs.overrides = { "audio.volumeStep": 11 }
    verify(!edits.canUndo)
    prefs.overrides = {}
  }
  Component {
    id: streamControls
    SoundMixerControls {
      width: 268
      controller: test.theme
      mixer: test.fixtureMixer
      keyboardEnabled: true
      applicationsOnly: true
    }
  }
  function test_streamHandoff() {
    failOnWarning(/.*/)
    const group = { key: "calls", name: "Calls", streams: [1, 2, 3].map(i => ({
      kind: "playback", token: "stream-" + i, description: "Player", deviceIndex: 1,
      volume: 42, muted: false, channels: [{ name: "mono", value: 42 }]
    })) }
    mixer.syncModel(mixer.applications, [group])
    const controls = createTemporaryObject(streamControls, test)
    tryVerify(() => !!button(controls, "3 streams · Show controls"))
    button(controls, "3 streams · Show controls").clicked()
    tryVerify(() => !!button(controls, "Channels & amplification…"))
    const destination = createTemporaryObject(streamControls, test, { applicationsOnly: false })
    const target = destination.streamRow("stream-2")
    verify(!!target && target.details)
    compare(target.target.token, "stream-2")
    mixer.syncModel(mixer.applications, [])
    compare(destination.streamRow("stream-2"), null)
  }
  function test_meter() {
    const item = createTemporaryObject(meter, test)
    waitForRendering(item)
    compare(item.testing, false)
    mouseClick(button(item, "Test microphone"))
    fuzzyCompare(item.db, -6.02, 0.01)
    item.device = Object.assign({}, microphone, { muted: true })
    compare(item.testing, false)
    compare(item.db, -60)
    item.device = microphone
    compare(item.testing, false)
    item.testing = true
    item.device = Object.assign({}, microphone, { token: "replacement" })
    compare(item.testing, false)
    item.testing = true
    item.visible = false
    compare(item.testing, false)
  }
  function test_sectionReset() {
    narrow = false
    prefs.overrides = { "audio.volumeStep": 5, "audio.microphoneStep": 8, "desktop.hoverPreviews": false }
    const app = createTemporaryObject(settings, test)
    app.open(null)
    app.navigate("modified")
    waitForRendering(app)
    mouseClick(button(app, "Reset section…"))
    waitForRendering(app)
    mouseClick(button(app, "Cancel"))
    waitForRendering(app)
    compare(prefs.value("audio.volumeStep"), 5)
    mouseClick(button(app, "Reset section…"))
    verify(!!button(app, "Reset 2 settings"))
    prefs.overrides = Object.assign({}, prefs.overrides, { "audio.volumeStep": 6 })
    verify(!button(app, "Reset 2 settings"))
    waitForRendering(app)
    mouseClick(button(app, "Reset section…"))
    waitForRendering(app)
    mouseClick(button(app, "Reset 2 settings"))
    tryVerify(() => !!button(app, "Undo"))
    compare(prefs.value("audio.volumeStep"), 2)
    compare(prefs.value("audio.microphoneStep"), 2)
    compare(prefs.value("desktop.hoverPreviews"), false)
    waitForRendering(app)
    mouseClick(button(app, "Undo"))
    tryCompare(prefs, "busy", false)
    compare(prefs.value("audio.volumeStep"), 6)
    compare(prefs.value("audio.microphoneStep"), 8)
    waitForRendering(app)
    mouseClick(button(app, "Redo"))
    tryCompare(prefs, "busy", false)
    compare(prefs.value("audio.volumeStep"), 2)
    compare(prefs.value("audio.microphoneStep"), 2)
    prefs.overrides = {}
  }
  function test_pages_data() {
    const matrix = []
    for (const session of ["x11", "wayland"])
      for (const palette of ["dark", "light"])
        for (const size of ["default", "minimum"])
          matrix.push({ session, palette, size, tag: [session, palette, size].join("-") })
    return matrix
  }
  function checkLayout(view, item, key) {
    if (!item.visible || !item.width || !item.height) return
    if (item instanceof Controls.Control && item.activeFocusOnTab) {
      const point = item.mapToItem(view, 0, 0)
      if (point.y < view.height && point.y + item.height > 0) {
        verify(point.x >= -1 && point.x + item.width <= view.width + 1,
          key + ": " + item + " extends outside the page (" + point.x + ", " + item.width + "/" + view.width + ")")
      }
    }
    if (item !== view && item instanceof Flickable) return
    const siblings = []
    for (const child of item.children) {
      if (child.visible && child instanceof Controls.Control && child.activeFocusOnTab) {
        for (const other of siblings) {
          const dx = Math.min(child.x + child.width, other.x + other.width) - Math.max(child.x, other.x)
          const dy = Math.min(child.y + child.height, other.y + other.height) - Math.max(child.y, other.y)
          verify(dx <= 1 || dy <= 1, key + ": overlapping controls " + child + " and " + other)
        }
        siblings.push(child)
      }
      checkLayout(view, child, key)
    }
  }
  Component {
    id: rotationFixture
    WallpaperLibrary {
      folder: ""
      browsing: false
      applying: false
      outputs: ["DP-1"]
      property var rotated: []
      onRotate: (folderUrl, output) => rotated = rotated.concat([output])
      onSetDefault: url => rotated = rotated.concat([url])
    }
  }
  function test_rotation() {
    const schedule = createTemporaryObject(rotationFixture, test)
    schedule.state = {minutes: 60, intervals: {"DP-1": 5}, pauseBattery: true}
    compare(schedule.nextOutput, "DP-1")
    const shared = schedule.deadlines[""].at
    schedule.deadlines = {"": {minutes: 60, at: shared}, "DP-1": {minutes: 5, at: 1}}
    schedule.previewing = true
    schedule.rotateIfDue()
    compare(schedule.rotated.length, 0)
    schedule.previewing = false
    schedule.rotateIfDue()
    compare(schedule.rotated[0], "DP-1")
    compare(schedule.deadlines[""].at, shared)
    schedule.onBattery = true
    verify(schedule.suspended)
    schedule.onBattery = false
    verify(!schedule.suspended)
    schedule.outputs = []
    compare(schedule.nextOutput, "")
    schedule.state = {minutes: 5, pausedUntil: -1}
    verify(schedule.suspended)
    schedule.state = {minutes: 5, pausedUntil: 0}
    verify(!schedule.suspended)
    verify(schedule.nextChange > Date.now())
    schedule.state = {mode: "appearance", minutes: 60, rules: {dark: "night", light: "day"}}
    schedule.checkRule()
    schedule.checkRule()
    compare(schedule.rotated, ["DP-1", "night"])
    compare(schedule.nextChange, 0)
    schedule.dark = false
    schedule.checkRule()
    compare(schedule.rotated[2], "day")
    schedule.state = {mode: "time", rules: {"07:00": "day", "19:00": "night"}}
    schedule.now = new Date(2026, 0, 1, 2, 30).getTime()
    compare(schedule.currentRule, "19:00")
    compare(schedule.nextTime, "07:00")
    schedule.now = new Date(2026, 0, 1, 7, 0).getTime()
    compare(schedule.currentRule, "07:00")
    compare(schedule.nextTime, "19:00")
  }
  function test_wallpaperEditor() {
    Quickshell.screens = [{name: "DP-1", x: -1280, y: 0, width: 1280, height: 720},
      {name: "DP-2", x: 0, y: 0, width: 1024, height: 768}]
    try {
      const app = createTemporaryObject(settings, test)
      app.open(null)
      app.navigate("wallpaper")
      tryVerify(() => !!findChild(app.currentPage, "wallpaperTile0")?.cached?.url)
      const canvas = findChild(app.currentPage, "wallpaperCanvas")
      const action = canvas.action
      const service = canvas.collectionService
      verify(findChild(app.currentPage, "wallpaperDisplays").visible)
      compare(action.bounds.width, 2304)
      const source = findChild(app.currentPage, "wallpaperTile0").path
      action.preview = source
      action.selectOutput("DP-2")
      findChild(app.currentPage, "wallpaperPosition").activated(4)
      compare(action.framing, "crop")
      action.zoom = 2
      tryCompare(findChild(canvas, "wallpaperPreview"), "status", Image.Ready)
      canvas.pan(0.5, 0.5, 24, -24)
      verify(action.panX < 0.5 && action.panY > 0.5)
      action.resetCrop()
      compare(action.zoom, 1)
      action.selectOutput("")
      findChild(app.currentPage, "spanWallpaper").clicked()
      compare(action.frame.width, 2304)
      verify(action.span)
      action.selectOutput("DP-1")
      verify(!action.span)
      const editor = findChild(app.currentPage, "wallpaperRules")
      const browser = findChild(app.currentPage, "landscapeBrowser")
      const before = service.mode
      service.state = Object.assign({}, service.state, {daylightScenes: ["", "scene:anse"]})
      findChild(app.currentPage, "browseDynamic").clicked()
      verify(browser.visible)
      verify(editor.dynamicPage)
      tryCompare(browser, "selectedFrame", service.state.previews[""])
      const catalogue = findChild(browser, "daylightCatalogue")
      tryVerify(() => !!catalogue.problem)
      compare(browser.groups.length, 0)
      compare(browser.shown, [])
      verify(!findChild(browser, "sceneTile:"))
      for (const invalid of ["duplicate scene", "unknown secondary category"]) {
        catalogue.retry()
        tryVerify(() => !!catalogue.problem, 1000, invalid)
        compare(browser.shown, [])
      }
      catalogue.retry()
      tryVerify(() => browser.groups.length === 2)
      compare(browser.groups[0].keys, [""])
      compare(browser.groups[1].keys, ["scene:anse"])
      compare(browser.selectedName, "Alpine Lake")
      tryVerify(() => !!catalogue.problem)
      verify(!!browser.image(""))
      verify(!browser.image("scene:anse"))
      catalogue.retry()
      tryVerify(() => !!browser.image("scene:anse"))
      browser.switchView(DaylightGallery.AllScenes, "lake")
      compare(browser.shown, ["", "scene:anse"])
      const search = findChild(browser, "sceneSearch")
      search.text = "alPine"
      compare(browser.shown, [""])
      search.text = "SEYCHELLES"
      compare(browser.shown, ["scene:anse"])
      search.clear()
      browser.switchView(DaylightGallery.Favorites)
      compare(browser.shown, [])
      service.state = Object.assign({}, service.state, {
        landscapeCollections: [["Coast", ["scene:anse"]]], landscapeCollection: "Coast",
        landscapeChoices: {"scene:anse": "favorite", "": "exclude"}
      })
      compare(service.rotationMembers, ["scene:anse"])
      verify(service.isLandscapeExcluded(""))
      service.state = Object.assign({}, service.state, {landscapeCollection: ""})
      compare(service.rotationMembers, ["", "scene:anse"])
      compare(browser.shown, ["scene:anse"])
      browser.switchView(DaylightGallery.Discover)
      verify(!action.editing)
      const player = findChild(browser, "dayPlayback")
      const play = findChild(browser, "playDay")
      service.reduceMotion = true
      verify(!play.enabled)
      service.reduceMotion = false
      service.onBattery = false
      verify(play.enabled)
      play.clicked()
      tryCompare(player, "shown", 0)
      compare(browser.previewTime.getHours(), 0)
      compare(browser.manual, -1)
      service.onBattery = true
      verify(!player.playing)
      compare(player.frame, "")
      service.onBattery = false
      play.clicked()
      tryCompare(player, "shown", 0)
      tryCompare(player, "shown", 1)
      compare(browser.previewTime.getHours(), 1)
      service.reduceMotion = true
      verify(!player.playing)
      verify(!action.editing)
      const viewer = findChild(browser, "daylightViewer")
      viewer.inspect("scene:anse")
      compare(viewer.key, "scene:anse")
      tryCompare(viewer, "busy", false)
      viewer.move(-1)
      compare(viewer.key, "")
      viewer.hide()
      compare(viewer.request, "")
      verify(!action.editing)
      const tile = findChild(browser, "sceneTile:")
      verify(tile.showFavorite)
      tile.clicked()
      verify(action.editing)
      compare(action.sceneDraft, "")
      compare(action.output, "")
      verify(findChild(app.currentPage, "applyWallpaper").enabled)
      waitForRendering(app)
      checkLayout(app.viewport, app.viewport.contentItem, "dynamic wallpaper")
      compare(service.mode, before)
      findChild(app.currentPage, "cancelWallpaper").clicked()
      verify(!action.editing)
      browser.picked(source)
      compare(browser.selectedName, "Custom photo")
      tryVerify(() => !!browser.selectedFrame)
      viewer.inspect(source)
      compare(viewer.key, source)
      viewer.hide()
      findChild(app.currentPage, "cancelWallpaper").clicked()
      browser.picked("scene:anse")
      findChild(app.currentPage, "browsePhotos").clicked()
      verify(!action.editing)
      verify(!browser.visible)
      compare(service.mode, before)
      editor.draft = "appearance"
      verify(!editor.ready)
      service.state = Object.assign({}, service.state, {rules: {light: source, dark: source},
        folders: ["file:///other"], albums: {Nature: [source]}})
      verify(editor.ready)
      findChild(app.currentPage, "wallpaperSources").visible = true
      waitForRendering(app)
      checkLayout(app.viewport, app.viewport.contentItem, "wallpaper editor")
      verify(!service.applying)
      findChild(app.currentPage, "browseDynamic").clicked()
      tryVerify(() => !!browser.selectedFrame)
      browser.picked("scene:anse")
      tryVerify(() => findChild(app.currentPage, "applyWallpaper").enabled)
      findChild(app.currentPage, "applyWallpaper").clicked()
      tryCompare(service, "mode", "daylight")
      compare(service.scene, "scene:anse")
      verify(!action.editing)
    } finally {
      Quickshell.screens = []
    }
  }
  function test_pages(data) {
    Quickshell.session = data.session
    laptop = data.session === "wayland"
    dark = data.palette === "dark"
    narrow = data.size === "minimum"
    const app = createTemporaryObject(settings, test)
    verify(app !== null)
    const started = Date.now()
    app.open(null)
    tryVerify(() => !!app.currentPage?.viewport)
    waitForRendering(app)
    console.info(data.tag + " fixture to first frame: " + (Date.now() - started) + " ms")
    for (const key of app.sections.map(s => s.key).concat(["display"])) {
      app.navigate(key)
      tryVerify(() => !!app.currentPage?.viewport, 1000, key)
      if (app.sections.find(section => section.key === key)?.page) {
        tryVerify(() => !!app.currentPage.desktopPage && !app.currentPage.desktopPage.busy, 1000, key)
      }
      if (key === "wallpaper") {
        const preview = findChild(app.currentPage, "wallpaperPreview")
        verify(!!preview)
        tryCompare(preview, "status", Image.Ready)
        preview.update()
        tryVerify(() => !!findChild(app.currentPage, "wallpaperTile0")?.cached?.url)
      }
      if (key === "system") {
        verify(app.currentPage.loading)
        grabImage(app).save(data.tag + "-system-loading.png")
        app.currentPage.finishFetch(1, 0, "")
        verify(!!app.currentPage.error)
        waitForRendering(app)
        grabImage(app).save(data.tag + "-system-error.png")
        app.currentPage.refresh()
      }
      if (key === "system" || key === "storage") {
        app.currentPage.finishFetch(0, 0, JSON.stringify([
          { type: "Title", result: { hostName: "Example", userShell: "/bin/sh" } },
          { type: "OS", result: { name: "Linux" } },
          { type: "Memory", result: { used: 4294967296, total: 17179869184 } },
          { type: "Disk", result: [{ mountpoint: "/", filesystem: "ext4", bytes: { free: 53687091200, total: 107374182400 } }] }
        ]))
        app.currentPage.refreshed = "14:32:00"
      }
      if (key === "monitors") {
        const output = { enabled: true, mode: "1920x1080", rate: 60, scale: 1,
          rotation: "normal", x: 0, y: 0, description: "Example display", connector: "DP-1",
          modes: [{ mode: "1920x1080", rate: 60 }] }
        const outputs = laptop ? [output, Object.assign({}, output, { connector: "HDMI-1", x: 1920 })] : [output]
        app.monitors.snapshot = { outputs, profiles: [], session: data.session, automatic: true }
        app.monitors.resetDraft()
      }
      waitForRendering(app)
      verify(app.currentPage.viewport.width > 0, key)
      if (key === "connectivity" && laptop) {
        const details = button(app, "Connection details")
        verify(!!details)
        if (!narrow) {
          const scan = button(app, "Scan again")
          const setup = button(app, "Add hidden network…")
          verify(!!scan && !!setup)
          verify(scan.mapToItem(details, 0, 0).y < 0)
          verify(setup.mapToItem(scan, 0, 0).y < 150, "Connection actions should fit in three rows")
        }
      }
      if (key === "desktop") {
        const comfortable = findChild(app.currentPage, "density-comfortable")
        const compact = findChild(app.currentPage, "density-compact")
        for (const option of [comfortable, compact]) {
          verify(!!option)
          verify(option.height >= option.contentItem.implicitHeight + option.verticalPadding * 2,
            option.text + " preview exceeds its button")
        }
        if (narrow) verify(compact.mapToItem(comfortable, 0, 0).y >= comfortable.height)
      }
      if (key === "desktop" && narrow) {
        app.viewport.contentY = app.viewport.originY + Math.max(0, app.viewport.contentHeight - app.viewport.height)
        waitForRendering(app)
      }
      checkLayout(app.viewport, app.viewport.contentItem, key)
      grabImage(app).save(data.tag + "-" + key + ".png")
      if (key === "lockScreen") {
        verify(!button(app, "OLED protection"))
        app.revealField("lockScreen.oledProtection")
        tryVerify(() => !!button(app, "OLED protection"))
        const oled = button(app, "OLED protection")
        verify(!!oled && oled.enabled)
        compare(oled.checked, false)
        tryVerify(() => oled.activeFocus)
        keyClick(Qt.Key_Space)
        tryCompare(oled, "checked", true)
        keyClick(Qt.Key_Space)
        tryCompare(oled, "checked", false)
      }
    }
    if (narrow) {
      app.navigate("notifications")
      waitForRendering(app)
      tryVerify(() => app.viewport.contentHeight > app.viewport.height + 64)
      app.viewport.contentY = app.viewport.originY + 64
      app.navigate("desktop")
      app.go(-1)
      tryVerify(() => app.viewport.contentY - app.viewport.originY === 64)
      app.revealField("app:system")
      tryVerify(() => test.Window.activeFocusItem?.Accessible.name === "System notifications", 500)
      app.go(1)
      compare(app.section, "desktop")
    }
  }
}
