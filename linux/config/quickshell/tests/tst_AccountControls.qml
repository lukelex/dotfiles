import QtQuick
import QtTest
import ".."
import "../DesignTokens.js" as Design

TestCase {
  id: fixture
  name: "AccountControls"
  visible: true
  when: windowShown
  width: 420
  height: 640
  property bool pinned: true
  property bool dark: true
  property var controller: Object.assign({}, Design.palette(dark), {
    fontFamily: Design.typography.family,
    icon: name => Qt.resolvedUrl("../../lucide/svg/" + name + ".svg"),
    notificationService: { reduceMotion: true }
  })
  signal shown()
  signal focused()
  function requestOpen(pin) { pinned = pin }
  signal escapeRequested(var event)
  property SessionFixture service: SessionFixture {}
  component SessionFixture: QtObject {
    property var current: ({name: "test"})
    property var sessionInfo: ({suspend: true, switchUser: true, started: Date.now() - 185040000})
    property string sessionBusy: ""
    property string sessionError: ""
    property int calls: 0
    signal sessionCompleted()
    function refreshSession() {}
    function runSession(entry) { calls++; sessionBusy = entry.name }
  }
  AccountControls {
    id: panel
    width: 400
    popup: fixture
    closeButtonItem: null
  }
  function button(name) {
    return findChild(panel, name)
  }
  function init() {
    panel.width = 400
    pinned = true
    service.calls = 0
    service.sessionBusy = ""
    service.sessionError = ""
    service.sessionInfo = { suspend: true, switchUser: true }
    fixture.shown()
  }
  function test_previewConfirmation() {
    pinned = false
    waitForRendering(panel, 250)
    mouseClick(button("shutdown"))
    verify(pinned)
    panel.forceActiveFocus()
    fixture.focused()
    verify(button("cancel").activeFocus)
    keyClick(Qt.Key_Return)
    verify(button("shutdown").activeFocus)
    compare(service.calls, 0)
  }
  function test_resizeNavigation() {
    panel.width = 310
    service.sessionInfo = { hibernate: true, switchUser: true }
    button("hibernate").forceActiveFocus()
    keyClick(Qt.Key_Down)
    verify(button("logout").activeFocus)
    keyClick(Qt.Key_Down)
    verify(button("reboot").activeFocus)
    keyClick(Qt.Key_Down)
    verify(button("shutdown").activeFocus)
    keyClick(Qt.Key_Up)
    verify(button("reboot").activeFocus)
    panel.width = 400
    keyClick(Qt.Key_Left)
    verify(button("logout").activeFocus)
    compare(service.calls, 0)
  }
  function test_confirmation() {
    const restart = button("reboot")
    restart.forceActiveFocus()
    keyClick(Qt.Key_Right)
    verify(button("shutdown").activeFocus)
    keyClick(Qt.Key_Left)
    keyClick(Qt.Key_Return)
    verify(button("cancel").activeFocus)
    keyClick(Qt.Key_Escape)
    verify(restart.activeFocus)
    compare(service.calls, 0)
    keyClick(Qt.Key_Return)
    const escape = {accepted: false}
    fixture.escapeRequested(escape)
    verify(escape.accepted)
    verify(restart.activeFocus)
    keyClick(Qt.Key_Return)
    keyClick(Qt.Key_Right)
    keyClick(Qt.Key_Return)
    compare(service.sessionBusy, "Restart")
    compare(service.calls, 1)
    verify(!button("lock").enabled)
    panel.submit({name: "Lock"})
    compare(service.calls, 1)
    service.sessionBusy = ""
    service.sessionError = "Restart failed"
    compare(findChild(panel, "feedback").text, service.sessionError)
    verify(Qt.colorEqual(button("feedback").color, controller.controlWarningText))
  }
  function test_layout() {
    verify(!button("hibernate").visible)
    tryCompare(button("suspend"), "width", 400)
    dark = false
    panel.width = 240
    service.sessionInfo = {hibernate: true, switchUser: false}
    verify(!button("suspend").visible)
    verify(!button("switch-user").visible)
    tryCompare(button("hibernate"), "width", 240)
    tryCompare(button("logout"), "width", 240)
  }
}
