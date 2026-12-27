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
  readonly property real width: Math.max(1, Math.min(Design.panel.width, (popup.panel.screen ? popup.panel.screen.width : popup.panel.width) - 2 * Design.panel.gap))
  readonly property real availableHeight: Math.max(1, (popup.panel.screen ? popup.panel.screen.height : 768) - popup.panel.height - 24)
  readonly property real height: Math.min(availableHeight, sections.implicitHeight + 82)
  signal shown()
  signal escapeRequested(var event)

  component Label: ConnectivityLabel { host: popup }

  FocusScope {
    id: panelContent
    parent: popup.surface.contentItem
    width: popup.width
    height: popup.height
    focus: popup.pinned
    Keys.onEscapePressed: function(event) {
      event.accepted = false
      popup.escapeRequested(event)
      if (!event.accepted) popup.requestClose()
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

      PanelHeader {
        id: header
        parent: panelContent
        x: 16
        y: 16
        width: popup.width - 32
        height: 40
        host: popup
        title: popup.title
        subtitle: popup.subtitle
        subtitleDescription: popup.subtitleDescription
        HeaderSettingsButton {
          visible: popup.settingsPage !== ""
          controller: popup.controller
          description: popup.settingsDescription
          keyboardEnabled: popup.pinned
          anchors.verticalCenter: parent.verticalCenter
          onActivated: popup.controller.openSystemSettings(popup.panel.screen, popup.settingsPage)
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
        initialProperties: () => ({ popup, closeButtonItem: header.closeButtonItem })
      }

    }
  }
}
