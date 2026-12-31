pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls.Basic as Controls
import "DesignTokens.js" as Design

Item {
  id: header
  required property var host
  required property string title
  property string subtitle: ""
  property string subtitleDescription: subtitle
  readonly property alias closeButtonItem: closeButton
  default property alias actions: toolbar.data
  implicitHeight: Math.max(Design.panel.headerHeight, labels.implicitHeight, toolbar.implicitHeight)

  property Column labels: Column {
    parent: header
    anchors.left: parent.left
    anchors.right: parent.right
    anchors.rightMargin: toolbar.width + closeButton.width + 2 * Design.spacing.small
    anchors.verticalCenter: parent.verticalCenter
    spacing: 2
    Text {
      width: parent.width
      text: header.title
      textFormat: Text.PlainText
      color: header.host.controller.controlPrimaryText
      font.family: header.host.controller.fontFamily
      font.pixelSize: Design.typography.heading
      font.bold: true
      elide: Text.ElideRight
      Accessible.role: Accessible.Heading
      Accessible.name: text
    }
    Text {
      width: parent.width
      text: header.subtitle
      visible: text !== ""
      textFormat: Text.PlainText
      color: header.host.controller.controlSecondaryText
      font.family: header.host.controller.fontFamily
      font.pixelSize: Design.typography.caption
      elide: Text.ElideRight
      Accessible.name: header.subtitleDescription
      activeFocusOnTab: header.host.pinned && truncated
      HoverHandler { id: subtitleHover }
      SettingsHint {
        controller: header.host.controller
        requested: parent.truncated && (subtitleHover.hovered || parent.activeFocus)
        text: header.subtitleDescription
      }
    }
  }
  property Row tools: Row {
    id: toolbar
    parent: header
    anchors.right: parent.right
    anchors.rightMargin: closeButton.width + Design.spacing.small
    anchors.verticalCenter: parent.verticalCenter
    spacing: Design.spacing.small
  }
  property Controls.AbstractButton close: Controls.AbstractButton {
    id: closeButton
    parent: header
    anchors.right: parent.right
    anchors.verticalCenter: parent.verticalCenter
    width: Design.panel.headerHeight
    height: width
    hoverEnabled: true
    focusPolicy: header.host.pinned ? Qt.StrongFocus : Qt.NoFocus
    Accessible.name: "Close " + header.title
    Keys.onReturnPressed: click()
    Keys.onEnterPressed: click()
    onClicked: header.host.requestClose()
    HoverHandler { cursorShape: Qt.PointingHandCursor }
    background: Rectangle {
      radius: Design.radius.menu
      color: Design.actionFill(header.host.controller, false, closeButton.hovered, closeButton.down)
      border.width: closeButton.visualFocus ? Design.stroke.focus : 0
      border.color: header.host.controller.controlActiveIcon
    }
    contentItem: Item {
      LucideIcon {
        anchors.centerIn: parent
        width: Design.icon.header
        height: width
        source: header.host.controller.icon("x")
        color: header.host.controller.controlSecondaryText
      }
    }
  }
}
