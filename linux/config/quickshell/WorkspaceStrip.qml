import QtQuick
import "DesignTokens.js" as Design

Rectangle {
  id: strip
  required property var controller
  default property alias markers: row.data
  readonly property string style: controller.preferences.value("desktop.workspaceIndicator", "pills")
  readonly property bool pills: style === "pills"
  // Each pill slot already contributes half the inter-marker gap at each end.
  readonly property real inset: pills ? (height - Design.workspacePillSize - Design.spacing.tight) / 2 : Design.spacing.tight
  implicitWidth: row.implicitWidth + 2 * inset
  implicitHeight: 26
  radius: height / 2
  color: pills ? "transparent" : Qt.alpha(controller.controlBackground, 0.9)

  data: Row {
    id: row
    anchors.centerIn: parent
    spacing: strip.pills || strip.style === "bars" || strip.style === "rings" ? 0 : Design.spacing.small
  }
}
