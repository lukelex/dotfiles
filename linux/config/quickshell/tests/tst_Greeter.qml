import QtQuick
import QtTest
import "../greeter"
import "../greeter/Sessions.js" as Sessions

TestCase {
  name: "Greeter"
  when: windowShown
  visible: true
  width: 640
  height: 480
  Login {
    id: login
    anchors.fill: parent
    available: true
  }
  SignalSpy { id: identified; target: login; signalName: "identify" }
  SignalSpy { id: answered; target: login; signalName: "answer" }
  SignalSpy { id: cancelled; target: login; signalName: "cancel" }
  SignalSpy { id: power; target: login; signalName: "power" }
  SignalSpy { id: brightness; target: login; signalName: "brightness" }
  SignalSpy { id: volume; target: login; signalName: "volume" }
  function test_audio() {
    volume.clear()
    login.prompt("Password", true, false)
    keyClick(Qt.Key_B)
    keyClick(Qt.Key_VolumeUp)
    compare(volume.signalArguments[0][0], 1)
    login.show = { audio: false }
    keyClick(Qt.Key_VolumeMute)
    compare(volume.count, 1)
    keyClick(Qt.Key_Return)
    compare(answered.signalArguments[0][0], "b")
    login.show = {}
  }

  function init() {
    login.reset("")
    login.users = []
    login.defaultUser = ""
    login.actions = []
    login.capsLock = false
    login.keyboardLayout = ""
    power.clear()
    brightness.clear()
    login.forceActiveFocus()
    identified.clear()
    answered.clear()
    cancelled.clear()
    keyClick(Qt.Key_A)
    keyClick(Qt.Key_Return)
    compare(identified.count, 1)
    compare(identified.signalArguments[0][0], "a")
  }
  function test_pointerActionsPreserveInputFocus() {
    login.defaultUser = "a"
    login.prompt("Password", true, false)
    keyClick(Qt.Key_B)
    const session = findChild(login, "changeSession")
    tryVerify(() => session.visible && session.enabled && session.width > 0)
    tryCompare(findChild(login, "loginFooter"), "opacity", 1)
    mouseClick(session)
    verify(login.debugSession)
    verify(findChild(login, "loginInput").activeFocus)
    keyClick(Qt.Key_C)
    compare(findChild(login, "loginInput").length, 2)
    mouseClick(findChild(login, "changeUser"))
    compare(cancelled.count, 1)
    compare(findChild(login, "loginInput").length, 0)
    compare(answered.count, 0)
    login.cancelled()
  }
  function test_accounts() {
    login.reset("")
    login.loadAccounts(["a", "b"], "b", "a")
    compare(login.account, "b")
    login.prompt("Password", true, false)
    keyClick(Qt.Key_X)
    keyClick(Qt.Key_Up)
    compare(cancelled.count, 1)
    compare(findChild(login, "loginInput").length, 0)
    compare(login.account, "b")
    login.cancelled()
    compare(login.account, "a")
    verify(findChild(login, "loginInput").activeFocus)
    const list = findChild(login, "accounts")
    tryVerify(() => !!list.itemAtIndex(2))
    mouseClick(list.itemAtIndex(2))
    verify(login.cancelling)
    login.cancelled()
    compare(login.account, "")
    login.loadAccounts(["a", "b"], "removed", "b")
    compare(login.account, "b")
    login.reset("")
    login.loadAccounts([], "b", "a")
    compare(login.account, "")
  }
  function test_preselected() {
    login.reset("")
    login.defaultUser = "demo"
    login.begin(login.defaultUser)
    login.begin(login.defaultUser)
    compare(identified.count, 2)
    login.prompt("Touch reader", false, false)
    keyClick(Qt.Key_B)
    compare(findChild(login, "loginInput").echoMode, TextInput.NoEcho)
    keyClick(Qt.Key_Return)
    compare(answered.count, 0)
    login.prompt("Password", true, false)
    keyClick(Qt.Key_F2)
    verify(login.debugSession)
    keyClick(Qt.Key_B)
    keyClick(Qt.Key_Return)
    compare(answered.signalArguments[0][0], "bb")
    login.failed("Failed")
    login.failed("Cleanup failed", false)
    keyClick(Qt.Key_B)
    verify(login.rejected)
    compare(login.selected, "demo")
    compare(findChild(login, "loginInput").text, "")
    compare(identified.count, 2)
    keyClick(Qt.Key_Return)
    compare(identified.count, 3)
    compare(login.account, "demo")
    verify(login.debugSession)
    compare(answered.count, 1)
    keyClick(Qt.Key_Escape)
    login.cancelled()
    compare(login.account, "")
    compare(login.selected, "")
  }
  function test_rememberDesktop() {
    const choices = ["i3", "debug", "start-hyprland"]
    compare(Sessions.preferred(choices, "hyprland"), 2)
    compare(Sessions.preferred(choices, "debug"), 0)
    compare(Sessions.preferred(choices, "unknown"), 0)
    compare(Sessions.preferred(["i3"], "hyprland"), 0)
    compare(Sessions.desktop("debug"), "i3")
    compare(Sessions.desktop("start-hyprland"), "hyprland")
    compare(Sessions.desktop("/bin/other"), "")
    try {
      login.sessions = choices
      login.lastDesktop = "hyprland"
      login.reset("")
      compare(login.session, "start-hyprland")
      keyClick(Qt.Key_F2)
      compare(login.session, "i3")
      login.reset("")
      compare(login.session, "start-hyprland")
    } finally {
      login.lastDesktop = ""
      login.sessions = Sessions.available
      login.reset("")
    }
  }
  function test_compactFooter() {
    const original = width
    try {
      width = 320
      login.actions = ["Suspend", "Reboot", "PowerOff"]
      login.keyboardLayout = "US"
      login.capsLock = true
      login.notice = "Try again"
      login.powerMenu = true
      const footer = findChild(login, "loginFooter")
      const keyboard = findChild(login, "keyboardStatus")
      tryVerify(() => footer.height === footer.implicitHeight && footer.height > 160)
      tryVerify(() => keyboard.mapToItem(footer, 0, keyboard.height).y <= 0)
      verify(findChild(login, "lockClock").mapToItem(login, 0, 0).y >= 0)
    } finally {
      width = original
    }
  }
  function test_footerEntrance() {
    const footer = findChild(login, "loginFooter")
    tryCompare(footer, "opacity", 1)
    const before = footer.height
    login.actions = ["Suspend", "Reboot", "PowerOff"]
    tryVerify(() => footer.height > before && footer.height < footer.implicitHeight)
    tryVerify(() => footer.height === footer.implicitHeight)
    login.prompt("Password", true, false)
    keyClick(Qt.Key_B)
    compare(footer.opacity, 1)
    compare(findChild(login, "loginInput").text, "b")
  }
  function test_expiry() {
    login.defaultUser = "demo"
    login.prompt("Password", true, false)
    keyClick(Qt.Key_B)
    const expiry = findChild(login, "expiry")
    compare(expiry.interval, 60000)
    expiry.triggered()
    compare(cancelled.count, 1)
    login.cancelled()
    compare(findChild(login, "loginInput").text, "")
    compare(login.selected, "demo")
    compare(answered.count, 0)
  }
  function test_powerSessionCheck() {
    login.reset("")
    login.actions = ["Reboot", "PowerOff"]
    const warning = findChild(login, "sessionWarning")
    for (const status of ["occupied", "unknown", "clear"]) {
      keyClick(Qt.Key_F10)
      verify(login.checking)
      keyClick(Qt.Key_Return)
      compare(power.count, 0)
      login.sessionStatus = status
      compare(warning.visible, status !== "clear")
      keyClick(Qt.Key_Escape)
      compare(login.sessionStatus, "")
    }
    keyClick(Qt.Key_F9)
    login.sessionStatus = "occupied"
    keyClick(Qt.Key_Return)
    compare(power.count, 1)
    compare(power.signalArguments[0][0], "Reboot")
  }
  function test_power() {
    login.actions = ["Reboot", "Suspend"]
    login.prompt("Password", true, false)
    keyClick(Qt.Key_B)
    const menu = findChild(login, "powerMenu")
    const footer = findChild(login, "loginFooter")
    tryVerify(() => footer.height > 32 && footer.height === footer.implicitHeight)
    mouseClick(menu)
    verify(login.powerMenu)
    keyClick(Qt.Key_Escape)
    verify(!login.powerMenu)
    compare(findChild(login, "loginInput").length, 1)
    keyClick(Qt.Key_F10)
    compare(cancelled.count, 0)
    keyClick(Qt.Key_F9)
    compare(cancelled.count, 1)
    compare(findChild(login, "loginInput").text, "")
    keyClick(Qt.Key_Return)
    compare(power.count, 0)
    login.cancelled()
    compare(login.confirmation, "Reboot")
    keyClick(Qt.Key_Escape)
    compare(login.confirmation, "")
    keyClick(Qt.Key_F8)
    keyClick(Qt.Key_Return)
    keyClick(Qt.Key_Return)
    compare(power.count, 1)
    compare(power.signalArguments[0][0], "Suspend")
    compare(answered.count, 0)
  }
  function test_keyboard() {
    login.capsLock = true
    login.keyboardLayout = "US Mac"
    login.prompt("Password", true, false)
    compare(findChild(login, "keyboardStatus").text, "Caps Lock  ·  US Mac")
    keyClick(Qt.Key_B)
    keyClick(Qt.Key_MonBrightnessUp)
    compare(brightness.count, 1)
    compare(brightness.signalArguments[0][0], 1)
    login.level(45)
    compare(findChild(login, "lockLevel").text, "Brightness  45%")
    compare(findChild(login, "loginInput").text, "b")
  }
  function test_earlyTypingNeverBecomesVisible() {
    const field = findChild(login, "loginInput")
    keyClick(Qt.Key_B)
    compare(field.echoMode, TextInput.NoEcho)
    compare(field.text, "b")
    login.prompt("Code", true, true)
    compare(field.text, "")
    compare(field.echoMode, TextInput.Normal)
    compare(answered.count, 0)
  }
  function test_prompts() {
    const field = findChild(login, "loginInput")
    login.prompt("Info", false, false)
    keyClick(Qt.Key_Return)
    compare(answered.count, 0)
    login.prompt("Password", true, false)
    keyClick(Qt.Key_B)
    compare(field.echoMode, TextInput.NoEcho)
    keyClick(Qt.Key_Return)
    keyClick(Qt.Key_Return)
    compare(field.text, "")
    compare(answered.count, 1)
    compare(answered.signalArguments[0][0], "b")
    login.prompt("Code", true, true)
    compare(field.echoMode, TextInput.Normal)
    keyClick(Qt.Key_C)
    keyClick(Qt.Key_Return)
    compare(answered.count, 2)
    compare(answered.signalArguments[1][0], "c")
  }
  function test_wayland() {
    login.reset("")
    login.sessions = ["i3", "debug", "start-hyprland"]
    keyClick(Qt.Key_F2)
    keyClick(Qt.Key_F2)
    compare(login.sessionName, "Hyprland")
    const target = Sessions.launch(login.session)
    compare(target.command, ["/usr/bin/start-hyprland"])
    verify(target.environment.includes("XDG_SESSION_TYPE=wayland"))
    compare(Sessions.launch("unknown"), null)
    login.failed("Retry")
    compare(login.sessionName, "Hyprland")
    login.reset("")
    login.sessions = Sessions.available
  }
  function test_session() {
    login.reset("")
    keyClick(Qt.Key_A)
    keyClick(Qt.Key_F2)
    verify(login.debugSession)
    keyClick(Qt.Key_Return)
    compare(login.account, "a")
    keyClick(Qt.Key_F2)
    verify(login.debugSession)
    login.reset("Failed")
    verify(!login.debugSession)
  }
  function test_cancel() {
    login.prompt("Password", true, false)
    keyClick(Qt.Key_B)
    keyClick(Qt.Key_Escape)
    keyClick(Qt.Key_Escape)
    login.prompt("Late", true, true)
    keyClick(Qt.Key_Return)
    compare(cancelled.count, 1)
    compare(answered.count, 0)
    compare(findChild(login, "loginInput").text, "")
    login.reset("Failed")
    compare(login.account, "")
    compare(login.notice, "Failed")
  }
}
