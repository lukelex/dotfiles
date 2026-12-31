import QtQuick
import QtTest
import ".." as Shell
import "../lock" as Lock

TestCase {
  name: "LockDots"
  when: windowShown
  width: 640
  height: 480
  visible: true

  Lock.LockScreen {
    id: scene
    anchors.fill: parent
    promptHost: true
  }

  function ink(item, value) {
    if (!item.visible) return 0
    let amount = item.text === value && item.color !== undefined ? 1 : 0
    for (const child of item.children)
      amount += ink(child, value)
    return amount * item.opacity
  }

  Component {
    id: prompt
    Lock.LockScreen { width: 640; height: 480; promptHost: true }
  }

  Component {
    id: saver
    Lock.LockScreen {
      width: 960
      height: 720
      widgets: ({ greeting: "Hello", battery: "80%", quote: "Today" })
    }
  }

  function test_personalizationAndSecondaryDisplay() {
    const host = createTemporaryObject(saver, this, { motion: "off" })
    const clock = findChild(host, "lockClock")
    const status = findChild(host, "systemGroup")
    const normalSize = clock.font.pixelSize
    const center = clock.mapToItem(host, 0, 0).y
    host.widgets = { clockSize: "compact", clockPosition: "upper", statusPosition: "left",
      battery: "󰁹 12%", lowThreshold: 15, greeting: "Hello" }
    tryVerify(() => clock.mapToItem(host, 0, 0).y < center)
    verify(clock.font.pixelSize < normalSize)
    compare(status.x, 0)
    const battery = findChild(host, "batteryReading")
    compare(battery.symbol, "battery-warning")
    host.widgets = { battery: "󰂄 12%", greeting: "Hello" }
    compare(battery.symbol, "battery-charging")
    verify(!battery.warning)
    host.secondary = true
    host.message = "Password"
    host.capsLock = true
    host.fingerprint = "ready"
    verify(clock.visible)
    verify(!status.visible)
    verify(!findChild(host, "passwordField").visible)
    verify(!findChild(host, "keyboardStatus").visible)
    compare(findChild(host, "fingerprintHint").opacity, 0)
  }

  Shell.BatteryIcon {
    id: barBattery
    visible: false
    controller: ({ icon: name => Qt.resolvedUrl("../../lucide/svg/" + name + ".svg") })
    contrast: "black"
    percentage: 0
    charging: false
  }

  function test_barBatteryThreshold() {
    const host = createTemporaryObject(saver, this)
    const battery = findChild(host, "batteryReading")
    for (const charging of [false, true]) {
      barBattery.charging = charging
      for (const level of [18, 15, 14, 0]) {
        barBattery.percentage = level
        host.widgets = { battery: (charging ? "󰂄 " : "󰁹 ") + level + "%", lowThreshold: 20 }
        compare(battery.warning, barBattery.low)
        compare(battery.symbol, barBattery.iconName)
        compare(battery.warning, !charging && level < 15)
      }
    }
  }

  function test_widgetEntrance() {
    const host = createTemporaryObject(saver, this)
    const greeting = findChild(host, "greetingGroup")
    const system = findChild(host, "systemGroup")
    const bottom = findChild(host, "bottomGroup")
    compare(greeting.opacity, 0)
    tryVerify(() => greeting.opacity > system.opacity && system.opacity > bottom.opacity
      && bottom.opacity > 0 && greeting.opacity < 1, 500)
    tryCompare(bottom, "opacity", 1)
    compare(ink(host, "Hello"), 1)
    compare(ink(host, "80%"), 1)
    compare(ink(host, "Today"), 1)
    host.message = "Password"
    tryVerify(() => ink(host, "Hello") > 0 && ink(host, "Hello") < 1)
    host.dismissPrompt()
    tryVerify(() => ink(host, "Hello") === 1)
    compare(host.widgetProgress, 1)
  }

  function test_privacyOnOutputChange() {
    const host = createTemporaryObject(saver, this, { promptHost: true, personalDetails: "built-in only",
      outputName: "eDP-1", microphoneActive: true, cameraActive: true,
      widgets: { greeting: "Alex", network: "Private Wi-Fi", security: "Account history", media: "Track",
        previews: ["Message"], notifications: "1 notification", quote: "Personal quote" } })
    const details = ["Alex", "Private Wi-Fi", "Account history", "Track", "Message", "Personal quote"]
    tryVerify(() => details.every(value => ink(host, value) > 0))
    host.outputName = "DP-1"
    for (const value of details) compare(ink(host, value), 0)
    compare(ink(host, "1 notification"), 1)
    verify(findChild(host, "captureStatus").visible)
    host.outputName = ""
    verify(host.conceal)
    host.outputName = "LVDS-1"
    verify(!host.conceal)
    host.personalDetails = "never"
    verify(host.conceal)
    host.personalDetails = "all displays"
    host.outputName = "HDMI-A-1"
    verify(!host.conceal)
    host.secondary = true
    verify(host.conceal)
  }

  function test_scannerOutagePreservesInput() {
    const host = createTemporaryObject(prompt, this, { motion: "off" })
    const hint = findChild(host, "scannerFeedback")
    host.fingerprint = "recovering"
    verify(hint.text.includes("reconnecting"))
    host.fingerprint = "unavailable"
    verify(hint.text.includes("unavailable"))
    host.message = "Password"
    host.showCount(5)
    host.fingerprint = "password"
    verify(hint.text.includes("password"))
    host.fingerprint = "ready"
    verify(hint.text.includes("Enter"))
    compare(host.dotCount, 5)
    verify(!host.unlocking)
  }

  function test_lateWidgets() {
    const host = createTemporaryObject(prompt, this)
    wait(400)
    host.widgets = { media: "New track", previews: ["Preview"] }
    tryVerify(() => ink(host, "New track") > 0 && ink(host, "New track") < 1
      && ink(host, "Preview") > 0 && ink(host, "Preview") < 1, 500)
    tryVerify(() => ink(host, "New track") === 1 && ink(host, "Preview") === 1)
    host.widgets = { media: "Changed", previews: ["Preview"] }
    compare(ink(host, "Preview"), 1)
    host.widgets = {}
    compare(ink(host, "Preview"), 0)
    tryVerify(() => ink(host, "New track") === 0 && ink(host, "Changed") === 0)
  }

  function test_repeatedEscape() {
    for (let i = 0; i < 3; ++i) {
      const host = createTemporaryObject(prompt, this)
      host.widgets = { battery: "80%" }
      host.dismissPrompt()
      wait(16)
      compare(ink(host, "80%"), 1)
      compare(ink(host, Qt.formatTime(host.now, "HH:mm")), 1)
      host.destroy()
    }
  }

  function test_resumeAndUnlockStatus() {
    const host = createTemporaryObject(prompt, this, {capsLock: true, cameraActive: true})
    host.now = new Date(0)
    host.prepareForSleep(true)
    compare(host.now.getTime(), 0)
    host.prepareForSleep(false)
    verify(Math.abs(host.now.getTime() - Date.now()) < 1000)
    host.showLevel("Volume", 30, false, 5000)
    const popup = findChild(host, "levelPopup")
    tryCompare(popup, "opacity", 1)
    host.unlocking = true
    tryCompare(host, "reveal", 0)
    for (const name of ["captureStatus", "keyboardStatus", "levelPopup"])
      tryCompare(findChild(host, name), "opacity", 0)
  }

  function test_idleShade() {
    const host = createTemporaryObject(prompt, this)
    const shade = findChild(host, "idleShade")
    compare(shade.opacity, 0)
    host.idle = true
    tryVerify(() => shade.opacity > 0 && shade.opacity < 0.45)
    host.idle = false
    tryCompare(shade, "opacity", 0, 500)
    host.motion = "off"
    host.idle = true
    tryCompare(shade, "opacity", 0.45)
    host.unlocking = true
    tryCompare(shade, "opacity", 0)
  }

  function test_motionLevels() {
    const host = createTemporaryObject(prompt, this, {motion: "off"})
    compare(host.timing(380), 0)
    host.motion = "reduced"
    compare(host.timing(380), 100)
    verify(!host.travel)
    host.rejected = true
    wait(60)
    compare(findChild(host, "passwordField").anchors.horizontalCenterOffset, 0)
  }

  function test_authFeedback() {
    const host = createTemporaryObject(prompt, this)
    const field = findChild(host, "passwordField")
    const icon = findChild(host, "readerIcon")
    host.message = "Authentication failed"
    host.rejected = true
    tryVerify(() => field.anchors.horizontalCenterOffset !== 0)
    host.rejected = false
    compare(field.anchors.horizontalCenterOffset, 0)
    host.showCount(3)
    host.fingerprint = "retry"
    tryVerify(() => icon.scale < 1)
    host.fingerprint = "matched"
    tryVerify(() => icon.scale > 1)
    tryCompare(icon, "scale", 1)
    compare(host.dotCount, 3)
    verify(!host.unlocking)
  }

  function test_resume() {
    scene.dismissPrompt()
    scene.liveClock = false
    scene.now = new Date(2026, 1, 1, 9, 15)
    scene.widgets = { battery: "80%" }
    tryCompare(scene, "reveal", 1)
    tryVerify(() => ink(scene, "09:15") === 1 && ink(scene, "80%") === 1)
    scene.now = new Date(2026, 1, 1, 12, 30)
    scene.widgets = { battery: "72%" }
    tryVerify(() => ink(scene, "09:15") > 0 && ink(scene, "12:30") > 0
      && ink(scene, "80%") > 0 && ink(scene, "72%") > 0, 400)
    tryVerify(() => ink(scene, "12:30") === 1 && ink(scene, "72%") === 1)
    scene.widgets = {}
    scene.liveClock = true
  }

  function test_levelDuringPrompt() {
    const label = findChild(scene, "lockLevel")
    const popup = findChild(scene, "levelPopup")
    scene.message = "Password"
    scene.showCount(2)
    scene.showLevel("Brightness", 0, false, 1500)
    verify(label.visible)
    tryVerify(() => popup.opacity > 0 && popup.opacity < 1)
    tryCompare(popup, "opacity", 1)
    compare(label.text, "Brightness  0%")
    scene.showLevel("Volume", 55, false, 1500)
    compare(popup.opacity, 1)
    compare(label.text, "Volume  55%")
    scene.showLevel("Microphone", 0, true, 80)
    scene.showLevel("Notification", 10, false, 1500)
    compare(label.text, "Microphone  Muted")
    tryCompare(label, "visible", false, 500)
    compare(scene.dotCount, 2)
    scene.dismissPrompt()
  }

  function test_firstDotAndBurst() {
    const field = findChild(scene, "passwordField")
    const first = findChild(field, "maskDot0")
    scene.message = "Password"
    scene.showCount(1)
    for (let i = 0; i < 6; ++i) {
      wait(16)
      fuzzyCompare(first.x + first.width / 2, field.width / 2, 0.01)
    }
    scene.showCount(16)
    const last = findChild(field, "maskDot15")
    for (let i = 0; i < 10; ++i) {
      verify(first.x >= field.radius)
      verify(last.x + last.width <= field.width - field.radius)
      wait(16)
    }
    scene.showCount(0)
    scene.showCount(1)
    fuzzyCompare(first.x + first.width / 2, field.width / 2, 0.01)
  }

  function test_optionalWidgets() {
    scene.dismissPrompt()
    scene.widgets = { showClock: false, showDate: false, showInstructions: false, showFingerprintHint: false }
    scene.fingerprint = "ready"
    compare(findChild(scene, "lockClock").visible, false)
    compare(findChild(scene, "lockDate").visible, false)
    compare(findChild(scene, "typingHint").opacity, 0)
    const fingerprint = findChild(scene, "fingerprintHint")
    tryCompare(fingerprint, "opacity", 0)
    scene.fingerprint = "retry"
    tryCompare(fingerprint, "opacity", 1)
    scene.message = "Password"
    tryCompare(findChild(scene, "passwordField"), "opacity", 1)
    scene.widgets = { showClock: true, showDate: false }
    compare(findChild(scene, "lockClock").visible, true)
    compare(findChild(scene, "lockDate").visible, false)
  }
  function test_statusDuringAuthentication() {
    scene.dismissPrompt()
    scene.keyboardLayout = "English (US)"
    const keyboard = findChild(scene, "keyboardStatus")
    const privacy = findChild(scene, "captureStatus")
    compare(keyboard.text, "")
    scene.capsLock = true
    compare(keyboard.text, "Caps Lock")
    scene.message = "Password"
    verify(keyboard.text.includes("English (US)"))
    scene.microphoneActive = true
    scene.cameraActive = true
    verify(privacy.visible && privacy.text.includes("Camera active"))
    scene.cameraActive = false
    compare(privacy.text, "Microphone active")
    scene.microphoneActive = false
    compare(privacy.visible, false)
  }
}
