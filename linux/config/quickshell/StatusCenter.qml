pragma ComponentBehavior: Bound

import QtQuick
import "DesignTokens.js" as Design
import QtQuick.Controls

PinnableCenter {
  id: popup

  onPreparing: controls.acquire()
  onVisibleChanged: if (visible) popup.shown()

  required property var service
  required property string title
  required property string controlsModule
  required property string settingsPage
  property string settingsDescription: title + " settings"
  property string subtitle: ""
  property string subtitleDescription: subtitle
  readonly property real width: Math.max(1, Math.min(432, (popup.panel.screen ? popup.panel.screen.width : popup.panel.width) - 24))
  readonly property real availableHeight: Math.max(1, (popup.panel.screen ? popup.panel.screen.height : 768) - popup.panel.height - 24)
  readonly property real height: Math.min(availableHeight, sections.implicitHeight + 82)
  signal shown()

  component Label: ConnectivityLabel { host: popup }

  FocusScope {
    id: panelContent
    parent: popup.surface.contentItem
    width: popup.width
    height: popup.height
    focus: popup.pinned
    Keys.onEscapePressed: function(event) {
      popup.requestClose()
      event.accepted = true
    }

    Flickable {
      id: panelScroll
      FocusReveal { view: panelScroll; enabled: popup.pinned }
      x: 16
      y: 66
      width: parent.width - 32
      height: Math.max(1, parent.height - 82)
      contentWidth: width
      contentHeight: sections.implicitHeight
      clip: true
      boundsBehavior: Flickable.StopAtBounds
      flickableDirection: Flickable.VerticalFlick
      ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }
    }

    Column {
      id: sections
      parent: panelScroll.contentItem
      width: panelScroll.width - (panelScroll.contentHeight > panelScroll.height ? 12 : 0)
      spacing: 10

      Row {
        parent: panelContent
        x: 16
        y: 16
        width: popup.width - 32
        height: 40
        spacing: 8
        Column {
          width: parent.width - 80
          anchors.verticalCenter: parent.verticalCenter
          spacing: 2
          Label {
            width: parent.width
            text: popup.title
            font.pixelSize: Design.typography.heading
            color: popup.controller.controlPrimaryText
          }
          Label {
            width: parent.width
            text: popup.subtitle
            visible: text.length > 0
            color: popup.controller.controlSecondaryText
            Accessible.name: popup.subtitleDescription
            activeFocusOnTab: popup.pinned && truncated
            HoverHandler { id: subtitleHover }
            SettingsHint {
              controller: popup.controller
              requested: parent.truncated && (subtitleHover.hovered || parent.activeFocus)
              text: popup.subtitleDescription
            }
          }
        }
        HeaderSettingsButton {
          controller: popup.controller
          description: popup.settingsDescription
          keyboardEnabled: popup.pinned
          anchors.verticalCenter: parent.verticalCenter
          onActivated: popup.controller.openSystemSettings(popup.panel.screen, popup.settingsPage)
        }
        Item {
          id: closeButton
          anchors.verticalCenter: parent.verticalCenter
          width: Design.panel.headerHeight
          height: Design.panel.headerHeight
          activeFocusOnTab: popup.pinned
          Keys.onReturnPressed: popup.requestClose()
          Keys.onSpacePressed: popup.requestClose()
          Accessible.role: Accessible.Button
          Accessible.name: "Close " + popup.title
          Accessible.onPressAction: popup.requestClose()
          Rectangle {
            anchors.fill: parent
            color: closeArea.containsMouse ? popup.controller.controlHover : popup.controller.controlSurface
            border.width: closeButton.activeFocus ? Design.stroke.focus : 0
            border.color: popup.controller.controlActiveIcon
            radius: Design.radius.menu
          }
          LucideIcon {
            anchors.centerIn: parent
            width: Design.icon.header
            height: Design.icon.header
            source: popup.controller.icon("x")
            color: popup.controller.controlSecondaryText
          }
          MouseArea {
            id: closeArea
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            hoverEnabled: true
            onClicked: popup.requestClose()
          }
        }
      }

      Label {
        visible: !popup.service || controls.status === Loader.Error
        text: popup.title + " controls unavailable"
      }
      PanelLoader {
        id: controls
        width: parent.width
        center: popup
        available: !!popup.service
        module: popup.controlsModule
        initialProperties: () => ({ popup, closeButtonItem: closeButton })
      }

    }
  }
}
