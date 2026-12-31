pragma ComponentBehavior: Bound

import QtQuick

Column {
  id: panel
  required property var popup
  required property var closeButtonItem
  spacing: 10

  VpnControls {
    width: parent.width
    popup: panel.popup
    service: panel.popup.service
    visible: service.installed
  }

  OptionalModule {
    id: profiles
    width: parent.width
    active: panel.popup.visible || panel.popup.promotionPending
    module: "NetworkSettings.qml"
    initialProperties: () => ({ settingsWindow: panel.popup, profilesOnly: true })
  }
  ConnectivityLabel {
    host: panel.popup
    width: parent.width
    visible: profiles.status === Loader.Error
    text: "VPN profiles unavailable"
  }
}
