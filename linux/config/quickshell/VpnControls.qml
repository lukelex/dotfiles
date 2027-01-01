pragma ComponentBehavior: Bound

import QtQuick
import "DesignTokens.js" as Design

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
    wrapSubtitle: true
    iconName: "globe"
    radioSwitch: true
    active: vpn.service.connected
    enabled: vpn.service.installed && !vpn.service.busy
      && vpn.service.statusKnown
    subtitle: vpn.service.pending && vpn.service.requestedConnected && vpn.service.requestedLocation
      ? "Connecting to " + vpn.service.requestedLocation.replace(/_/g, " ") + "…" : vpn.service.statusText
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
      text: vpn.service.error || vpn.service.statusError || ""
      color: vpn.popup.controller.controlWarningText
      elide: Text.ElideNone
      wrapMode: Text.Wrap
    }
    SettingsButton {
      id: retry
      controller: vpn.popup.controller
      visible: vpn.service.installed && !vpn.service.statusKnown
      enabled: !vpn.service.refreshing && !vpn.service.busy
      focusPolicy: vpn.popup.pinned ? Qt.StrongFocus : Qt.NoFocus
      iconName: "refresh-cw"
      text: vpn.service.refreshing ? "Checking…" : "Retry"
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

  Grid {
    id: destination
    width: parent.width
    columnSpacing: Design.spacing.small
    rowSpacing: Design.spacing.tight
    verticalItemAlignment: Grid.AlignVCenter
    columns: width >= destinationLabel.implicitWidth + columnSpacing + vpnLocations.preferredEditorWidth
      + editor.actionSpace ? 2 : 1
    visible: vpn.service.installed

    Label {
      id: destinationLabel
      text: "Destination"
    }

    Row {
      id: editor
      spacing: Design.spacing.small
      readonly property real actionSpace: applyVpnLocation.visible ? applyVpnLocation.width + spacing : 0
      width: destination.width - (destination.columns === 2 ? destinationLabel.width + destination.columnSpacing : 0)

      SettingsChoice {
        id: vpnLocations
        objectName: "vpnDestination"

        anchors.verticalCenter: parent.verticalCenter
        enabled: !vpn.service.busy
        controller: vpn.popup.controller
        focusPolicy: vpn.popup.pinned ? Qt.StrongFocus : Qt.NoFocus
        model: vpn.service.locationOptions
        textRole: "label"
        valueRole: "value"
        currentIndex: vpn.service.locationOptions.findIndex(option => option.value === vpn.service.selectedLocation)
        width: Math.max(1, parent.width - editor.actionSpace)
        Accessible.name: "VPN destination"
        onPressedChanged: { if (pressed) vpn.popup.requestOpen(true) }
        onActivated: index => vpn.service.selectLocation(model[index].value)
      }

      SettingsButton {
        id: applyVpnLocation
        objectName: "applyVpnLocation"
        controller: vpn.popup.controller
        focusPolicy: vpn.popup.pinned ? Qt.StrongFocus : Qt.NoFocus
        text: "Apply"
        primary: true
        visible: vpn.service.connected && vpn.service.destinationEdited
        enabled: !vpn.service.busy
        description: "Connect to " + vpnLocations.displayText
        onClicked: {
          const location = vpn.service.selectedLocation
          vpn.popup.requestOpen(true)
          vpn.service.connectLocation(location)
        }
      }
    }
  }

  Row {
    width: parent.width
    spacing: Design.spacing.small
    visible: !!vpn.service.locationsError
    Label {
      width: parent.width - reload.width - parent.spacing
      anchors.verticalCenter: parent.verticalCenter
      text: vpn.service.locationsError
      color: vpn.popup.controller.controlWarningText
      wrapMode: Text.Wrap
      elide: Text.ElideNone
    }
    SettingsButton {
      id: reload
      objectName: "retryVpnLocations"
      controller: vpn.popup.controller
      focusPolicy: vpn.popup.pinned ? Qt.StrongFocus : Qt.NoFocus
      enabled: !vpn.service.refreshing && !vpn.service.busy
      iconName: "refresh-cw"
      text: vpn.service.refreshing ? "Loading…" : "Retry"
      description: "Reload VPN destinations"
      onClicked: vpn.service.refreshLocations()
    }
  }
}
