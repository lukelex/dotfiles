pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import QtTest
import "../.."
import "../../DesignTokens.js" as Design

TestCase {
  id: test
  name: "SettingsVisual"
  visible: true
  when: windowShown
  width: 760
  // The wide lock preview scales with its width, including the expanded error case.
  height: 1800
  property bool dark: true
  property bool compact: false
  property bool wayland: false
  property bool expanded: false
  readonly property var theme: Object.assign({}, Design.palette(dark), {
    fontFamily: Design.typography.family,
    currentDate: new Date(2026, 0, 15, 14, 32),
    icon: name => Qt.resolvedUrl("../../../lucide/svg/" + name + ".svg"),
    preferences: {
      compact: test.compact,
      value: (key, fallback) => key === "desktop.density" ? (test.compact ? "compact" : "comfortable") : fallback
    }
  })
  Rectangle {
    id: canvas
    width: test.compact ? 320 : 696
    height: body.implicitHeight + 32
    color: test.theme.controlBackground
    ColumnLayout {
      id: body
      x: 16
      y: 16
      width: canvas.width - 32
      spacing: Design.spacing.section
      SettingsSection {
        Layout.fillWidth: true
        controller: test.theme
        title: "Desktop & bar"
        iconName: "settings"
        BarSettingsPreview { Layout.fillWidth: true; controller: test.theme }
        SettingsToggle {
          id: toggle
          Layout.fillWidth: true
          controller: test.theme
          text: "Open panels when the pointer rests on the bar"
          checked: test.expanded
        }
        SettingsChoice {
          Layout.fillWidth: true
          enabled: test.expanded
          controller: test.theme
          model: ["External display · A very long device name that must fit on smaller screens"]
        }
      }
      SettingsSection {
        id: details
        Layout.fillWidth: true
        controller: test.theme
        title: "Quiet hours"
        summary: "Weekdays · 22:00–08:00"
        iconName: "clock"
        collapsible: true
        expanded: test.expanded
        onToggled: test.expanded = !test.expanded
        statusError: true
        statusText: expanded ? "The end time must differ from the start time." : ""
        RowLayout {
          SettingsButton { controller: test.theme; text: "Discard" }
          SettingsButton { controller: test.theme; text: "Apply"; primary: true }
        }
      }
      LockSettingsPreview {
        visible: test.wayland
        Layout.fillWidth: true
        controller: test.theme
        wallpaper: ""
        daylightLibrary: ({ mode: "still" })
      }
      SettingsSection {
        visible: !test.wayland
        Layout.fillWidth: true
        controller: test.theme
        title: "Mouse & trackpad"
        iconName: "mouse"
        Text {
          Layout.fillWidth: true
          font.family: test.theme.fontFamily
          font.pixelSize: Design.typography.body
          color: test.theme.controlSecondaryText
          wrapMode: Text.Wrap
          text: "No supported pointing devices detected."
        }
      }
    }
  }

  function test_capture_data() {
    const cases = []
    for (const palette of ["dark", "light"])
      for (const size of ["compact", "comfortable"])
        for (const session of ["wayland", "x11"])
          cases.push({ tag: [palette, size, session].join("-"), palette, size, session })
    return cases
  }
  function test_capture(data) {
    dark = data.palette === "dark"
    compact = data.size === "compact"
    wayland = data.session === "wayland"
    expanded = false
    toggle.forceActiveFocus(Qt.TabFocusReason)
    tryVerify(() => toggle.activeFocus && details.width === body.width)
    for (const state of ["closed", "open"]) {
      if (state === "open") {
        mouseClick(details, 40, 24)
        tryCompare(details, "expanded", true)
      }
      waitForRendering(canvas)
      verify(canvas.height <= test.height, data.tag + " exceeds the capture surface")
      verify(toggle.width <= details.width)
      grabImage(canvas).save(data.tag + "-" + state + ".png")
    }
  }
}
