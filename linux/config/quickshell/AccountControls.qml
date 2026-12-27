pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts

RowLayout {
  id: controls
  required property var popup
  required property var closeButtonItem
  readonly property var user: popup.service.current
  spacing: 12
  AccountAvatar {
    controller: controls.popup.controller
    user: controls.user
    implicitWidth: 56
  }
  ColumnLayout {
    Layout.fillWidth: true
    PageText {
      controller: controls.popup.controller
      text: controls.user?.fullName || controls.user?.name || ""
      font.bold: true
    }
    PageText {
      controller: controls.popup.controller
      color: controller.controlSecondaryText
      text: "@" + (controls.user?.name ?? "") + (controls.user?.wheel == null ? ""
        : controls.user.wheel ? " · Administrator" : " · Standard")
    }
  }
}
