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
  width: 460
  height: 980
  property string scenario: ""
  property bool dark: true
  property bool pinned: true
  property int availableHeight: height
  property var controller: Object.assign({}, Design.palette(dark), {
    fontFamily: Design.typography.family,
    icon: name => Qt.resolvedUrl("../../../lucide/svg/" + name + ".svg")
  })
  property var service: test
  property var manager: test
  property var watchedAudio: test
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
  property var connectedBluetoothDevices: ["active", "expanded"].includes(scenario)
    ? [device("Wireless earbuds with an unusually long name", "headset", true),
      device("Studio headphones", "studio", true)] : []
  property var savedDevices: ["empty", "off", "unavailable"].includes(scenario) ? []
    : [device("Travel keyboard", "saved", false), device("Desk speaker", "speaker", false)]
  function device(label, key, connected) {
    return { name: label, dbusPath: "/" + key, connected, adapter: { enabled: true },
      icon: connected ? "audio-headphones" : key === "saved" ? "input-keyboard" : "audio-speakers" }
  }
  function transition() { return "" }
  function routes(entry) {
    return entry?.dbusPath === "/headset"
      ? { output: "headset", label: "Audio output · Microphone", playback: "Playing · Music, Browser with a long application name", recording: "Recording · Call",
          quality: "Call mode · mSBC", sink: { ready: true, audio: { volume: 0.68, muted: false } },
          source: { ready: true, audio: { volume: 0.52, muted: true } } }
      : entry?.connected ? { output: "studio" } : {}
  }
  function bluetoothBatteries(path) {
    return path === "/headset" ? [{ path: path + "/left", percentage: 0.08 },
      { path: path + "/right", percentage: 0.74 }, { path: path + "/case", percentage: 0.5, state: "charging" }] : []
  }
  function batteries(entry) { return Device.batteries(entry, test, 0.15) }
  Rectangle {
    id: canvas
    width: 432
    height: controls.implicitHeight + 32
    color: test.controller.controlBackground
    BluetoothControls {
      id: controls
      popup: test
      closeButtonItem: test
      x: 16
      y: 16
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
    grabImage(canvas).save(data.tag + ".png")
  }
}
