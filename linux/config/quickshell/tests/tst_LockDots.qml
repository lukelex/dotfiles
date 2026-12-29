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
}
