pragma ComponentBehavior: Bound

import QtQuick
import "DesignTokens.js" as Design

Rectangle {
  required property var host
  id: action
  required property string title
  property string subtitle: ""
  property bool wrapSubtitle: false
  property string failure: ""
  property string qualityText: ""
  property color qualityColor: action.host.controller.controlSecondaryText
  property string iconName: ""
  property bool active: false
  property bool radioSwitch: false
  property bool showTraffic: false
  property bool wiredTraffic: false
  property string trafficDeviceName: ""
  property string detail: title + (subtitle ? "\n" + subtitle : "")
  property bool flat: false
  readonly property bool showIcon: iconName !== ""
  signal activated()

  height: Math.max(40, actionLabels.implicitHeight + 2 * Design.spacing.small) + extraHeight
  radius: 14
  color: Design.actionFill(host.controller, active, area.containsMouse, area.pressed, flat ? "transparent" : host.controller.controlSurface)
  border.width: flat ? 0 : Design.stroke.outline
  border.color: action.host.controller.controlSurfaceBorder
  opacity: enabled || active ? 1 : 0.55
  activeFocusOnTab: enabled && action.host.pinned
  Accessible.role: radioSwitch ? Accessible.CheckBox : Accessible.Button
  Accessible.name: title
  Accessible.description: detail + (failure ? "\n" + failure : "")
  Accessible.checkable: radioSwitch
  Accessible.checked: active
  Accessible.onPressAction: { if (enabled) activated() }
  Keys.onSpacePressed: event => { if (!event.isAutoRepeat) activated() }
  Keys.onReturnPressed: event => { if (!event.isAutoRepeat) activated() }

  LucideIcon {
    anchors.left: parent.left
    anchors.leftMargin: 12
    anchors.verticalCenter: parent.verticalCenter
    anchors.verticalCenterOffset: action.contentOffset
    width: 18
    height: 18
    visible: action.showIcon
    source: action.iconName ? action.host.controller.icon(action.iconName) : ""
    color: action.host.controller.controlPrimaryText
  }

  readonly property real extraHeight: (showTraffic ? trafficColumn.implicitHeight + Design.spacing.small : 0)
    + (failure ? failureLabel.implicitHeight + Design.spacing.tight : 0)
  readonly property real contentOffset: -extraHeight / 2

  Grid {
    id: actionLabels
    readonly property bool inlineStatus: action.flat && action.subtitle !== ""
      && nameLabel.implicitWidth + Design.spacing.row + status.naturalWidth <= width
    columns: inlineStatus ? 2 : 1
    columnSpacing: Design.spacing.row
    rowSpacing: 3
    verticalItemAlignment: Grid.AlignVCenter
    anchors.left: parent.left
    anchors.leftMargin: action.showIcon ? 40 : 12
    anchors.right: parent.right
    anchors.rightMargin: action.radioSwitch ? 66 : 12
    anchors.verticalCenter: parent.verticalCenter
    anchors.verticalCenterOffset: action.contentOffset

    // Switches only cover the trailing button. Other actions have a full-row
    // MouseArea above the labels, so use its hover state for the hint.
    HoverHandler { id: labelHover; enabled: action.radioSwitch }
    ConnectivityHint {
      host: action.host
      visible: action.host.visible && (action.activeFocus || (action.radioSwitch ? labelHover.hovered : area.containsMouse))
      text: action.detail
    }

    ConnectivityLabel {
      id: nameLabel
      host: action.host
      width: actionLabels.inlineStatus ? parent.width - status.naturalWidth - actionLabels.columnSpacing : parent.width
      text: action.title
      font.pixelSize: action.radioSwitch ? Design.typography.section : Design.typography.body
      font.bold: action.radioSwitch
      color: action.host.controller.controlPrimaryText
    }
    Row {
      id: status
      readonly property real naturalWidth: statusText.implicitWidth + qualityLabel.implicitWidth
      width: actionLabels.inlineStatus ? naturalWidth : parent.width
      visible: action.subtitle !== ""

      ConnectivityLabel {
        id: statusText
        host: action.host
        wrapMode: action.wrapSubtitle ? Text.Wrap : Text.NoWrap
        elide: action.wrapSubtitle ? Text.ElideNone : Text.ElideRight
        width: Math.min(implicitWidth, Math.max(0, parent.width - qualityLabel.width))
        text: action.qualityText ? action.subtitle.slice(0, -action.qualityText.length) : action.subtitle
      }
      ConnectivityLabel {
        host: action.host
        id: qualityLabel
        width: Math.min(implicitWidth, parent.width)
        text: action.qualityText
        color: action.qualityColor
      }
    }
  }

  ConnectivityLabel {
    id: failureLabel
    host: action.host
    anchors.left: actionLabels.left
    width: actionLabels.width
    anchors.top: actionLabels.bottom
    anchors.topMargin: Design.spacing.tight
    visible: !!text
    text: action.failure
    color: action.host.controller.controlWarningText
    wrapMode: Text.Wrap
    elide: Text.ElideNone
  }

  Grid {
    id: trafficColumn
    anchors.bottom: parent.bottom
    anchors.bottomMargin: Design.spacing.small
    anchors.horizontalCenter: parent.horizontalCenter
    width: parent.width - 2 * Design.spacing.row
    columns: width >= 224 ? 2 : 1
    visible: action.showTraffic
    spacing: Design.spacing.small

    Repeater {
      model: action.showTraffic ? ["download", "upload"] : []
      delegate: Row {
        id: trafficRate
        required property string modelData
        readonly property string rate: !action.showTraffic ? "" : action.host.service.formatSpeed(action.host.service.connectionSpeed(action.wiredTraffic, modelData, action.trafficDeviceName))
        width: (trafficColumn.width + trafficColumn.spacing) / trafficColumn.columns - trafficColumn.spacing
        height: 20
        spacing: 5
        Accessible.role: Accessible.StaticText
        Accessible.name: (modelData === "download" ? "Download " : "Upload ") + rate
        activeFocusOnTab: action.host.pinned && action.showTraffic
        HoverHandler { id: rateHover }
        ConnectivityHint {
          host: action.host
          visible: action.host.visible && (rateHover.hovered || trafficRate.activeFocus)
          text: (trafficRate.modelData === "download" ? "Download: " : "Upload: ") + trafficRate.rate
            + "\nBytes per second (KiB = 1,024 bytes). Includes local network traffic; this is usage, not available internet bandwidth."
        }

        LucideIcon {
          width: 16
          height: 16
          anchors.verticalCenter: parent.verticalCenter
          source: action.host.controller.icon(trafficRate.modelData === "download" ? "arrow-down" : "arrow-up")
          color: trafficRate.modelData === "download" ? action.host.controller.controlDownloadIcon : action.host.controller.controlUploadIcon
        }
        ConnectivityLabel {
          host: action.host
          width: parent.width - 21
          anchors.verticalCenter: parent.verticalCenter
          text: trafficRate.rate
          horizontalAlignment: Text.AlignLeft
          color: action.host.controller.controlPrimaryText
          font.pixelSize: 12
          font.bold: true
        }
      }
    }
  }

  Rectangle {
    anchors.right: parent.right
    anchors.rightMargin: 12
    anchors.verticalCenter: parent.verticalCenter
    anchors.verticalCenterOffset: action.contentOffset
    width: 40
    height: 24
    radius: 12
    visible: action.radioSwitch
    color: action.active ? action.host.controller.controlActiveIcon : action.host.controller.controlSliderTrack
    Rectangle {
      x: action.active ? 19 : 3
      Behavior on x {
        enabled: action.host.visible && !(action.host.controller.notificationService?.reduceMotion ?? true)
        NumberAnimation { duration: 100; easing.type: Easing.OutQuad }
      }
      y: 3
      width: 18
      height: 18
      radius: 9
      color: action.host.controller.controlPrimaryText
    }
  }

  Rectangle {
    anchors.fill: parent
    radius: parent.radius
    color: "transparent"
    border.width: 2
    border.color: action.host.controller.controlActiveIcon
    visible: action.activeFocus
  }

  MouseArea {
    id: area
    anchors.right: parent.right
    anchors.top: parent.top
    height: action.radioSwitch ? parent.height + action.contentOffset * 2 : parent.height
    width: action.radioSwitch ? 66 : parent.width
    hoverEnabled: true
    cursorShape: Qt.PointingHandCursor
    onClicked: action.activated()
  }
}
