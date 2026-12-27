pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls.Basic as Controls
import "DesignTokens.js" as Design

Rectangle {
  id: group
  required property var controller
  required property var choices
  required property var selected
  signal chosen(var value)
  color: controller.controlSurface
  radius: Design.radius.menu
  implicitHeight: segments.implicitHeight + 2 * segments.y
  opacity: enabled ? 1 : Design.settings.disabled
  Grid {
    id: segments
    x: Design.spacing.tight
    y: x
    width: Math.max(1, group.width - 2 * x)
    spacing: Design.spacing.tight
    columns: width >= group.choices.length * (measure.advanceWidth + 36) ? Math.max(1, group.choices.length) : 1
    TextMetrics {
      id: measure
      font.family: group.controller.fontFamily
      font.pixelSize: Design.typography.body
      text: group.choices.reduce((longest, item) => item.label.length > longest.length ? item.label : longest, "")
    }
    Repeater {
      model: group.choices
      delegate: Controls.AbstractButton {
        id: option
        required property var modelData
        readonly property bool current: group.selected === modelData.value
        width: (segments.width + segments.spacing) / segments.columns - segments.spacing
        height: Math.max(Design.settings.control, label.implicitHeight + 12)
        hoverEnabled: true
        Accessible.role: Accessible.RadioButton
        Accessible.name: modelData.label
        Accessible.checkable: true
        Accessible.checked: current
        Keys.onReturnPressed: event => { if (!event.isAutoRepeat) click() }
        Keys.onEnterPressed: event => { if (!event.isAutoRepeat) click() }
        onClicked: { if (!current) group.chosen(modelData.value) }
        background: Rectangle {
          radius: Design.radius.control
          color: Design.actionFill(group.controller, option.current, option.hovered, option.down, "transparent")
          border.width: option.visualFocus ? Design.stroke.focus : 0
          border.color: group.controller.controlActiveIcon
        }
        contentItem: Item {
          LucideIcon {
            x: 4
            anchors.verticalCenter: parent.verticalCenter
            width: 14
            height: width
            visible: option.current
            color: group.controller.controlActiveIcon
            source: group.controller.icon("circle-check")
          }
          Text {
            id: label
            x: 20
            width: Math.max(1, parent.width - 26)
            anchors.verticalCenter: parent.verticalCenter
            horizontalAlignment: Text.AlignHCenter
            text: option.modelData.label
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
            font.family: group.controller.fontFamily
            font.pixelSize: Design.typography.body
            color: group.controller.controlPrimaryText
          }
        }
      }
    }
  }
}
