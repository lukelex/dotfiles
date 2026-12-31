pragma ComponentBehavior: Bound

import QtQuick
import "DesignTokens.js" as Design

Column {
  id: tools
  required property var controller
  required property string caption
  required property bool liked
  required property bool editable
  required property bool ready
  property bool showFavorite: true
  property bool canMove: true
  signal navigate(int step)
  signal favorite()
  signal selectImage()
  signal closePreview()
  width: parent.width - 24
  anchors.horizontalCenter: parent.horizontalCenter
  anchors.bottom: parent.bottom
  anchors.bottomMargin: 12
  spacing: Design.spacing.small
  Text {
    width: parent.width
    horizontalAlignment: Text.AlignHCenter
    elide: Text.ElideMiddle
    textFormat: Text.PlainText
    text: tools.caption
    color: tools.controller.controlPrimaryText
    font.family: tools.controller.fontFamily
  }
  Flow {
    width: parent.width
    spacing: Design.spacing.small
    SettingsButton { controller: tools.controller; text: "Previous"; enabled: tools.canMove; onClicked: tools.navigate(-1) }
    SettingsButton { controller: tools.controller; text: "Next"; enabled: tools.canMove; onClicked: tools.navigate(1) }
    SettingsButton {
      controller: tools.controller
      visible: tools.showFavorite
      enabled: tools.editable
      text: tools.liked ? "Remove favorite" : "Add favorite"
      onClicked: tools.favorite()
    }
    SettingsButton {
      controller: tools.controller
      primary: true
      enabled: tools.ready && tools.editable
      text: "Select wallpaper"
      onClicked: tools.selectImage()
    }
    SettingsButton { controller: tools.controller; text: "Close"; onClicked: tools.closePreview() }
  }
}
