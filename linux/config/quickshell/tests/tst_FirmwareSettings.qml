import QtQuick
import QtTest
import ".."
import "../DesignTokens.js" as Design

TestCase {
  id: test
  name: "FirmwareSettings"
  when: windowShown
  visible: true
  property bool dark: false
  property var calls: []
  QtObject {
    id: service
    property var state: ({ checked: 10000, updates: [] })
    property var snapshot: ({ supported: true, installer: true })
    readonly property int count: state.updates.length
    property bool busy: false
    property string operation: ""
    property string target: ""
    property string error: ""
    function run(action, args) { test.calls.push([action, args]) }
  }
  FirmwareSettings {
    id: page
    settingsWindow: ({ controller: Object.assign({}, Design.palette(test.dark), {
      firmware: service, fontFamily: "Sans", icon: () => ""
    }) })
  }
  function button(item, label) {
    if (item.text === label && typeof item.click === "function") return item
    for (const child of item.children) {
      const found = button(child, label)
      if (found) return found
    }
    return null
  }
  function test_devices_data() {
    return [{ tag: "light narrow", width: 280, dark: false }, { tag: "dark", width: 720, dark: true }]
  }
  function test_devices(data) {
    test.dark = data.dark
    page.width = data.width
    test.calls = []
    const device = { id: "reader", name: "Fingerprint reader", version: "2",
      description: "<p>Changes:</p><ul><li>Fix wake</li><li>Improve scans</li></ul>" }
    service.state = { checked: 10000, updates: [device] }
    wait(30)
    compare(page.notes(device), "Changes:\n• Fix wake\n• Improve scans")
    const install = button(page, "Install update")
    verify(!!install)
    verify(install.mapToItem(page, install.width, 0).x <= page.width)
    service.state = { checked: 20000, updates: [device] }
    compare(button(page, "Install update"), install)
    install.click()
    compare(test.calls.length, 0)
    button(page, "Cancel").click()
    compare(test.calls.length, 0)
    install.click()
    button(page, "Confirm installation").click()
    compare(test.calls, [["install", { id: "reader", version: "2" }]])
    service.busy = true
    verify(!install.enabled)
    service.busy = false
    service.state = { checked: 30000, updates: [] }
    tryVerify(() => !button(page, "Install update"))
    button(page, "Check Now").click()
    compare(test.calls[1][0], "check")
  }
}
