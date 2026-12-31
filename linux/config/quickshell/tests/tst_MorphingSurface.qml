import QtQuick
import QtTest
import ".."

TestCase {
  id: testCase
  name: "MorphingSurface"
  when: windowShown
  visible: true
  width: 448
  height: 240

  Rectangle {
    id: scene
    width: 448
    height: 240
    color: "black"
    MorphingSurface {
      id: surface
      anchors.fill: parent
      trigger: Qt.rect(392, 5, 30, 30)
      clipAbove: bar.visible ? bar.height : 0
      body: Qt.rect(0, 46, 432, 180)
      controller: ({ controlBackground: "white", controlBorder: "white" })
      reducedMotion: false
    }
    Rectangle {
      parent: surface.contentItem
      anchors.fill: parent
      color: "red"
      MouseArea {
        id: action
        anchors.fill: parent
      }
    }
    Rectangle {
      id: bar
      width: parent.width
      height: 40
      color: "black"
      clip: true
      visible: false
      Loader {
        active: bar.visible
        sourceComponent: surface.outline
        width: scene.width
        height: scene.height
      }
    }
  }

  SignalSpy { id: clicks; target: action; signalName: "clicked" }
  SignalSpy { id: closed; target: surface; signalName: "collapsed" }

  MorphingSurface {
    id: neighbor
    visible: false
    controller: surface.controller
    reducedMotion: false
    trigger: Qt.rect(362, 5, 30, 30)
    body: Qt.rect(0, 46, 432, 300)
  }
  QtObject {
    id: previewHost
    property var currentPreview: null
    property Item contentItem: scene
    property int gaps: 0
    onCurrentPreviewChanged: if (!currentPreview) gaps++
  }
  MorphPreview { id: first; window: previewHost; surface: testCase.firstSurface }
  MorphPreview { id: second; window: previewHost; surface: neighbor }
  readonly property alias firstSurface: surface

  function init() {
    first.visible = false
    second.visible = false
    previewHost.gaps = 0
    neighbor.reducedMotion = false
    neighbor.windowLeft = 0
    neighbor.reset()
    bar.visible = false
    surface.trigger = Qt.rect(392, 5, 30, 30)
    surface.reset()
    surface.reducedMotion = false
    clicks.clear()
    closed.clear()
  }

  function test_swipeRetargetsCurrentOutline() {
    first.visible = true
    surface.progress = 1
    surface.animate(false)
    second.visible = true
    neighbor.animate(true)
    verify(first.visible && second.visible)
    compare(surface.fadingInto, neighbor)
    compare(neighbor.frame.left.neck, surface.frame.left.neck)
    compare(neighbor.frame.bottom, surface.frame.bottom)
    // Switch again while the neck is between icons.
    neighbor.travel = 0.4
    compare(neighbor.frame.left.neck, 380.5)
    compare(neighbor.frame.right.edge - neighbor.frame.left.edge, 431)
    neighbor.releaseOutgoing()
    first.visible = true
    surface.animate(true)
    verify(first.visible && !second.visible)
    verify(surface.slideDuration < neighbor.slideDuration)
    compare(previewHost.gaps, 0)
    compare(surface.frame.left.neck, neighbor.frame.left.neck)
    compare(surface.frame.bottom, neighbor.frame.bottom)
    neighbor.reset()
    tryCompare(surface, "travel", 1)
    compare(surface.frame.left.neck, 392.5)
    compare(surface.frame.bottom, 225.5)
  }

  function test_swipeDuringOpening() {
    first.visible = true
    surface.progress = 0.42
    neighbor.windowLeft = 80
    second.visible = true
    compare(neighbor.progress, 0.42)
    compare(surface.fadingInto, neighbor)
    compare(neighbor.frame.left.neck + neighbor.windowLeft, surface.frame.left.neck)
    compare(neighbor.frame.left.edge + neighbor.windowLeft, surface.frame.left.edge)
    neighbor.animate(true)
    neighbor.reducedMotion = true
    compare(neighbor.progress, 1)
    compare(neighbor.travel, 1)
    verify(!first.visible)
    compare(surface.fadingInto, null)
    compare(neighbor.frame.left.neck, 362.5)
    surface.reducedMotion = true
    first.visible = true
    surface.animate(true)
    compare(surface.travel, 1)
    compare(surface.frame.left.neck, 392.5)
  }

  function test_barOutlineMatchesPopup_data() {
    return [
      { tag: "right icon", trigger: Qt.rect(392, 5, 30, 30) },
      { tag: "clock and date", trigger: Qt.rect(100, 4, 232, 32) },
      { tag: "overhanging icon", trigger: Qt.rect(408, 5, 30, 30) }
    ]
  }

  function test_barOutlineMatchesPopup(data) {
    surface.trigger = data.trigger
    for (const progress of [0, 0.25, 0.6, 1]) {
      surface.progress = progress
      bar.visible = false
      waitForRendering(scene, 100)
      const single = grabImage(scene)
      bar.visible = true
      compare(surface.clipAbove, 40)
      waitForRendering(scene, 100)
      const split = grabImage(scene)
      verify(single.equals(split), "bar and popup differ at progress " + progress)
    }
  }

  function test_calendarJoinAcrossDifferentBackdrops() {
    const original = surface.controller
    try {
      surface.controller = { controlBackground: "#D9171A20", controlBorder: "white" }
      surface.trigger = Qt.rect(100, 4, 232, 32)
      surface.progress = 1
      bar.color = "skyblue"
      bar.visible = true
      waitForRendering(scene)
      const image = grabImage(scene)
      compare(image.pixel(216, 39), image.pixel(216, 40))
    } finally {
      surface.controller = original
      bar.color = "black"
    }
  }

  function test_geometryAndInput() {
    surface.progress = 0.45
    compare(surface.contentItem.width, 432)
    compare(surface.contentItem.height, 180)
    waitForRendering(scene)
    const partial = grabImage(scene)
    compare(partial.pixel(407, 20), Qt.color("white"))
    compare(partial.pixel(407, 44), Qt.color("white"))
    compare(partial.pixel(18, 100), Qt.color("black"))
    compare(partial.pixel(300, 26), Qt.color("black"))
    mouseClick(scene, 340, 100)
    compare(clicks.count, 0)
    surface.progress = 1
    waitForRendering(scene)
    const open = grabImage(scene)
    compare(open.pixel(18, 100), Qt.color("red"))
    compare(open.pixel(1, 47), Qt.color("black"))
    compare(open.pixel(200, 44), Qt.color("black"))
    const shade = open.pixel(200, 47)
    verify(shade.r < 1 && shade.r > 0.8)
    compare(open.pixel(200, 50), Qt.color("white"))
    mouseClick(scene, 340, 100)
    compare(clicks.count, 1)
  }

  function test_interruptions() {
    // Reverse at known positions. Polling for intermediate frames can miss
    // an entire short transition on a busy or low-refresh display.
    surface.progress = 0.65
    surface.animate(true)
    verify(surface.opening)
    surface.animate(false)
    verify(!surface.opening)
    compare(surface.progress, 0.65)
    surface.progress = 0.4
    surface.animate(true)
    compare(surface.progress, 0.4)
    tryCompare(surface, "progress", 1)
    verify(!surface.opening)
    compare(closed.count, 0)
    surface.animate(false)
    tryCompare(closed, "count", 1)
    compare(surface.progress, 0)
  }

  function test_reducedMotion() {
    surface.animate(true)
    surface.reducedMotion = true
    verify(!surface.opening)
    compare(surface.progress, 1)
    surface.animate(false)
    compare(surface.progress, 0)
    compare(closed.count, 1)
    surface.animate(true)
    compare(surface.progress, 1)
  }
}
