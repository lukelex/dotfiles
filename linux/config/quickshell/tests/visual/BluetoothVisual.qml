pragma ComponentBehavior: Bound

import QtQuick
import QtTest
import "../.."
import "../../DesignTokens.js" as Design
import "../../BluetoothDevice.js" as Device

TestCase {
  id: test
  name: "BluetoothVisual"
  visible: true
  when: windowShown
  width: 760
  height: 1650
  property string scenario: ""
  property bool dark: true
  property bool pinned: true
  readonly property alias headerActions: tools
  property int availableHeight: 704
  property var controller: Object.assign({}, Design.palette(dark), {
    fontFamily: Design.typography.family,
    icon: name => Qt.resolvedUrl("../../../lucide/svg/" + name + ".svg")
  })
  property var service: test
  property var manager: test
  property var watchedAudio: test
  property bool settingsActive: false
  property bool multipleAdapters: false
  property bool someAdaptersOff: false
  property var devices: savedDevices.concat(connectedBluetoothDevices, scanning ? [nearby] : [])
  function requestOpen(pin) { pinned = pin }
  function scan() { scanning = true; seen = [nearby.dbusPath] }
  function stopScan() { scanning = false; seen = [] }
  property var seen: []
  property string message: ""
  property string scanError: ""
  property bool scanning: false
  property var prompt: null
  property string resultAction: "connect"
  property var connectionTimes: ({})
  property var fallback: ({
    policies: {},
    options: () => [{ action: "system", label: "Follow system default" }]
  })
  property string defaultSource: "headset-mic"
  property string pendingSource: ""
  property string chosen: ""
  function setDefaultSink(name) { chosen = name }
  function setDefaultSource(name) { chosen = name }
  function run(action, path) { chosen = action + path }
  property string defaultSink: "headset"
  property string pendingSink: ""
  property bool busy: false
  property bool ready: true
  property string error: scenario === "failure" ? "Connection timed out. Check the device and try again." : ""
  property string resultPath: error ? "/saved" : ""
  property string pendingPath: scenario === "pending" ? "/saved" : ""
  property string pendingAction: pendingPath ? "connect" : ""
  property bool bluetoothAvailable: scenario !== "unavailable"
  property bool bluetoothEnabled: bluetoothAvailable && scenario !== "off"
  property bool bluetoothChanging: false
  property bool bluetoothBlocked: false
  property string bluetoothError: ""
  property var recentDevices: []
  component Peripheral: QtObject {
    required property string name
    required property string address
    property string dbusPath: "/" + address
    property bool connected: false
    property bool paired: true
    property var adapter: ({ enabled: true, name: "Built-in adapter" })
    property string icon: connected ? "audio-headphones" : address === "saved" ? "input-keyboard" : "audio-speakers"
  }
  Peripheral { id: headset; name: "Wireless earbuds with an unusually long name"; address: "headset"; connected: true }
  Peripheral { id: studio; name: "Studio headphones"; address: "studio"; connected: true }
  Peripheral { id: keyboard; name: "Travel keyboard"; address: "saved" }
  Peripheral { id: speaker; name: "Desk speaker"; address: "speaker" }
  Peripheral { id: nearby; name: "New device"; address: "new"; paired: false }
  property var connectedBluetoothDevices: ["active", "expanded"].includes(scenario) ? [headset, studio] : []
  property var savedDevices: ["empty", "off", "unavailable"].includes(scenario) ? [] : [keyboard, speaker]
  function transition() { return "" }
  function routes(entry) {
    return !entry?.connected ? {} : entry.dbusPath === "/headset"
      ? { output: "headset", input: "headset-mic", internalMic: "internal", label: "Audio output · Microphone", playback: "Playing · Music, Browser with a long application name", recording: "Recording · Call",
          quality: "Call mode · mSBC", sink: { ready: true, audio: { volume: 0.68, muted: false } },
          source: { ready: true, audio: { volume: 0.52, muted: true } } }
      : entry?.connected ? { output: "studio", input: "studio-mic" } : {}
  }
  function bluetoothBatteries(path) {
    return path === "/headset" ? [{ path: path + "/left", percentage: 0.08 },
      { path: path + "/right", percentage: 0.74 },
      { path: path + "/case", percentage: 0.5, state: "charging" }] : []
  }
  function batteries(entry) {
    return Device.batteries(entry, test, 0.15).map(part =>
      Object.assign(part, { stale: scenario === "expanded" && part.side === "R" }))
  }
  Rectangle {
    id: settingsCanvas
    width: 696
    visible: false
    color: test.controller.controlBackground
    height: settings.implicitHeight + 32
    BluetoothSettings {
      id: settings
      active: settingsCanvas.visible
      x: 16
      y: 16
      width: parent.width - 32
      controller: test.controller
      service: test
    }
  }
  Rectangle {
    id: canvas
    width: 432
    height: controls.y + controls.implicitHeight + 16
    color: test.controller.controlBackground
    PanelHeader {
      id: heading
      host: test
      x: 16
      y: 16
      width: parent.width - 32
      title: "Bluetooth"
      Row { id: tools; anchors.verticalCenter: parent.verticalCenter }
      HeaderSettingsButton { controller: test.controller; description: "Bluetooth settings" }
    }
    BluetoothControls {
      id: controls
      popup: test
      closeButtonItem: test
      x: 16
      y: heading.y + heading.height + Design.spacing.small
      width: parent.width - 32
    }
  }
  function test_capture_data() {
    const cases = []
    for (const palette of ["dark", "light"])
      for (const size of [300, 432])
        for (const state of ["active", "expanded", "failure", "pending", "empty", "off", "unavailable"])
          cases.push({ tag: [palette, size, state].join("-"), palette, size, state })
    return cases
  }
  function test_capture(data) {
    failOnWarning(/.*/)
    dark = data.palette === "dark"
    canvas.width = data.size
    scenario = data.state
    controls.expanded = scenario === "expanded" ? connectedBluetoothDevices[0] : null
    waitForRendering(canvas, 250)
    verify(canvas.height <= height)
    if (scenario === "unavailable") verify(!findText(controls, "No adapter").truncated)
    if (scenario === "expanded") {
      const list = findChild(controls, "connectedDevices")
      const disconnect = findText(list, "Disconnect")
      verify(disconnect.mapToItem(list, 0, disconnect.height).y <= list.height)
    }
    grabImage(canvas).save(data.tag + ".png")
  }
  function findText(item, text) {
    if (!item.visible) return null
    if (item.text === text) return item
    for (const child of item.children) {
      const result = findText(child, text)
      if (result) return result
    }
    return null
  }
  function test_settings_data() {
    const cases = []
    for (const palette of ["light", "dark"])
      for (const size of [344, 696])
        for (const state of ["active", "failure"])
          cases.push({ tag: ["settings", palette, size, state].join("-"), palette, size, state })
    return cases
  }
  function test_pairInPanel() {
    failOnWarning(/.*/)
    scenario = "empty"
    canvas.visible = true
    settingsCanvas.visible = false
    chosen = ""
    waitForRendering(canvas, 250)
    const add = findChild(tools, "addBluetoothDevice")
    tryVerify(() => add.visible && add.enabled && tools.width >= add.width)
    mouseClick(add)
    tryCompare(test, "scanning", true)
    tryVerify(() => !!findText(controls, "New device"))
    waitForRendering(canvas, 250)
    mouseClick(findText(controls, "Pair"))
    compare(chosen, "pair/new")
    mouseClick(findText(controls, "Done"))
    compare(test.scanning, false)
    compare(controls.pairing, false)
    tryVerify(() => add.visible && tools.width >= add.width)
  }
  function test_shortViewport() {
    failOnWarning(/.*/)
    canvas.visible = true
    settingsCanvas.visible = false
    canvas.width = 300
    availableHeight = 420
    scenario = "expanded"
    controls.expanded = headset
    const list = findChild(controls, "connectedDevices")
    const first = findText(list, "Use built-in microphone")
    const last = findText(list, "Disconnect")
    tryVerify(() => last.mapToItem(list, 0, last.height).y > list.height)
    first.forceActiveFocus()
    keyClick(Qt.Key_Tab)
    tryVerify(() => last.activeFocus && last.mapToItem(list, 0, 0).y >= 0
      && last.mapToItem(list, 0, last.height).y <= list.height)
    controls.expanded = null
    availableHeight = 704
  }
  function test_settings(data) {
    failOnWarning(/.*/)
    dark = data.palette === "dark"
    scenario = data.state
    canvas.visible = false
    settingsCanvas.width = data.size
    settingsCanvas.visible = true
    chosen = ""
    waitForRendering(settingsCanvas, 250)
    if (scenario === "active") {
      verify(findText(settings, "68%"))
      verify(findText(settings, "52%"))
      verify(findText(settings, "Case 50%"))
      mouseClick(findText(settings, "Details"))
      waitForRendering(settingsCanvas, 250)
      verify(findText(settings, "Rename…"))
      verify(findText(settings, "When this device disconnects as the default output"))
      compare(chosen, "")
      mouseClick(findText(settings, "Use for audio"))
      compare(chosen, "studio")
      mouseClick(findText(settings, "Use as microphone"))
      compare(chosen, "studio-mic")
      mouseClick(findText(settings, "Use built-in microphone"))
      compare(chosen, "internal")
    } else {
      mouseClick(findText(settings, "Retry"))
      compare(chosen, "connect/saved")
    }
    mouseMove(test, 1, 1)
    waitForRendering(settingsCanvas, 250)
    verify(settingsCanvas.height <= height)
    grabImage(settingsCanvas).save(data.tag + ".png")
    if (scenario === "active") {
      headset.connected = false
      wait(0)
      verify(findText(settings, "Hide details"))
      verify(!findText(settings, "Use built-in microphone"))
      headset.connected = true
      wait(0)
      verify(findText(settings, "Hide details"))
      verify(findText(settings, "Use built-in microphone"))
    }
    settingsCanvas.visible = false
  }
}
