import QtQuick
import QtTest
import ".."
import "../DesignTokens.js" as Design

TestCase {
  id: fixture
  name: "WidgetDesign"
  visible: true
  when: windowShown
  width: 420
  height: 240
  property bool dark: true
  property var theme: Object.assign({}, Design.palette(dark), {
    fontFamily: Design.typography.family,
    icon: name => Qt.resolvedUrl("../../lucide/svg/" + name + ".svg"),
    notificationService: { reduceMotion: true }
  })

  QuickAction {
    id: action
    controller: fixture.theme
    active: true
    showState: true
    title: "Keep awake"
    iconName: "monitor"
    width: 140
    height: 60
  }
  SignalSpy { id: presses; target: action; signalName: "activated" }
  LevelSlider {
    id: slider
    controller: fixture.theme
    y: 100
    width: 200
    from: 0
    to: 100
    value: 50
    stepSize: 1
    Accessible.name: "Test level"
  }
  Item {
    id: glyph
    x: 300
    y: 100
    width: 18
    height: 18
    PanelTrigger {
      id: trigger
      controller: fixture.theme
      panelOpen: false
    }
  }

  function test_selection_data() {
    return [{ tag: "dark", dark: true }, { tag: "light", dark: false }]
  }

  function test_selection(data) {
    dark = data.dark
    presses.clear()
    mouseMove(action, 40, 30)
    const surface = action.children.find(child => child.radius !== undefined)
    compare(surface.color, Qt.color(theme.controlActiveHover))
    mousePress(action, 40, 30)
    compare(surface.color, Qt.color(theme.controlActivePressed))
    mouseRelease(action, 40, 30)
    compare(presses.count, 1)
    action.forceActiveFocus()
    compare(surface.border.width, Design.stroke.focus)
    keyClick(Qt.Key_Space)
    compare(presses.count, 2)
    action.enabled = false
    mouseClick(action, 40, 30)
    compare(presses.count, 2)
    action.enabled = true
  }

  function test_slider() {
    compare(slider.background.height, 6)
    compare(slider.height, 32)
    const extent = slider.handle.width
    mousePress(slider, 100, 16)
    mouseMove(slider, 190, 16)
    verify(slider.value > 90)
    compare(slider.handle.width, extent)
    mouseRelease(slider, 190, 16)
    action.forceActiveFocus()
    keyClick(Qt.Key_Tab)
    verify(slider.visualFocus)
    verify((slider.background as LevelTrack).focused)
    const value = slider.value
    keyClick(Qt.Key_Left)
    compare(slider.value, value - 1)
  }

  function test_triggerHandoff() {
    mouseMove(glyph, 9, 9)
    verify(trigger.containsMouse)
    const highlight = glyph.children.find(child => child.radius !== undefined)
    verify(highlight.opacity > 0)
    trigger.panelOpen = true
    compare(highlight.opacity, 0)
    compare(glyph.width, 18)
    compare(trigger.width, 26)
    verify(!trigger.activeFocus)
  }
}
