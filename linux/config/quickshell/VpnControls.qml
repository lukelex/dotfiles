pragma ComponentBehavior: Bound

import QtQuick

Column {
  id: vpn
  required property var popup
  required property var service
  spacing: 10

  component Action: ConnectivityAction { host: vpn.popup }
  component Label: ConnectivityLabel { host: vpn.popup }

  Action {
    width: parent.width
    title: "NordVPN"
    iconName: "globe"
    radioSwitch: true
    active: vpn.service.connected
    enabled: vpn.service.installed && !vpn.service.busy
      && vpn.service.statusKnown
    subtitle: vpn.service.statusText
    onActivated: {
      vpn.popup.requestOpen()
      vpn.service.toggle()
    }
  }

  Row {
    width: parent.width
    spacing: 8
    visible: !!failure.text || (vpn.service.installed && !vpn.service.statusKnown)
    Label {
      id: failure
      anchors.verticalCenter: parent.verticalCenter
      width: parent.width - (retry.visible ? retry.width + parent.spacing : 0)
      text: vpn.service.error || vpn.service.statusError || vpn.service.locationsError || ""
      color: vpn.popup.controller.controlWarningText
      elide: Text.ElideNone
      wrapMode: Text.Wrap
    }
    SettingsButton {
      id: retry
      controller: vpn.popup.controller
      visible: vpn.service.installed && !vpn.service.statusKnown
      focusPolicy: vpn.popup.pinned ? Qt.StrongFocus : Qt.NoFocus
      iconName: "refresh-cw"
      text: "Retry"
      description: "Refresh VPN status"
      onClicked: vpn.service.refresh()
    }
  }

  Flow {
    width: parent.width
    visible: recent.count > 0
    spacing: 6
    Label {
      text: "Recent"
      height: 36
      verticalAlignment: Text.AlignVCenter
      Accessible.name: "Recent VPN destinations"
    }
    Repeater {
      id: recent
      model: vpn.service.recentLocations.filter(location => vpn.service.locations.includes(location))
      delegate: SettingsButton {
        required property string modelData
        controller: vpn.popup.controller
        width: Math.min(implicitWidth, vpn.width)
        text: modelData.replace(/_/g, " ")
        primary: vpn.service.selectedLocation === modelData
        iconName: primary ? "circle-check" : ""
        enabled: !vpn.service.busy
        focusPolicy: vpn.popup.pinned ? Qt.StrongFocus : Qt.NoFocus
        onClicked: {
          const location = modelData
          vpn.popup.requestOpen(true)
          vpnLocations.forceActiveFocus()
          vpn.service.selectLocation(location)
        }
      }
    }
  }

  Row {
    width: parent.width
    height: visible ? vpnLocations.implicitHeight : 0
    spacing: 10
    visible: vpn.service.installed

    Label {
      anchors.verticalCenter: parent.verticalCenter
      text: "Destination"
      width: 80
    }

    SettingsChoice {
      id: vpnLocations

      anchors.verticalCenter: parent.verticalCenter
      enabled: !vpn.service.busy
      controller: vpn.popup.controller
      focusPolicy: vpn.popup.pinned ? Qt.StrongFocus : Qt.NoFocus
      model: vpn.service.locationOptions
      textRole: "label"
      valueRole: "value"
      currentIndex: vpn.service.locationOptions.findIndex(option => option.value === vpn.service.selectedLocation)
      width: parent.width - 90 - (applyVpnLocation.visible ? applyVpnLocation.width + 10 : 0)
      Accessible.name: "VPN destination"
      onPressedChanged: { if (pressed) vpn.popup.requestOpen(true) }
      onActivated: index => vpn.service.selectLocation(model[index].value)
    }

    Action {
      id: applyVpnLocation
      anchors.verticalCenter: parent.verticalCenter
      width: 64
      height: 32
      title: "Apply"
      visible: vpn.service.connected && vpn.service.destinationEdited
      enabled: !vpn.service.busy
      Accessible.name: "Connect to selected VPN destination"
      onActivated: {
        vpn.popup.requestOpen(true)
        vpn.service.connectLocation(vpn.service.selectedLocation)
      }
    }
  }
}
