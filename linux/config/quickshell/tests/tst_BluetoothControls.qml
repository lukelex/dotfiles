import QtQuick
import QtTest
import ".."
import "../BluetoothDevice.js" as Device

TestCase {
  id: testCase
  name: "BluetoothControls"
  when: windowShown
  visible: true
  width: 432
  height: 640
  property bool pinned: false
  property Row headerActions: Row { parent: testCase; x: 350 }
  property int availableHeight: height
  property var controller: ({
    icon: name => Qt.resolvedUrl("../../lucide/svg/" + name + ".svg"), fontFamily: "Sans", controlPrimaryText: "white",
    controlSecondaryText: "gray", controlBackground: "black", controlSurface: "black", controlSurfaceBorder: "gray",
    controlActiveIcon: "blue", controlWarningText: "orange", controlHover: "gray",
    controlActive: "navy", controlSliderTrack: "gray", controlSliderFill: "blue"
  })
  property var service: testCase
  property var manager: testCase
  property bool ready: true
  property string error: ""
  property string pendingPath: ""
  property string pendingAction: ""
  property string resultPath: ""
  property bool bluetoothAvailable: true
  property bool bluetoothEnabled: true
  property bool bluetoothChanging: false
  property bool bluetoothBlocked: false
  property string bluetoothError: ""
  property var watchedAudio: testCase
  property string defaultSink: ""
  property string pendingSink: ""
  property bool busy: false
  property var connectedBluetoothDevices: [{ name: "Headphones", connected: true, icon: "audio-headphones",
    dbusPath: "/one", batteryAvailable: true, battery: 0.12, adapter: { enabled: true } }]
  property var savedDevices: [{ name: "Keyboard", connected: false,
    dbusPath: "/two", adapter: { enabled: true } }]
  property var sink: ({ ready: true, audio: { volume: 0.45, muted: false } })
  function routes(device) { return device?.connected ? { output: "headphones", playback: "Playing · Music", sink } : {} }
  function transition() { return "" }
  property var reports: []
  function bluetoothBatteries(path) { return reports }
  function batteries(device) { return Device.batteries(device, testCase, 0.15) }
  function percentageText(value) { return Math.round(value * 100) + "%" }
  function requestOpen(pin) { pinned = pin }
  function run(action, path) { pendingAction = action; pendingPath = path }
  function setDefaultSink(route) { pendingSink = route }

  BluetoothControls {
    id: controls
    popup: testCase
    closeButtonItem: testCase
    width: 300
  }
  function itemWithText(root, text) {
    if (root.visible && root.text === text) return root
    for (const child of root.children) {
      const found = itemWithText(child, text)
      if (found) return found
    }
    return null
  }
  function test_actions() {
    waitForRendering(controls)
    verify(itemWithText(controls, "12%"))
    verify(itemWithText(controls, "Playing · Music"))
    verify(itemWithText(controls, "Low battery"))
    verify(findChild(headerActions, "addBluetoothDevice").visible)
    reports = [{ path: "/one/left", percentage: 0.82 }, { path: "/one/right", percentage: 0.74 },
      { path: "/one/case", percentage: 0.46, state: "charging" }]
    wait(0)
    verify(itemWithText(controls, "L 82%"))
    verify(itemWithText(controls, "R 74%"))
    verify(itemWithText(controls, "Case 46%"))
    verify(!itemWithText(controls, "12%"))
    compare(controls.expanded, null)
    waitForRendering(controls, 250)
    for (const text of ["L 82%", "R 74%", "Case 46%"]) {
      const label = itemWithText(controls, text)
      const corner = label.mapToItem(controls, label.width, label.height)
      verify(corner.x <= controls.width && corner.y < itemWithText(controls, "Use for audio").mapToItem(controls, 0, 0).y)
    }
    reports = []
    wait(0)
    mouseClick(itemWithText(controls, "Use for audio"))
    verify(pinned)
    compare(controls.expanded, null)
    compare(pendingSink, "headphones")
    pendingSink = ""
    defaultSink = "headphones"
    verify(!itemWithText(controls, "Use for audio"))
    mouseClick(itemWithText(controls, "Headphones"))
    waitForRendering(controls, 250)
    verify(itemWithText(controls, "Disconnect").enabled)
    const level = itemWithText(controls, "45%").parent
    mouseClick(level.children[0])
    verify(sink.audio.muted)
    const slider = level.children[2]
    mousePress(slider, 15, 16)
    sink = { ready: true, audio: { volume: 0.8, muted: false } }
    mouseMove(slider, 90, 16)
    mouseRelease(slider, 90, 16)
    compare(sink.audio.volume, 0.8)
    mouseClick(itemWithText(controls, "Disconnect"))
    compare(pendingPath, "/one")
    compare(pendingAction, "disconnect")
    verify(itemWithText(controls, "Connect"))
    pendingPath = ""
    pendingAction = ""
    ready = false
    mouseClick(itemWithText(controls, "Connect"))
    compare(pendingPath, "")
    const original = savedDevices
    savedDevices = [{ name: "Replacement", connected: false, dbusPath: "/two", adapter: { enabled: true } }]
    ready = true
    compare(pendingPath, "")
    savedDevices = original
    ready = false
    wait(0)
    mouseClick(itemWithText(controls, "Connect"))
    ready = true
    compare(pendingPath, "/two")
    compare(pendingAction, "connect")
    verify(itemWithText(controls, "Connecting…"))
    pendingPath = ""
    pendingAction = ""
    resultPath = "/two"
    error = "Connection failed."
    verify(itemWithText(controls, "Connection failed."))
    mouseClick(itemWithText(controls, "Retry"))
    compare(pendingPath, "/two")
    bluetoothEnabled = false
    verify(!itemWithText(controls, "Headphones"))
    verify(itemWithText(controls, "Bluetooth off"))
  }
}
