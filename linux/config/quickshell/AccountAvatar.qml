pragma ComponentBehavior: Bound
import QtQuick

AvatarCircle {
  id: avatar
  required property var controller
  required property var user
  property string label: user?.fullName || user?.name || ""
  property url picture: user?.avatar || ""
  onUserChanged: {
    photo.source = ""
    photo.source = Qt.binding(() => avatar.picture)
  }
  implicitWidth: 36
  implicitHeight: implicitWidth
  color: controller.controlSurfaceBorder
  Text {
    anchors.centerIn: parent
    visible: photo.status !== Image.Ready
    text: avatar.label.trim().split(/\s+/).slice(0, 2).map(s => Array.from(s)[0]).join("").toUpperCase()
    textFormat: Text.PlainText
    font.family: avatar.controller.fontFamily
    font.pixelSize: Math.round(avatar.width * 0.38)
    font.bold: true
    color: avatar.controller.controlPrimaryText
  }
  Image {
    id: photo
    anchors.fill: parent
    source: avatar.picture
    fillMode: Image.PreserveAspectCrop
    smooth: true
    mipmap: true
    cache: false
    asynchronous: true
    sourceSize.width: 256
  }
}
