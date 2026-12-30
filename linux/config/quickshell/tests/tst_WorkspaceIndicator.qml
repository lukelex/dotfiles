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

  function test_styles() {
    for (const darkMode of [true, false]) {
      dark = darkMode
      choice = ""
      marker.selected = false
      marker.occupied = false
      compare(marker.style, "pills")
      preview.width = darkMode ? 400 : 210
      preview.compact = !darkMode
      waitForPolish(preview)
      const pills = grabImage(preview)
      tryCompare(marker, "width", 16)
      compare(marker.height, 16)
      compare(marker.slotWidth, 20)
      const pill = marker.item as Rectangle
      verify(pill.opacity < 0.5)
      marker.occupied = true
      compare(pill.opacity, 1)
      verify(Qt.colorEqual(pill.color, theme.controlActiveIcon))
      marker.selected = true
      tryCompare(marker, "width", 32)
      compare(marker.slotWidth, 36)
      verify(Qt.colorEqual(pill.color, theme.workspaceActive))
      compare(marker.x + marker.width / 2, 12)
      marker.selected = false
      tryCompare(marker, "width", 16)
      compare(marker.x + marker.width / 2, 12)
      marker.urgent = true
      verify(Qt.colorEqual(pill.color, theme.urgent))
      marker.urgent = false
      choice = "dots"
      compare(marker.width, marker.height)
      choice = "numbers"
      compare((marker.item as Text).text, "10")
      tryVerify(() => !pills.equals(grabImage(preview)))
      choice = "arcade"
      const arcade = marker.item as ArcadeIndicator
      compare(arcade.full, true)
      marker.selected = true
      compare(arcade.active, true)
    }
  }
}
