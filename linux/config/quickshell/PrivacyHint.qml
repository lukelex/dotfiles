pragma ComponentBehavior: Bound

import Quickshell
import QtQuick
import "DesignTokens.js" as Design
import QtQuick.Controls.Basic as Controls

Scope {
  id: popup

  required property var controller
  required property var panel
  required property MouseArea trigger
  required property string title
  required property string iconName
  required property var applications
  property var applicationDetails: ({})
  property bool muted: false
  readonly property string deviceSummary: applications.map(name =>
    applicationDetails[name] ? name + ": " + applicationDetails[name] : name).join("; ")
  property bool shown: false
  readonly property bool hovered: trigger.containsMouse && trigger.visible

  readonly property int width: Math.min(300, panel.screen.width - 24)
  readonly property int height: body.implicitHeight + 32
  readonly property bool visible: preview.visible
  onVisibleChanged: if (!visible) {
    shown = false
    morph.reset()
  }
  readonly property bool reducedMotion: controller.notificationService?.reduceMotion ?? true
  readonly property bool available: applications.length > 0 && trigger.visible
  onAvailableChanged: if (!available) dismiss()
  onShownChanged: {
    if (shown && available) {
      preview.visible = true
      morph.animate(true)
    } else if (visible) {
      morph.animate(false)
    }
  }

  function dismiss() {
    openDelay.stop()
    preview.visible = false
    shown = false
  }

  onHoveredChanged: {
    if (hovered)
      openDelay.restart()
    else
      openDelay.stop()
  }

  Connections {
    target: popup.trigger
    function onClicked() {
      popup.dismiss()
    }
  }

  Timer {
    id: openDelay
    interval: 350
    onTriggered: popup.shown = popup.available && popup.hovered
  }

  Timer {
    interval: popup.controller.preferences.value("desktop.hoverCloseDelayMs", 600)
    running: popup.shown && !popup.hovered && !surfaceHover.hovered
    onTriggered: popup.shown = false
  }

  MorphPreview {
    id: preview
    surface: morph
    window: popup.panel.previewWindow
  }

  BarMorph {
    id: morph
    host: popup
    previewWindow: preview
    sourceItem: popup.trigger.parent
    bodyRadius: 16
    bodyLeft: Math.max(12, Math.min(host.panel.width - host.width - 12,
      Math.round(capsule.x + (capsule.width - host.width) / 2)))
    HoverHandler { id: surfaceHover }

    Column {
      id: body
      parent: morph.contentItem
      x: 16
      y: 16
      width: parent.width - 32
      spacing: Design.spacing.related

      Row {
        width: parent.width
        spacing: 10

        LucideIcon {
          width: 18
          height: 18
          anchors.verticalCenter: parent.verticalCenter
          source: popup.controller.icon(popup.iconName)
          color: popup.muted ? popup.controller.controlSecondaryText : popup.controller.controlActiveIcon
        }

        Text {
          width: parent.width - 18 - appCount.width - 2 * parent.spacing
          text: popup.title
          wrapMode: Text.Wrap
          color: popup.controller.controlPrimaryText
          font.family: popup.controller.fontFamily
          font.pixelSize: Design.typography.heading
          font.bold: true
          textFormat: Text.PlainText
        }
        Text {
          id: appCount
          anchors.verticalCenter: parent.verticalCenter
          text: popup.applications.length + (popup.applications.length === 1 ? " app" : " apps")
          color: popup.controller.controlSecondaryText
          font.family: popup.controller.fontFamily
          font.pixelSize: Design.typography.body
        }
      }

      Text {
        width: parent.width
        visible: popup.muted
        text: "All active inputs muted"
        color: popup.controller.controlSecondaryText
        font.family: popup.controller.fontFamily
        font.pixelSize: 12
        wrapMode: Text.Wrap
      }

      Flickable {
        id: list
        width: parent.width
        height: Math.min(appRows.implicitHeight, 220, Math.max(40, popup.panel.screen.height - 180))
        contentWidth: width
        contentHeight: appRows.implicitHeight
        clip: true
        boundsBehavior: Flickable.StopAtBounds

        Column {
          id: appRows
          width: list.width - (list.contentHeight > list.height ? 12 : 0)
          spacing: 6

          Repeater {
            model: popup.applications

            Rectangle {
              id: appRow
              required property string modelData
              width: appRows.width
              height: appText.implicitHeight + 2 * Design.spacing.small
              radius: Design.radius.control
              color: popup.controller.controlSurface

              Column {
                id: appText
                x: 12
                y: Design.spacing.small
                width: parent.width - 24
                spacing: Design.spacing.tight

                Text {
                  width: parent.width
                  text: appRow.modelData
                  textFormat: Text.PlainText
                  wrapMode: Text.Wrap
                  color: popup.controller.controlPrimaryText
                  font.family: popup.controller.fontFamily
                  font.pixelSize: Design.typography.body
                  font.bold: true
                }

                Text {
                  width: parent.width
                  text: popup.applicationDetails[appRow.modelData] || ""
                  visible: text.length > 0
                  textFormat: Text.PlainText
                  wrapMode: Text.Wrap
                  color: popup.controller.controlSecondaryText
                  font.family: popup.controller.fontFamily
                  font.pixelSize: Design.typography.caption
                }
              }
            }
          }
        }

        Controls.ScrollBar.vertical: Controls.ScrollBar {
          policy: Controls.ScrollBar.AsNeeded
        }
      }
    }
  }
}
