pragma ComponentBehavior: Bound

import Quickshell
import QtQuick
import "DesignTokens.js" as Design
import QtQuick.Controls as Controls

Scope {
  id: popup

  required property var controller
  required property var panel
  required property MouseArea trigger
  readonly property bool reducedMotion: controller.notificationService?.reduceMotion ?? true
  property alias visible: preview.visible
  readonly property int width: Math.min(Design.panel.width, panel.screen.width - Design.panel.gap * 2)
  readonly property int maxHeight: Math.max(1, panel.screen.height - morph.bodyTop - Design.panel.gap)
  readonly property int height: Math.min(sections.implicitHeight + 74, maxHeight)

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
    // A display can report the same level after rounding a request.
    onBusyChanged: if (!busy && !dragging) previewValue = value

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
      objectName: "nightModeToggle"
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

    LevelTrack {
      id: track
      objectName: "brightnessTrack"

      anchors {
        left: parent.left
        leftMargin: 30
        right: valueLabel.left
        rightMargin: 10
        verticalCenter: parent.verticalCenter
        verticalCenterOffset: 16
      }
      controller: slider.controller
      visible: Number.isFinite(slider.previewValue)
      position: visible ? slider.previewValue / 100 : 0
      hovered: brightnessArea.containsMouse
      pressed: slider.dragging
      opacity: slider.busy ? Design.settings.disabled : 1

      MouseArea {
        id: brightnessArea
        hoverEnabled: true
        anchors.fill: parent
        anchors.topMargin: -13
        anchors.bottomMargin: -13
        cursorShape: slider.busy ? Qt.ArrowCursor : Qt.PointingHandCursor
        enabled: !slider.busy && Number.isFinite(slider.value)
        function levelAt(x) {
          const fraction = (x - track.thumbSize / 2) / Math.max(1, width - track.thumbSize)
          return Math.max(0, Math.min(100, fraction * 100))
        }
        onPositionChanged: function(mouse) {
          if (pressed)
            slider.previewValue = levelAt(mouse.x)
        }
        onPressed: function(mouse) {
          slider.dragging = true
          slider.previewValue = levelAt(mouse.x)
        }
        onReleased: {
          slider.dragging = false
          slider.valueChangedByUser(Math.round(slider.previewValue))
          if (!slider.busy) slider.previewValue = slider.value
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

    readonly property bool stacked: heading.width + Design.spacing.small + reading.implicitWidth > width
    height: (stacked ? heading.height + Design.spacing.tight + reading.height : Math.max(heading.height, reading.height))
      + (meter.visible ? Design.spacing.small + meter.height : 0)
    Accessible.role: Accessible.StaticText
    Accessible.name: title + ": " + (value === "—" ? "Unavailable" : value)

    Row {
      id: heading
      spacing: Design.spacing.small

      LucideIcon {
        anchors.verticalCenter: parent.verticalCenter
        color: metric.percentage >= 90 ? metric.controller.urgent : metric.controller.controlSecondaryText
        height: 16
        source: metric.controller.icon(metric.iconName)
        width: 16
      }

      Text {
        Accessible.ignored: true
        anchors.verticalCenter: parent.verticalCenter
        color: metric.controller.controlSecondaryText
        font.family: metric.controller.fontFamily
        font.pixelSize: Design.typography.body
        text: metric.title
      }

    }

    Text {
      id: reading
      Accessible.ignored: true
      anchors.right: parent.right
      y: metric.stacked ? heading.height + Design.spacing.tight : (heading.height - height) / 2
      width: Math.min(implicitWidth, metric.width)
      wrapMode: Text.Wrap
      color: metric.percentage >= 90 ? metric.controller.controlWarningText : metric.controller.controlPrimaryText
      font.family: metric.controller.fontFamily
      font.pixelSize: Design.typography.body
      font.bold: true
      horizontalAlignment: Text.AlignRight
      text: metric.value
    }

    UsageMeter {
      id: meter
      anchors {
        bottom: parent.bottom
        left: parent.left
        right: parent.right
      }
      controller: metric.controller
      fraction: metric.percentage / 100
      fill: metric.percentage >= 90 ? metric.controller.urgent : metric.controller.controlSliderFill
    }
  }

  property bool closePending: false
  property bool hoverDismissal: false

  function resumeHover() {
    popup.panel.cancelHoverClose()
    if (popup.closePending && popup.hoverDismissal) popup.requestOpen()
  }

  function requestOpen() {
    if (popup.visible && !popup.closePending)
      return
    popup.closePending = false
    popup.visible = true
    morph.animate(true)
  }

  function requestClose(fromHover = false) {
    if (!popup.visible)
      return
    // X11 can deliver a popup leave after the trigger enter as its mask
    // changes. Check both surfaces again when the grace period expires.
    if (fromHover && (popup.trigger.containsMouse || contentHover.hovered || trayLoader.instance?.menuOpen))
      return
    if (popup.closePending) {
      if (!fromHover) popup.hoverDismissal = false
      return
    }
    popup.hoverDismissal = fromHover
    popup.closePending = true
    trayLoader.instance?.closeMenu()
    morph.animate(false)
  }

  MorphPreview {
    id: preview
    window: popup.panel.previewWindow
    surface: morph
  }

  BarMorph {
    id: morph
    host: popup
    previewWindow: preview
    sourceItem: popup.trigger.parent
    HoverHandler {
      id: contentHover
      onHoveredChanged: {
        if (hovered)
          popup.resumeHover()
        else if (!trayLoader.instance?.menuOpen && popup.visible && !popup.closePending)
          popup.panel.requestHoverClose()
      }
    }
  }

  Item {
    id: content
    parent: morph.contentItem
    width: parent.width
    height: parent.height

    Item {
      id: header
      x: Design.panel.padding
      y: Design.panel.padding
      width: parent.width - Design.panel.padding * 2
      height: Design.panel.headerHeight
      // Label History first: the same bell on the bar toggles Do Not Disturb.
      readonly property real actionSpace: width - Math.ceil(headingText.implicitWidth) - settingsButton.width
        - (historyButton.visible ? 3 : 2) * Design.spacing.small
      function labeledWidth(label) {
        return Design.panel.headerHeight + Design.spacing.small + Math.ceil(actionFont.advanceWidth(label))
      }
      FontMetrics {
        id: actionFont
        font.family: popup.controller.fontFamily
        font.pixelSize: Design.typography.body
      }
      Text {
        id: headingText
        anchors.left: parent.left
        anchors.right: historyButton.visible ? historyButton.left : lockButton.left
        anchors.rightMargin: Design.spacing.small
        anchors.verticalCenter: parent.verticalCenter
        color: popup.controller.controlPrimaryText
        font.family: popup.controller.fontFamily
        font.pixelSize: Design.typography.heading
        text: "Control Center"
        font.bold: true
        elide: Text.ElideRight
      }
      SettingsButton {
        id: historyButton
        objectName: "notificationHistory"
        visible: !!popup.panel.notificationCenter
        anchors.right: lockButton.left
        anchors.rightMargin: Design.spacing.small
        anchors.verticalCenter: parent.verticalCenter
        controller: popup.controller
        focusPolicy: Qt.NoFocus
        iconName: "bell"
        quiet: true
        height: header.height
        width: text ? implicitWidth : header.height
        text: header.actionSpace >= header.labeledWidth("History") + header.height ? "History" : ""
        description: "Notification history"
        onClicked: popup.panel.showNotifications(true)
      }
      SettingsButton {
        id: lockButton
        objectName: "controlLock"
        anchors.right: settingsButton.left
        anchors.rightMargin: Design.spacing.small
        anchors.verticalCenter: parent.verticalCenter
        controller: popup.controller
        focusPolicy: Qt.NoFocus
        iconName: "lock"
        quiet: true
        height: header.height
        width: text ? implicitWidth : header.height
        text: header.actionSpace >= header.labeledWidth("Lock") + (historyButton.visible ? historyButton.width : 0) ? "Lock" : ""
        description: "Lock screen"
        onClicked: popup.controller.lockScreen()
      }
      HeaderSettingsButton {
        id: settingsButton
        objectName: "controlSettings"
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

        Grid {
          width: parent.width
          spacing: Design.spacing.small
          columns: width >= 268 ? 2 : 1
          readonly property real cellWidth: (width + spacing) / columns - spacing

          QuickAction {
            objectName: "darkModeToggle"
            busy: popup.controller.themeBusy
            active: popup.controller.darkMode
            showState: true
            controller: popup.controller
            height: 48
            width: parent.cellWidth
            iconName: active ? "moon" : "sun"
            title: "Dark mode"
            onActivated: popup.controller.toggleTheme()
          }

          QuickAction {
            objectName: "keepAwakeToggle"
            busy: popup.controller.keepAwakeBusy
            active: popup.controller.keepAwake
            showState: true
            controller: popup.controller
            height: 48
            width: parent.cellWidth
            iconName: active ? "monitor" : "monitor-off"
            title: "Keep awake"
            onActivated: popup.controller.toggleKeepAwake()
          }
        }

        Rectangle {
          height: adjustments.implicitHeight + 2 * Design.spacing.card
          width: parent.width
          color: popup.controller.controlSurface
          radius: Design.radius.card

          Column {
            id: adjustments
            x: Design.spacing.card
            y: Design.spacing.card
            width: parent.width - 2 * Design.spacing.card
            spacing: Design.spacing.row

            SliderControl {
              busy: popup.controller.brightnessBusy
              controller: popup.controller
              title: "Brightness"
              iconName: "sun"
              toggleAvailable: popup.controller.nightModeAvailable && !popup.controller.nightModeBusy
              toggleTitle: popup.controller.nightModeBusy ? "Updating…" : "Night mode"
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
              visible: !!text
              width: parent.width
              text: popup.controller.nightModeError || ""
              color: popup.controller.controlWarningText
              font.family: popup.controller.fontFamily
              font.pixelSize: Design.typography.body
              wrapMode: Text.Wrap
            }

            Text {
              color: popup.controller.controlSecondaryText
              font.family: popup.controller.fontFamily
              font.pixelSize: 11
              text: (popup.controller.nightModeAvailable ? "" : "Night mode unavailable\n")
                + (popup.controller.idleLockStatus || "Idle lock: —")
              textFormat: Text.PlainText
              width: parent.width
              wrapMode: Text.Wrap
            }
          }
        }

        Rectangle {
          height: systemMetrics.implicitHeight + 2 * Design.spacing.card
          width: parent.width
          color: popup.controller.controlSurface
          radius: Design.radius.card

          Column {
            id: systemMetrics
            x: Design.spacing.card
            y: Design.spacing.card
            width: parent.width - 2 * Design.spacing.card
            spacing: Design.spacing.related

            Row {
              width: parent.width
              spacing: Design.spacing.small
              Text {
                width: parent.width - load.width - parent.spacing
                color: popup.controller.controlPrimaryText
                font.family: popup.controller.fontFamily
                font.pixelSize: Design.typography.section
                font.bold: true
                text: "System"
              }
              Text {
                id: load
                anchors.verticalCenter: parent.verticalCenter
                color: popup.controller.controlSecondaryText
                font.family: popup.controller.fontFamily
                font.pixelSize: Design.typography.body
                text: "Load (1m)  " + (Number.isFinite(popup.controller.loadAverage) ? popup.controller.loadAverage.toFixed(2) : "—")
              }
            }

            SystemUsage {
              controller: popup.controller
              iconName: "cpu"
              percentage: popup.controller.cpuUsage
              title: "CPU" + (popup.controller.cpuTemperatureAvailable
                ? " - " + Math.round(popup.controller.cpuTemperature) + "\u00b0C" : "")
              value: Number.isFinite(popup.controller.cpuUsage) ? popup.controller.cpuUsage + "%" : "—"
              width: parent.width
            }

            SystemUsage {
              controller: popup.controller
              iconName: "memory-stick"
              percentage: popup.controller.memoryTotalGib > 0 ? popup.controller.memoryPercentage : NaN
              title: "Memory"
              value: popup.controller.memoryTotalGib > 0
                ? popup.controller.memoryUsedGib.toFixed(1) + " / " + popup.controller.memoryTotalGib.toFixed(1) + " GiB" : "—"
              width: parent.width
            }

            SystemUsage {
              readonly property var disk: popup.controller.diskUsage
              controller: popup.controller
              iconName: "hard-drive"
              title: "Disk (/)"
              percentage: disk ? disk.usedGib / disk.totalGib * 100 : NaN
              value: disk ? disk.usedGib.toFixed(1) + " / " + disk.totalGib.toFixed(1) + " GiB" : "—"
              width: parent.width
            }

            SystemUsage {
              controller: popup.controller
              iconName: "microchip"
              visible: Number.isFinite(popup.controller.gpuUsage)
              percentage: visible ? popup.controller.gpuUsage : 0
              title: "GPU" + (popup.controller.gpuTemperatureAvailable
                ? " - " + Math.round(popup.controller.gpuTemperature) + "\u00b0C" : "")
              value: visible ? popup.controller.gpuUsage + "%" : ""
              width: parent.width
            }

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
      morph.reset()
      popup.closePending = false
    }
  }
}
