import QtQuick
import QtTest
import "../lock" as Lock

TestCase {
  id: test
  name: "LockVisual"
  when: windowShown
  visible: true
  width: 1280
  height: 960

  Component {
    id: fixture
    Lock.LockScreen {
      promptHost: true
      liveClock: false
      now: new Date(2026, 0, 1, 12, 34)
      motion: "off"
      widgets: ({ greeting: "Hello", battery: "80%", quote: "Example" })
    }
  }
  function test_accessiblePowerPrompt() {
    const host = createTemporaryObject(fixture, test, { width: 420, height: 480,
      message: "Password", dotCount: 3, fingerprint: "ready" })
    const field = findChild(host, "passwordField")
    const notice = findChild(host, "powerNotice")
    const originalHeight = field.height
    verify(notice.visible && notice.text.includes("Ctrl+R"))
    host.largePrompt = true
    host.highContrast = true
    verify(field.height > originalHeight)
    compare(field.border.width, 3)
    host.dotCount = 0
    host.powerAction = "poweroff"
    host.message = "Enter to confirm · Esc to cancel"
    verify(notice.visible && notice.text.includes("Shut down"))
    verify(notice.y + notice.height <= host.height)
    host.secondary = true
    verify(!notice.visible)
  }
  function test_oledProtection() {
    const host = createTemporaryObject(fixture, test, { width: 960, height: 540,
      lockEpoch: 1000, cameraActive: true, microphoneActive: true })
    const clock = findChild(host, "lockClock")
    const capture = findChild(host, "captureStatus")
    const field = findChild(host, "passwordField")
    const center = clock.mapToItem(host, 0, 0)
    const prompt = field.mapToItem(host, 0, 0)
    verify(!host.oledProtection)
    host.oledProtection = true
    const first = clock.mapToItem(host, 0, 0)
    verify(first.x !== center.x || first.y !== center.y)
    host.lockEpoch++
    const second = clock.mapToItem(host, 0, 0)
    verify(first.x !== second.x)
    host.idle = true
    tryVerify(() => grabImage(host).red(5, 5) === 0)
    verify(capture.visible && clock.visible)
    const offsets = new Set()
    for (let i = 0; i < 16; i++) {
      host.now = new Date(host.now.getTime() + 60000)
      const point = clock.mapToItem(host, 0, 0)
      verify(Math.abs(point.x - center.x) <= 8 && Math.abs(point.y - center.y) <= 4)
      offsets.add(point.x + ":" + point.y)
      compare(capture.anchors.horizontalCenterOffset, point.x - center.x)
      compare(field.mapToItem(host, 0, 0), prompt)
    }
    compare(offsets.size, 16)
    host.idle = false
    compare(clock.mapToItem(host, 0, 0), second)
    tryVerify(() => grabImage(host).red(5, 5) > 0)
    host.oledProtection = false
    compare(clock.mapToItem(host, 0, 0), center)
  }
  function test_stages_data() {
    return [
      { tag: "landscape", w: 1280, h: 720 },
      { tag: "portrait", w: 540, h: 960 },
      { tag: "wide", w: 1280, h: 540 }
    ]
  }
  function test_stages(data) {
    const host = createTemporaryObject(fixture, test, { width: data.w, height: data.h })
    const deadline = findChild(host, "dimDeadline")
    const clock = findChild(host, "lockClock")
    const date = findChild(host, "lockDate")
    const system = findChild(host, "systemGroup")
    const greeting = findChild(host, "greetingGroup")
    const field = findChild(host, "passwordField")
    const grid = Array.from({ length: 63 }, (_, n) => n % 9 < 4 ? 245 : 25)
    const svg = '<svg xmlns="http://www.w3.org/2000/svg" width="900" height="700">'
      + '<rect width="900" height="700" fill="#191919"/><rect width="400" height="700" fill="#f5f5f5"/></svg>'
    host.wallpaper = { sharp: "data:image/svg+xml," + encodeURIComponent(svg), luma: grid,
      aspect: 9 / 7, shade: 0.1, options: { hideInstructions: false } }
    tryVerify(() => host.wallpaperReady)
    waitForRendering(host)
    const full = grabImage(host)
    verify(full.red(5, 5) > full.red(data.w - 5, 5))
    const y = clock.mapToItem(host, 0, 0).y
    verify(y > 0 && y + clock.height < data.h)
    verify(host.brightBehind(greeting.children[0].children[1]))
    verify(!host.brightBehind(date.children[1]))
    host.quiet = true
    compare(deadline.interval, 45000)
    verify(deadline.running)
    tryCompare(greeting, "opacity", 0)
    compare(system.opacity, 1)
    compare(date.opacity, 1)
    waitForRendering(host)
    verify(!grabImage(host).equals(full))
    deadline.triggered()
    tryCompare(date, "opacity", 0)
    tryCompare(system, "opacity", 0)
    compare(clock.mapToItem(host, 0, 0).y, y)
    waitForRendering(host)
    const dim = grabImage(host)
    verify(dim.red(5, 5) < full.red(5, 5) * 0.65)
    host.quiet = false
    tryCompare(date, "opacity", 1)
    waitForRendering(host)
    verify(grabImage(host).equals(full))
    host.message = "Password"
    host.showCount(6)
    tryCompare(field, "opacity", 1)
    verify(field.mapToItem(host, 0, field.height).y < data.h)
    host.unlocking = true
    tryCompare(host, "reveal", 0)
    waitForRendering(host)
    verify(grabImage(host).red(5, 5) > full.red(5, 5))
    // A new desktop starts on the same solid color on every output.
    host.loginSurface = true
    tryCompare(findChild(host, "transitionCover"), "opacity", 1)
    const handoff = grabImage(host)
    for (const x of [5, Math.floor(data.w / 2), data.w - 5]) {
      compare(handoff.red(x, 5), 17)
      compare(handoff.green(x, 5), 24)
      compare(handoff.blue(x, 5), 32)
    }
  }
  Lock.LockScreen {
    id: bench
    width: 960
    height: 540
    visible: false
    promptHost: true
    liveClock: false
    motion: "off"
    widgets: ({ greeting: "Hello", network: "Wi-Fi", battery: "80%" })
  }
  function benchmark_wakeAndShowPrompt() {
    bench.quiet = true
    bench.idle = true
    bench.quiet = false
    bench.message = "Password"
    bench.showCount(6)
    bench.dismissPrompt()
  }
}
