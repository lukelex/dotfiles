pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls.Basic as Controls
import "DesignTokens.js" as Design

Controls.Button {
  id: thumb
  required property var controller
  required property string path
  required property string frame
  required property bool applied
  required property bool liked
  required property bool canFavorite
  property bool showFavorite: true
  property bool cacheFrame: true
  property size frameSize: Qt.size(256, 160)
  property bool failed: false
  signal toggleFavorite(string key)
  signal openActions()
  padding: 4
  implicitHeight: Math.round(width * 0.62)
  Keys.onMenuPressed: openActions()
  Keys.onShortcutOverride: event => {
    if (event.key === Qt.Key_Space) event.accepted = true
  }
  TapHandler {
    acceptedButtons: Qt.RightButton
    onTapped: thumb.openActions()
  }
  contentItem: Item {
    Image {
      id: previewImage
      anchors.fill: parent
      source: thumb.frame
      asynchronous: true
      cache: thumb.cacheFrame
      sourceSize: thumb.frameSize
      fillMode: Image.PreserveAspectCrop
      clip: true
    }
    Text {
      anchors.centerIn: parent
      width: parent.width
      visible: previewImage.status === Image.Error || thumb.failed
      text: "Preview unavailable"
      horizontalAlignment: Text.AlignHCenter
      wrapMode: Text.Wrap
      font.family: thumb.controller.fontFamily
      font.pixelSize: Design.typography.caption
      color: thumb.controller.controlSecondaryText
    }
    Rectangle {
      anchors.right: parent.right
      anchors.top: parent.top
      anchors.margins: 4
      visible: thumb.applied
      width: 24
      height: 24
      radius: 12
      color: thumb.controller.controlSurface
      LucideIcon {
        anchors.centerIn: parent
        width: 16
        height: 16
        source: thumb.controller.icon("circle-check")
        color: thumb.controller.controlPrimaryText
      }
    }
    Controls.Button {
      id: heart
      objectName: "favorite-" + thumb.path
      anchors.left: parent.left
      anchors.top: parent.top
      anchors.margins: 4
      width: 30
      height: 30
      visible: thumb.showFavorite
      enabled: thumb.canFavorite
      Accessible.name: (thumb.liked ? "Remove favorite: " : "Favorite: ") + thumb.Accessible.name
      Accessible.checked: thumb.liked
      property string captured
      onPressed: captured = thumb.path
      onClicked: if (captured === thumb.path) thumb.toggleFavorite(captured)
      background: Rectangle {
        radius: Design.radius.control
        color: heart.hovered ? thumb.controller.controlHover : thumb.controller.controlSurface
        border.width: heart.activeFocus ? 2 : 0
        border.color: thumb.controller.controlActiveIcon
      }
      contentItem: Text {
        text: thumb.liked ? "♥" : "♡"
        font.pixelSize: 19
        color: thumb.liked ? thumb.controller.controlActiveIcon : thumb.controller.controlPrimaryText
        horizontalAlignment: Text.AlignHCenter
        verticalAlignment: Text.AlignVCenter
      }
    }
    SettingsButton {
      anchors.right: parent.right
      anchors.bottom: parent.bottom
      anchors.margins: 4
      width: 30
      height: 30
      padding: 6
      iconName: "ellipsis"
      description: "Actions for " + thumb.Accessible.name
      controller: thumb.controller
      onClicked: thumb.openActions()
    }
  }
  background: Rectangle {
    radius: Design.radius.control
    color: Design.actionFill(thumb.controller, thumb.Accessible.selected, thumb.hovered, thumb.down, "transparent")
    border.width: thumb.activeFocus || thumb.Accessible.selected ? 2 : 0
    border.color: thumb.controller.controlActiveIcon
  }
}
