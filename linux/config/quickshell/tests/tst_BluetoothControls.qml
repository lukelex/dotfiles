import QtQuick
import QtTest
import ".."

TestCase {
  id: testCase
  name: "BluetoothControls"
  when: windowShown
  visible: true
  width: 432
  height: 640
  property bool pinned: false
  property int availableHeight: height
  property var controller: ({
    icon: () => "", fontFamily: "Sans", controlPrimaryText: "white",
    controlSecondaryText: "gray", controlSurface: "black", controlSurfaceBorder: "gray",
    controlActiveIcon: "blue", controlWarningText: "orange", controlHover: "gray",
    controlActive: "navy", controlSliderTrack: "gray"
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
  property var connectedBluetoothDevices: [{ name: "Headphones", connected: true,
    dbusPath: "/one", batteryAvailable: true, battery: 0.12, adapter: { enabled: true } }]
  property var savedDevices: [{ name: "Keyboard", connected: false,
    dbusPath: "/two", adapter: { enabled: true } }]
  function routes(device) { return device?.connected ? { output: "headphones", playback: "Playing · Music" } : {} }
  function transition() { return "" }
  function lowBattery(device) { return device.battery <= 0.15 }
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
    verify(itemWithText(controls, "+ Add device"))
    mouseClick(itemWithText(controls, "Use for audio"))
    verify(pinned)
    compare(controls.expanded, null)
    compare(pendingSink, "headphones")
    pendingSink = ""
    defaultSink = "headphones"
    verify(!itemWithText(controls, "Use for audio"))
    mouseClick(itemWithText(controls, "Headphones"))
    waitForRendering(controls)
    verify(itemWithText(controls, "Disconnect").enabled)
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
