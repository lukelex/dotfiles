import QtQuick
import QtTest
import "../lock" as Lock

TestCase {
  name: "LockBackdrop"
  when: windowShown
  width: 640
  height: 360
  visible: true

  Lock.LockBackdrop {
    id: background
    anchors.fill: parent
  }
  function test_publish() {
    const image = Qt.resolvedUrl("../../lucide/svg/fingerprint.svg")
    background.present({ sharp: image, blur: image, key: "desktop" })
    tryVerify(() => background.current !== null, 1500)
    compare(background.current.opacity, 1)
    const original = background.current
    background.present({ sharp: image, blur: image, key: "desktop" })
    wait(100)
    compare(background.current, original)
    background.present({ sharp: image, blur: image, options: { smoothWallpaper: false } })
    tryVerify(() => background.current !== original, 1500)
    compare(original.active, false)
    const previous = background.current
    background.present({ sharp: image, blur: image })
    tryVerify(() => original.opacity > 0 && original.opacity < 1, 1500)
    width = 480
    wait(100)
    compare(background.current, previous)
    width = 640
    compare(previous.opacity, 1)
    // Equal shades must not compound while the two images overlap.
    const shade = findChild(background, "wallpaperShade")
    const idle = shade.opacity
    tryVerify(() => original.opacity >= 0.45, 2600)
    fuzzyCompare(shade.opacity, idle, 0.001)
    tryVerify(() => background.current === original, 4500)
    compare(previous.active, false)
    fuzzyCompare(shade.opacity, idle, 0.001)
    background.editing = true
    tryCompare(background, "focusAmount", 1, 1000)
    verify(shade.opacity > idle)
    background.editing = false
    tryCompare(background, "focusAmount", 0, 1000)
  }
}
