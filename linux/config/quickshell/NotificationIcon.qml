pragma ComponentBehavior: Bound

import QtQuick

Loader {
  id: glyph
  required property var controller
  required property var record
  required property var icon
  required property var colors

  active: icon.kind === "lucide"
  width: measured && icon.source === "battery-charging" ? (item as Item)?.implicitWidth ?? height : height
  readonly property bool measured: ["battery", "battery-charging", "battery-low", "battery-critical"].includes(record?.tag)
    && Number.isFinite(record.value) && record.value >= 0 && record.value <= 100
    && (icon.source === "battery" || icon.source.startsWith("battery-"))
  sourceComponent: measured ? level : symbol

  Component {
    id: level
    BatteryIcon {
      controller: glyph.controller
      percentage: glyph.record?.value ?? NaN
      // Pending and full share the charging tag, but only active charging uses the bolt.
      charging: glyph.icon.source === "battery-charging"
      deviceLow: glyph.record?.tag === "battery-charging" ? false : undefined
      color: glyph.colors.ink
    }
  }

  Component {
    id: symbol
    LucideIcon {
      source: glyph.controller.icon(glyph.icon.source)
      color: glyph.colors.ink
    }
  }
}
