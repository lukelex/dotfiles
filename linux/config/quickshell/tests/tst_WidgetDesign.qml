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
  QtObject {
    id: statusPreferences
    property bool busy: false
    property string error: ""
    property var errorKeys: []
    property var activeKeys: []
  }

  SettingsChoice {
    id: selector
    controller: fixture.theme
    visible: false
    model: 40
  }

  function test_popupPlacement() {
    selector.visible = true
    for (const top of [82, 150]) {
      selector.y = top
      selector.popup.open()
      tryCompare(selector.popup, "opened", true)
      const menu = selector.popup.background
      const y = menu.mapToItem(selector, 0, 0).y
      verify(y >= selector.height + 4 || y + menu.height <= -4,
             `menu at ${y} with height ${menu.height} overlaps ${selector.height}px field`)
      verify(top + y >= 0 && top + y + menu.height <= fixture.height)
      selector.popup.close()
    }
    selector.visible = false
  }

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
  UsageMeter {
    id: meter
    controller: fixture.theme
    y: 76
    width: 200
    fraction: NaN
  }
  SegmentedChoice {
    id: choice
    controller: fixture.theme
    y: 142
    width: 400
    choices: [{ label: "Limited", value: true }, { label: "100%", value: false }]
    selected: true
    visible: false
  }
  SignalSpy { id: requests; target: choice; signalName: "chosen" }
  PreferenceStatus {
    id: preferenceStatus
    controller: fixture.theme
    preferences: statusPreferences
    keys: ["display.nightTemperature"]
  }

  function test_statusAccessibility() {
    compare(status.Accessible.role, Accessible.StaticText)
    compare(status.Accessible.name, "Applying display settings")
    status.text = "Display settings could not be applied"
    status.failed = true
    compare(status.Accessible.name, status.text)
    compare(status.color, Qt.color(theme.controlWarningText))
  }

  function test_preferenceStatusMatchesSectionOperations() {
    statusPreferences.busy = true
    statusPreferences.activeKeys = ["display"]
    verify(preferenceStatus.pending)
    compare(preferenceStatus.text, "Applying changes…")

    statusPreferences.busy = false
    statusPreferences.error = "Could not apply display settings"
    statusPreferences.errorKeys = ["display"]
    verify(preferenceStatus.failed)
    compare(preferenceStatus.text, statusPreferences.error)

    statusPreferences.errorKeys = ["audio.volumeStep"]
    verify(!preferenceStatus.failed)
  }

  function test_meter() {
    verify(!meter.visible)
    meter.fraction = 0
    verify(meter.visible)
    compare(meter.children[0].width, 0)
    meter.fraction = 1.1
    compare(meter.children[0].width, meter.width)
    meter.limit = 0.8
    verify(meter.children[1].visible)
    meter.limit = 1
    verify(!meter.children[1].visible)
    meter.fraction = NaN
  }

  function test_choice() {
    choice.visible = true
    const grid = choice.children[0]
    const second = grid.children[1]
    compare(grid.columns, 2)
    grid.children[0].forceActiveFocus()
    keyClick(Qt.Key_Return)
    compare(requests.count, 0)
    keyClick(Qt.Key_Tab)
    verify(second.activeFocus)
    choice.width = 135
    compare(grid.columns, 1)
    verify(second.activeFocus)
    keyClick(Qt.Key_Space)
    compare(requests.signalArguments[0][0], false)
    verify(!second.current)
    choice.selected = false
    verify(second.current)
    choice.visible = false
  }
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
  SettingsStatus {
    id: status
    controller: fixture.theme
    y: 190
    width: 400
    text: "Applying display settings"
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
    for (const state of [false, true]) {
      mousePress(action, 40, 30)
      action.active = state
      mouseRelease(action, 40, 30)
      compare(presses.count, 1)
    }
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
