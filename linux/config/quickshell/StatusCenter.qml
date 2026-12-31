pragma ComponentBehavior: Bound

import QtQuick
import "DesignTokens.js" as Design
import QtQuick.Controls

PinnableCenter {
  id: popup

  onPreparing: controls.acquire()
  onVisibleChanged: if (visible) popup.shown()
  signal shown()

  required property var service
  required property string title
  required property string controlsModule
  required property string settingsPage
  property string settingsDescription: title + " settings"
  property string subtitle: ""
  property string subtitleDescription: subtitle
  property string settingsField: ""
  readonly property bool wiredOnly: settingsPage === "wifi" && !!service?.ethernetConnected && !service.wifiConnected
  function reveal(item) {
    if (!item || !popup.pinned) return
    const y = item.mapToItem(panelScroll.contentItem, 0, 0).y
    panelScroll.contentY = Math.max(0, Math.min(y, panelScroll.contentHeight - panelScroll.height))
  }
  readonly property real width: Math.max(1, Math.min(Design.panel.width, (popup.panel.screen ? popup.panel.screen.width : popup.panel.width) - 2 * Design.panel.gap))
  readonly property real availableHeight: Math.max(1, (popup.panel.screen ? popup.panel.screen.height : 768) - popup.panel.height - 24)
  readonly property alias headerActions: contextualActions
  readonly property real height: Math.min(availableHeight, sections.implicitHeight + panelScroll.y + Design.panel.padding)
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
      y: header.y + header.height + Design.spacing.small
      width: parent.width - 32
      height: Math.max(1, parent.height - y - Design.panel.padding)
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
        host: popup
        title: popup.title
        subtitle: popup.subtitle
        subtitleDescription: popup.subtitleDescription
        Row {
          id: contextualActions
          anchors.verticalCenter: parent.verticalCenter
        }
        HeaderSettingsButton {
          visible: popup.settingsPage !== ""
          controller: popup.controller
          description: popup.wiredOnly ? "Network settings" : popup.settingsDescription
          keyboardEnabled: popup.pinned
          anchors.verticalCenter: parent.verticalCenter
          onActivated: {
            const device = popup.settingsPage === "bluetooth" ? controls.instance?.expanded?.dbusPath : ""
            if (device) popup.controller.openSystemSettings(popup.panel.screen, "bluetooth", "device:" + device)
            else if (popup.settingsField) popup.controller.openSystemSettings(popup.panel.screen, popup.settingsPage, popup.settingsField)
            else popup.controller.openSystemSettings(popup.panel.screen, popup.wiredOnly ? "network" : popup.settingsPage)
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
        initialProperties: () => ({ popup, closeButtonItem: header.closeButtonItem })
      }
    }
  }
}
