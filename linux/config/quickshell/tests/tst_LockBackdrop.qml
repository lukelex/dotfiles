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
    background.present({ sharp: image, blur: image })
    tryVerify(() => background.current !== null, 1500)
    compare(background.current.opacity, 1)
    const original = background.current
    background.present({ sharp: image, blur: image, options: { smoothWallpaper: false } })
    tryVerify(() => background.current !== original, 1500)
    compare(original.active, false)
    const previous = background.current
    background.present({ sharp: image, blur: image })
    tryVerify(() => original.opacity > 0 && original.opacity < 1, 1500)
    compare(previous.opacity, 1)
    tryVerify(() => background.current === original, 4500)
    compare(previous.active, false)
    background.editing = true
    tryCompare(background, "focusAmount", 1, 1000)
    background.editing = false
    tryCompare(background, "focusAmount", 0, 1000)
  }
}
