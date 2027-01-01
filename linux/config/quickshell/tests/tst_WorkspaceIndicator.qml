import QtQuick
import QtTest
import ".."
import "../DesignTokens.js" as Design

TestCase {
  id: test
  name: "WorkspaceIndicator"
  when: windowShown
  visible: true
  width: 420
  height: 90
  property string choice: ""
  property bool dark: true
  readonly property var theme: Object.assign({}, Design.palette(dark), {
    fontFamily: Design.typography.family,
    currentDate: new Date(2026, 0, 1, 12, 30),
    icon: name => Qt.resolvedUrl("../../lucide/svg/" + name + ".svg"),
    preferences: { value: (key, fallback) => key === "desktop.workspaceIndicator" && test.choice || fallback }
  })
  BarSettingsPreview {
    id: preview
    y: 32
    width: 400
    controller: test.theme
  }
  Item {
    width: 24
    height: 26
    WorkspaceIndicator {
      id: marker
      anchors.centerIn: parent
      controller: test.theme
      number: 10
      selected: false
      occupied: false
      foreground: test.theme.controlPrimaryText
      fontSize: 14
    }
  }

  WorkspaceStrip {
    id: strip
    controller: test.theme
    visible: false
  }

  function test_pillHover() {
    for (const darkMode of [true, false]) {
      dark = darkMode
      choice = "pills"
      marker.selected = false
      marker.occupied = false
      const pill = marker.item as Rectangle
      tryCompare(marker, "width", 16)
      marker.hovered = true
      tryCompare(pill, "opacity", theme.workspaceEmptyOpacity + 0.2)
      compare(marker.slotWidth, 20)
      marker.occupied = true
      const hovered = grabImage(marker).pixel(8, 8)
      verify(Math.abs(hovered.r - marker.foreground.r) < 0.01)
      compare(marker.slotWidth, 20)
      marker.urgent = true
      verify(Qt.colorEqual(pill.color, theme.workspaceUrgent))
      marker.urgent = false
      marker.selected = true
      verify(Qt.colorEqual(pill.color, theme.controlActiveIcon))
      marker.selected = false
      marker.hovered = false
      tryVerify(() => Math.abs(pill.color.r - marker.foreground.r) > 0.1)
      marker.occupied = false
      tryCompare(pill, "opacity", theme.workspaceEmptyOpacity)
    }
  }

  function test_rapidHoverReversal() {
    choice = "pills"
    marker.selected = false
    marker.occupied = false
    const pill = marker.item as Rectangle
    tryCompare(marker, "width", 16)
    marker.hovered = true
    tryVerify(() => pill.opacity > theme.workspaceEmptyOpacity)
    marker.hovered = false
    wait(16)
    marker.hovered = true
    tryCompare(pill, "opacity", theme.workspaceEmptyOpacity + 0.2)
    marker.hovered = false
    tryCompare(pill, "opacity", theme.workspaceEmptyOpacity)
    compare(marker.slotWidth, 20)
  }

  function test_styles() {
    for (const darkMode of [true, false]) {
      dark = darkMode
      choice = ""
      marker.selected = false
      marker.occupied = false
      compare(marker.style, "pills")
      compare(strip.color.a, 0)
      preview.width = darkMode ? 400 : 210
      preview.compact = !darkMode
      waitForPolish(preview)
      const pills = grabImage(preview)
      tryCompare(marker, "width", 16)
      compare(marker.height, 16)
      compare(marker.slotWidth, 20)
      const pill = marker.item as Rectangle
      compare(pill.opacity, theme.workspaceEmptyOpacity)
      compare(pill.color.a, 0)
      tryCompare(pill, "scale", 0.75)
      compare(pill.border.width, 2)
      verify(Qt.colorEqual(pill.border.color, theme.controlSecondaryText))
      marker.occupied = true
      compare(pill.opacity, 1)
      tryCompare(pill, "scale", 1)
      compare(pill.border.width, 1)
      verify(Qt.colorEqual(pill.border.color, theme.workspaceEdge))
      verify(Qt.colorEqual(pill.color, Qt.tint(theme.controlSecondaryText, Qt.alpha(marker.foreground, 0.35))))
      marker.selected = true
      tryCompare(marker, "width", 32)
      compare(marker.slotWidth, 36)
      verify(Qt.colorEqual(pill.color, theme.controlActiveIcon))
      verify(Qt.colorEqual(pill.border.color, theme.workspaceEdge))
      compare(marker.x + marker.width / 2, 12)
      marker.selected = false
      tryCompare(marker, "width", 16)
      compare(marker.x + marker.width / 2, 12)
      marker.urgent = true
      verify(Qt.colorEqual(pill.color, theme.workspaceUrgent))
      marker.urgent = false
      choice = "dots"
      verify(strip.color.a > 0)
      compare(marker.width, marker.height)
      choice = "numbers"
      compare((marker.item as Text).text, "10")
      tryVerify(() => !pills.equals(grabImage(preview)))
      choice = "dashes"
      compare(marker.width, 14)
      marker.selected = true
      tryCompare(marker, "width", 24)
      verify(Qt.colorEqual((marker.item as Rectangle).color, theme.controlActiveIcon))
      choice = "bars"
      tryCompare(marker, "height", 18)
      marker.selected = false
      tryCompare(marker, "height", 11)
      marker.occupied = false
      tryCompare(marker, "height", 5)
      choice = "rings"
      compare(marker.width, 14)
      const ring = marker.item as Rectangle
      compare(ring.color.a, 0)
      verify(!ring.children[0].visible)
      marker.occupied = true
      verify(ring.children[0].visible)
      marker.selected = true
      compare(ring.width, 18)
      verify(Qt.colorEqual(ring.border.color, theme.controlActiveIcon))
      choice = "applications"
      const app = marker.item as Item
      const fallback = app.children[1] as Text
      verify(fallback.visible)
      compare(fallback.text, "10")
      marker.appIcon = String(theme.icon("globe"))
      tryCompare(fallback, "visible", false)
      marker.appIcon = ""
      marker.selected = false
      choice = "arcade"
      const arcade = marker.item as ArcadeIndicator
      compare(arcade.full, true)
      marker.selected = true
      compare(arcade.active, true)
    }
  }
}
