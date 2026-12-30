import QtQuick
import QtTest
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

  function test_repeatedEscape() {
    for (let i = 0; i < 3; ++i) {
      const host = createTemporaryObject(prompt, this)
      host.widgets = { battery: "80%" }
      host.dismissPrompt()
      wait(16)
      compare(ink(host, "80%"), 1)
      host.destroy()
    }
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
    scene.message = "Password"
    scene.showCount(2)
    scene.showLevel("Brightness", 0, false, 1500)
    verify(label.visible)
    compare(label.text, "Brightness  0%")
    scene.showLevel("Volume", 55, false, 1500)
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
