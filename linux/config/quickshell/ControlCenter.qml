pragma ComponentBehavior: Bound

import Quickshell
import QtQuick
import "DesignTokens.js" as Design
import QtQuick.Controls as Controls

PopupWindow {
  id: popup

  required property var controller
  required property var panel
  readonly property bool reducedMotion: controller.notificationService?.reduceMotion ?? true

  anchor.window: panel
  anchor.rect.x: Math.max(0, panel.width - width - 12)
  anchor.rect.y: panel.height + 12
  color: "transparent"
  grabFocus: false
  readonly property real maxHeight: Math.max(1, panel.screen.height - panel.height - 24)
  implicitHeight: Math.min(sections.implicitHeight + 74, maxHeight)
  implicitWidth: Math.min(Design.panel.width, panel.screen.width - Design.panel.gap * 2)

  surfaceFormat.opaque: false

  component ControlTile: Item {
    id: tile

    required property bool active
    required property var controller
    required property string iconName
    required property string subtitle
    required property string title
    signal activated()

    opacity: enabled ? 1 : 0.55

    Rectangle {
      anchors.fill: parent
      border.color: tile.controller.controlSurfaceBorder
      border.width: 1
      color: tile.active ? tile.controller.controlActive : tileArea.containsMouse ? tile.controller.controlHover : tile.controller.controlSurface
      radius: 18
    }

    Row {
      anchors {
        fill: parent
        margins: 12
      }
      spacing: 10

      Rectangle {
        anchors.verticalCenter: parent.verticalCenter
        color: tile.active ? tile.controller.controlActiveIcon : tile.controller.controlSliderTrack
        height: 34
        radius: 17
        width: 34

        LucideIcon {
          anchors.centerIn: parent
          color: tile.controller.controlPrimaryText
          height: 18
          source: tile.controller.icon(tile.iconName)
          width: 18
        }
      }

      Column {
        anchors.verticalCenter: parent.verticalCenter
        spacing: 2
        width: parent.width - 56

        Text {
          color: tile.controller.controlPrimaryText
          elide: Text.ElideRight
          font.family: tile.controller.fontFamily
          font.pixelSize: 14
          text: tile.title
          width: parent.width
        }

        Text {
          color: tile.controller.controlSecondaryText
          elide: Text.ElideRight
          font.family: tile.controller.fontFamily
          font.pixelSize: 11
          text: tile.subtitle
          width: parent.width
        }
      }
    }

    MouseArea {
      id: tileArea
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onClicked: tile.activated()
    }
  }

  component QuickAction: Item {
    id: action
    property bool checkableAction: true
    Accessible.role: checkableAction ? Accessible.CheckBox : Accessible.Button
    Accessible.name: title
    Accessible.checkable: checkableAction
    Accessible.checked: active
    Accessible.onPressAction: activated()
    activeFocusOnTab: true
    Keys.onSpacePressed: event => { if (!event.isAutoRepeat) activated() }
    Keys.onReturnPressed: event => { if (!event.isAutoRepeat) activated() }
    SettingsHint {
      controller: action.controller
      requested: actionArea.containsMouse || action.activeFocus
      text: action.title + (action.checkableAction ? (action.active ? ": on" : ": off") : "")
    }

    required property bool active
    required property var controller
    required property string iconName
    required property string title
    signal activated()

    Rectangle {
      anchors.fill: parent
      border.color: action.activeFocus ? action.controller.controlActiveIcon : action.controller.controlSurfaceBorder
      border.width: action.activeFocus ? Design.stroke.focus : Design.stroke.outline
      color: action.active ? action.controller.controlActive : actionArea.containsMouse ? action.controller.controlHover : action.controller.controlSurface
      Behavior on color {
        enabled: popup.visible && !popup.reducedMotion
        ColorAnimation { duration: Design.motion.exit }
      }
      radius: 14
    }

    Grid {
      anchors.centerIn: parent
      width: parent.width - 8
      columns: action.height < 48 ? 2 : 1
      horizontalItemAlignment: Grid.AlignHCenter
      verticalItemAlignment: Grid.AlignVCenter
      spacing: Design.spacing.tight

      LucideIcon {
        color: action.active ? action.controller.controlPrimaryText : action.controller.controlSecondaryText
        height: 17
        source: action.controller.icon(action.iconName)
        width: 17
      }

      Text {
        horizontalAlignment: Text.AlignHCenter
        color: action.controller.controlPrimaryText
        font.family: action.controller.fontFamily
        font.pixelSize: 12
        text: action.title
        width: parent.width - (parent.columns === 2 ? 17 + parent.spacing : 0)
        elide: Text.ElideRight
      }
    }

    MouseArea {
      id: actionArea
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onClicked: action.activated()
    }
  }

  component SliderControl: Item {
    id: slider

    required property string iconName
    required property var controller
    required property real value
    required property string title
    required property string toggleTitle
    required property string toggleIcon
    required property bool toggleActive
    property bool busy: false
    property bool toggleAvailable: true
    property bool dragging: false
    property real previewValue: value
    signal valueChangedByUser(real value)
    signal toggleRequested()

    onValueChanged: {
      if (!dragging)
        previewValue = value
    }

    height: 72
    opacity: enabled ? 1 : 0.55

    Text {
      height: 30
      width: parent.width - toggle.width - 12
      verticalAlignment: Text.AlignVCenter
      color: slider.controller.controlPrimaryText
      font.family: slider.controller.fontFamily
      font.pixelSize: 12
      text: slider.title
      elide: Text.ElideRight
    }

    QuickAction {
      id: toggle
      anchors.right: parent.right
      height: 30
      width: 116
      enabled: slider.toggleAvailable
      active: slider.toggleActive
      controller: slider.controller
      iconName: slider.toggleIcon
      title: slider.toggleTitle
      onActivated: slider.toggleRequested()
    }

    LucideIcon {
      anchors {
        left: parent.left
        verticalCenter: parent.verticalCenter
        verticalCenterOffset: 16
      }
      color: slider.controller.controlSliderFill
      height: 18
      source: slider.controller.icon(slider.iconName)
      width: 18
    }

    Rectangle {
      id: track

      anchors {
        left: parent.left
        leftMargin: 30
        right: valueLabel.left
        rightMargin: 10
        verticalCenter: parent.verticalCenter
        verticalCenterOffset: 16
      }
      color: slider.controller.controlSliderTrack
      height: 8
      radius: 4

      Rectangle {
        color: slider.controller.controlSliderFill
        height: parent.height
        radius: parent.radius
        width: Number.isFinite(slider.previewValue) ? parent.width * Math.max(0, Math.min(100, slider.previewValue)) / 100 : 0
        Behavior on width {
          enabled: popup.visible && !popup.reducedMotion && !slider.dragging && Number.isFinite(slider.previewValue)
          NumberAnimation { duration: Design.motion.exit; easing.type: Easing.OutCubic }
        }
      }

      MouseArea {
        anchors.fill: parent
        anchors.topMargin: -12
        anchors.bottomMargin: -12
        cursorShape: slider.busy ? Qt.ArrowCursor : Qt.PointingHandCursor
        enabled: !slider.busy && Number.isFinite(slider.value)
        onPositionChanged: function(mouse) {
          if (pressed)
            slider.previewValue = Math.max(0, Math.min(100, mouse.x / width * 100))
        }
        onPressed: function(mouse) {
          slider.dragging = true
          slider.previewValue = Math.max(0, Math.min(100, mouse.x / width * 100))
        }
        onReleased: {
          slider.dragging = false
          slider.valueChangedByUser(Math.round(slider.previewValue))
        }
        onCanceled: {
          slider.dragging = false
          slider.previewValue = slider.value
        }
      }
    }

    Text {
      id: valueLabel

      anchors {
        right: spinner.left
        rightMargin: 6
        verticalCenter: parent.verticalCenter
        verticalCenterOffset: 16
      }
      color: slider.controller.controlSecondaryText
      font.family: slider.controller.fontFamily
      font.pixelSize: 11
      text: Number.isFinite(slider.previewValue) ? Math.round(slider.previewValue) + "%" : "Unavailable"
      width: Math.max(44, implicitWidth)
      horizontalAlignment: Text.AlignRight
    }

    LucideIcon {
      id: spinner

      anchors {
        right: parent.right
        verticalCenter: valueLabel.verticalCenter
      }
      Accessible.name: "Applying " + slider.title
      color: slider.controller.controlSecondaryText
      height: 14
      source: slider.controller.icon("refresh-cw")
      visible: slider.busy
      width: 14

      RotationAnimation on rotation {
        duration: 700
        from: 0
        loops: Animation.Infinite
        running: spinner.visible && !popup.reducedMotion
        to: 360
      }
    }
  }

  component SystemUsage: Item {
    id: metric

    required property var controller
    required property string iconName
    required property real percentage
    required property string title
    required property string value

    height: 38

    Row {
      anchors {
        left: parent.left
        right: parent.right
        top: parent.top
      }
      spacing: 8

      LucideIcon {
        anchors.verticalCenter: parent.verticalCenter
        color: metric.percentage >= 90 ? metric.controller.urgent : metric.controller.controlSecondaryText
        height: 16
        source: metric.controller.icon(metric.iconName)
        width: 16
      }

      Text {
        id: metricLabel

        anchors.verticalCenter: parent.verticalCenter
        color: metric.controller.controlPrimaryText
        font.family: metric.controller.fontFamily
        font.pixelSize: 12
        text: metric.title
      }

      Text {
        anchors.verticalCenter: parent.verticalCenter
        color: metric.percentage >= 90 ? metric.controller.urgent : metric.controller.controlSecondaryText
        font.family: metric.controller.fontFamily
        font.pixelSize: 11
        horizontalAlignment: Text.AlignRight
        text: metric.value
        width: parent.width - 16 - metricLabel.width - parent.spacing * 2
      }
    }

    Rectangle {
      anchors {
        bottom: parent.bottom
        left: parent.left
        right: parent.right
      }
      color: metric.controller.controlSliderTrack
      height: 6
      radius: 3

      Rectangle {
        color: metric.percentage >= 90 ? metric.controller.urgent : metric.controller.controlSliderFill
        height: parent.height
        radius: parent.radius
        width: parent.width * Math.max(0, Math.min(100, metric.percentage)) / 100
      }
    }
  }

  property bool closePending: false

  function requestOpen() {
    if (popup.visible && !closeAnim.running)
      return
    popup.closePending = false
    closeAnim.stop()
    if (!popup.visible) {
      content.opacity = popup.reducedMotion ? 1 : Design.motion.entryOpacity
      content.y = popup.reducedMotion ? 0 : 10
      popup.visible = true
    }
    openAnim.start()
  }

  function requestClose() {
    if (!popup.visible || closeAnim.running)
      return
    popup.closePending = true
    trayLoader.instance?.closeMenu()
    openAnim.stop()
    closeAnim.start()
  }

  // Soft rise + fade: content slides up into place on open and down on close.
  ParallelAnimation {
    id: openAnim
    OpacityAnimator {
      target: content
      to: 1
      duration: popup.reducedMotion ? 0 : Design.motion.enter
      easing.type: Easing.OutCubic
    }
    YAnimator {
      target: content
      to: 0
      duration: popup.reducedMotion ? 0 : Design.motion.enter
      easing.type: Easing.OutCubic
    }
  }

  ParallelAnimation {
    id: closeAnim
    OpacityAnimator {
      target: content
      to: 0
      duration: popup.reducedMotion ? 0 : Design.motion.exit
      easing.type: Easing.InCubic
    }
    YAnimator {
      target: content
      to: 6
      duration: popup.reducedMotion ? 0 : Design.motion.exit
      easing.type: Easing.InCubic
    }
    onStopped: {
      if (popup.closePending) {
        popup.closePending = false
        popup.visible = false
      }
    }
  }

  Item {
    id: content

    width: parent.width
    height: parent.height

    HoverHandler {
      id: contentHover

      onHoveredChanged: {
        if (hovered)
          popup.panel.cancelHoverClose()
        else if (!trayLoader.instance?.menuOpen)
          popup.panel.requestHoverClose()
      }
    }

    PanelSurface {
      anchors.fill: parent
      controller: popup.controller
    }

    Item {
      id: header
      x: Design.panel.padding
      y: Design.panel.padding
      width: parent.width - Design.panel.padding * 2
      height: Design.panel.headerHeight
      Text {
        anchors.left: parent.left
        anchors.right: settingsButton.left
        anchors.rightMargin: 8
        anchors.verticalCenter: parent.verticalCenter
        color: popup.controller.controlPrimaryText
        font.family: popup.controller.fontFamily
        font.pixelSize: Design.typography.heading
        text: "Control Center"
        elide: Text.ElideRight
      }
      HeaderSettingsButton {
        id: settingsButton
        anchors.right: parent.right
        controller: popup.controller
        description: "System Settings"
        keyboardEnabled: false
        onActivated: popup.controller.openSystemSettings(popup.panel.screen)
      }
    }

    Flickable {
      id: scroll

      anchors.fill: parent
      anchors.margins: Design.panel.padding
      anchors.topMargin: header.y + header.height + 10
      contentWidth: width
      contentHeight: sections.implicitHeight
      clip: true
      boundsBehavior: Flickable.StopAtBounds
      flickableDirection: Flickable.VerticalFlick

      Controls.ScrollBar.vertical: Controls.ScrollBar {
        policy: Controls.ScrollBar.AsNeeded
      }

      Column {
        id: sections
        width: scroll.width - (scroll.contentHeight > scroll.height ? 12 : 0)
        spacing: Design.spacing.section

        Row {
          width: parent.width
          spacing: Design.spacing.small
          readonly property real cellWidth: (width - spacing * 2) / 3

          QuickAction {
            active: popup.controller.darkMode
            controller: popup.controller
            height: 60
            width: parent.cellWidth
            iconName: active ? "moon" : "sun"
            title: "Dark mode"
            onActivated: popup.controller.toggleTheme()
          }

          QuickAction {
            active: popup.controller.keepAwake
            controller: popup.controller
            height: 60
            width: parent.cellWidth
            iconName: active ? "monitor" : "monitor-off"
            title: "Keep awake"
            onActivated: popup.controller.toggleKeepAwake()
          }

          QuickAction {
            active: false
            checkableAction: false
            controller: popup.controller
            height: 60
            width: parent.cellWidth
            iconName: "lock"
            title: "Lock screen"
            onActivated: popup.controller.lockScreen()
          }
        }

        Rectangle {
          height: adjustments.implicitHeight + 28
          width: parent.width
          color: popup.controller.controlSurface
          radius: 18

          Column {
            id: adjustments
            x: 14
            y: 14
            width: parent.width - 28
            spacing: 12

            SliderControl {
              busy: popup.controller.brightnessBusy
              controller: popup.controller
              title: "Brightness"
              iconName: "sun"
              toggleAvailable: popup.controller.nightModeAvailable
              toggleTitle: toggleAvailable ? "Night mode" : "Night unavailable"
              toggleIcon: toggleActive ? "moon-star" : "moon"
              toggleActive: popup.controller.nightModeEnabled
              onToggleRequested: popup.controller.toggleNightMode()
              value: popup.controller.brightness
              width: parent.width
              onValueChangedByUser: function(value) {
                popup.controller.setBrightness(value)
              }
            }

            Text {
              color: popup.controller.controlSecondaryText
              font.family: popup.controller.fontFamily
              font.pixelSize: 11
              text: popup.controller.idleLockStatus || "Idle lock: —"
              textFormat: Text.PlainText
              width: parent.width
              wrapMode: Text.Wrap
            }
          }
        }

        Rectangle {
          height: systemMetrics.implicitHeight + 28
          width: parent.width
          color: popup.controller.controlSurface
          radius: 18

          Column {
            id: systemMetrics
            x: 14
            y: 14
            width: parent.width - 28
            spacing: 10

            Controls.AbstractButton {
              id: metricDetails
              width: parent.width
              height: Design.panel.headerHeight
              checkable: true
              hoverEnabled: true
              Accessible.name: "Show temperatures and load average"
              background: Rectangle {
                radius: Design.radius.control
                color: metricDetails.hovered ? popup.controller.controlHover : "transparent"
                border.color: metricDetails.visualFocus ? popup.controller.controlActiveIcon : "transparent"
              }
              contentItem: Text {
                color: popup.controller.controlPrimaryText
                font.family: popup.controller.fontFamily
                font.pixelSize: Design.typography.section
                font.bold: true
                verticalAlignment: Text.AlignVCenter
                text: "System"
                LucideIcon {
                  anchors.right: parent.right
                  anchors.verticalCenter: parent.verticalCenter
                  width: 16
                  height: 16
                  color: popup.controller.controlSecondaryText
                  source: popup.controller.icon("chevron-right")
                  rotation: metricDetails.checked ? 90 : 0
                  Behavior on rotation {
                    enabled: !popup.reducedMotion
                    NumberAnimation { duration: Design.motion.enter; easing.type: Easing.OutCubic }
                  }
                }
              }
            }

            SystemUsage {
              controller: popup.controller
              iconName: "cpu"
              percentage: Number.isFinite(popup.controller.cpuUsage) ? popup.controller.cpuUsage : 0
              title: "CPU" + (popup.controller.cpuTemperatureAvailable && metricDetails.checked
                ? " - " + Math.round(popup.controller.cpuTemperature) + "\u00b0C" : "")
              value: Number.isFinite(popup.controller.cpuUsage) ? popup.controller.cpuUsage + "%" : "—"
              width: parent.width
            }

            SystemUsage {
              controller: popup.controller
              iconName: "memory-stick"
              percentage: popup.controller.memoryPercentage
              title: "Memory"
              value: popup.controller.memoryTotalGib > 0
                ? popup.controller.memoryUsedGib.toFixed(1) + " / " + popup.controller.memoryTotalGib.toFixed(1) + " GiB" : "—"
              width: parent.width
            }

            SystemUsage {
              controller: popup.controller
              iconName: "microchip"
              visible: Number.isFinite(popup.controller.gpuUsage)
              percentage: visible ? popup.controller.gpuUsage : 0
              title: "GPU" + (popup.controller.gpuTemperatureAvailable && metricDetails.checked ? " - " + Math.round(popup.controller.gpuTemperature) + "\u00b0C" : "")
              value: visible ? popup.controller.gpuUsage + "%" : ""
              width: parent.width
            }

            Row {
              visible: metricDetails.checked
              height: 18
              spacing: 8
              width: parent.width

              LucideIcon {
                anchors.verticalCenter: parent.verticalCenter
                color: popup.controller.controlSecondaryText
                height: 16
                source: popup.controller.icon("gauge")
                width: 16
              }

              Text {
                id: loadLabel

                anchors.verticalCenter: parent.verticalCenter
                color: popup.controller.controlPrimaryText
                font.family: popup.controller.fontFamily
                font.pixelSize: 12
                text: "Load (1m)"
              }

              Text {
                anchors.verticalCenter: parent.verticalCenter
                color: popup.controller.controlSecondaryText
                font.family: popup.controller.fontFamily
                font.pixelSize: 11
                horizontalAlignment: Text.AlignRight
                text: Number.isFinite(popup.controller.loadAverage) ? popup.controller.loadAverage.toFixed(2) : "—"
                width: parent.width - 16 - loadLabel.width - parent.spacing * 2
              }
            }
          }
        }

        Column {
          spacing: 10
          width: parent.width
          visible: popup.controller.batteryAvailable || popup.controller.powerProfileAvailable

          Rectangle {
            width: parent.width
            height: batteryDetails.implicitHeight + 28
            visible: popup.controller.batteryAvailable
            color: popup.controller.controlSurface
            radius: 18

            Column {
              id: batteryDetails
              x: 14
              y: 14
              width: parent.width - 28
              spacing: 10

              Row {
                width: parent.width
                spacing: 8

                LucideIcon {
                  anchors.verticalCenter: parent.verticalCenter
                  height: 16
                  width: 16
                  source: popup.controller.icon(popup.controller.batteryIcon())
                  color: popup.controller.batteryAvailable && popup.controller.batteryPercentage < 15
                    ? popup.controller.urgent : popup.controller.controlSecondaryText
                }

                Text {
                  id: batterySummary
                  anchors.verticalCenter: parent.verticalCenter
                  color: popup.controller.controlPrimaryText
                  font.family: popup.controller.fontFamily
                  font.pixelSize: 12
                  text: "Battery"
                }

                Text {
                  anchors.verticalCenter: parent.verticalCenter
                  width: parent.width - 16 - batterySummary.width - parent.spacing * 2
                  horizontalAlignment: Text.AlignRight
                  color: popup.controller.batteryAvailable && popup.controller.batteryPercentage < 15
                    ? popup.controller.urgent : popup.controller.controlSecondaryText
                  font.family: popup.controller.fontFamily
                  font.pixelSize: 11
                  text: popup.controller.batteryPercentage + "%"
                }
              }

              Rectangle {
                width: parent.width
                height: 6
                radius: 3
                color: popup.controller.controlSliderTrack

                Rectangle {
                  width: parent.width * Math.max(0, Math.min(100, popup.controller.batteryPercentage)) / 100
                  height: parent.height
                  radius: parent.radius
                  color: popup.controller.batteryPercentage < 15
                    ? popup.controller.urgent : popup.controller.controlSliderFill
                }
              }

              Item {
                width: parent.width
                height: Math.max(batteryRate.implicitHeight, batteryTime.implicitHeight)

                Text {
                  id: batteryRate
                  anchors.left: parent.left
                  anchors.right: batteryTime.left
                  anchors.rightMargin: batteryTime.visible ? 12 : 0
                  color: popup.controller.controlSecondaryText
                  font.family: popup.controller.fontFamily
                  font.pixelSize: 11
                  elide: Text.ElideRight
                  text: popup.controller.batteryState === "charging" || popup.controller.batteryState === "discharging"
                    ? (popup.controller.batteryState === "charging" ? "Charging" : "Discharging")
                      + (popup.controller.batteryRateAvailable
                        ? " at " + popup.controller.batteryWatts.toFixed(1) + " W" : " · Rate unavailable")
                    : popup.controller.batteryState === "pending-charge" ? "Charging paused"
                    : popup.controller.batteryState === "pending-discharge" ? "Power connected"
                    : popup.controller.batteryState === "fully-charged" ? "Fully charged" : "Status unavailable"
                }

                Text {
                  id: batteryTime
                  anchors.right: parent.right
                  width: Math.min(implicitWidth, parent.width / 2)
                  visible: text.length > 0
                  horizontalAlignment: Text.AlignRight
                  color: popup.controller.controlSecondaryText
                  font.family: popup.controller.fontFamily
                  font.pixelSize: 11
                  elide: Text.ElideRight
                  text: popup.controller.batteryTime
                    && (popup.controller.batteryState === "charging" || popup.controller.batteryState === "discharging")
                    ? popup.controller.batteryTime + (popup.controller.batteryState === "charging" ? " until full" : " remaining") : ""
                }
              }

              Text {
                width: parent.width
                visible: text.length > 0
                color: popup.controller.controlSecondaryText
                font.family: popup.controller.fontFamily
                font.pixelSize: 11
                wrapMode: Text.WordWrap
                text: popup.controller.batteryHealthAvailable ? "Health " + Math.round(popup.controller.batteryHealth) + "%" : ""
              }
            }
          }

          Column {
            id: profiles
            width: parent.width
            visible: popup.controller.powerProfileAvailable && popup.controller.powerProfileChoices.length > 0
            spacing: Design.spacing.small
            Text {
              text: "Power profile"
              font.family: popup.controller.fontFamily
              font.pixelSize: Design.typography.body
              color: popup.controller.controlPrimaryText
            }
            Grid {
              id: profileGrid
              width: parent.width
              spacing: Design.spacing.small
              columns: width < 320 ? 1 : Math.max(1, popup.controller.powerProfileChoices.length)
              Repeater {
                model: popup.controller.powerProfileChoices
                delegate: QuickAction {
                  required property string modelData
                  controller: popup.controller
                  width: (profileGrid.width + profileGrid.spacing) / profileGrid.columns - profileGrid.spacing
                  height: 56
                  active: modelData === popup.controller.powerProfile
                  Accessible.role: Accessible.RadioButton
                  iconName: active ? "circle-check" : "gauge"
                  title: modelData === "power-saver" ? "Power saver" : modelData === "balanced" ? "Balanced" : "Performance"
                  onActivated: popup.controller.selectPowerProfile(modelData)
                }
              }
            }
            Text {
              width: parent.width
              text: popup.controller.powerProfileDegradation
              visible: text !== ""
              wrapMode: Text.Wrap
              font.family: popup.controller.fontFamily
              font.pixelSize: Design.typography.caption
              color: popup.controller.controlSecondaryText
            }
          }

          ControlTile {
            active: popup.controller.powerProfile !== "balanced"
            enabled: popup.controller.powerProfileAvailable
            visible: popup.controller.powerProfileAvailable && popup.controller.powerProfileChoices.length === 0
            controller: popup.controller
            height: 64
            iconName: "gauge"
            subtitle: popup.controller.powerProfileDegradation || "Click to switch profile"
            title: "Power: " + popup.controller.powerProfile.replace("-", " ")
            width: parent.width
            onActivated: popup.controller.cyclePowerProfile()
          }
        }

        OptionalModule {
          id: trayLoader
          module: "TrayModule.qml"
          width: parent.width
          visible: instance?.available ?? false
          initialProperties: () => ({ controller: popup.controller, panel: popup.panel })
          Connections {
            target: trayLoader.item
            function onMenuClosed() {
              if (popup.visible && !popup.closePending && !contentHover.hovered)
                popup.panel.requestHoverClose()
            }
          }
        }
      }
    }
  }

  onVisibleChanged: {
    if (!visible) {
      openAnim.stop()
      closeAnim.stop()
      popup.closePending = false
      content.opacity = 1
      content.y = 0
    }
  }
}
