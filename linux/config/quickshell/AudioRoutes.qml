pragma ComponentBehavior: Bound

import QtQuick
import "DesignTokens.js" as Design

Column {
  id: routes
  required property var controller
  required property var applications
  required property string defaultDevice
  required property bool recording
  required property var applicationIcon
  spacing: Design.spacing.small
  visible: applications.length > 0
  readonly property var groups: {
    const devices = new Map()
    for (const app of applications) {
      const key = recording ? app.inputName : app.outputName
      if (!devices.has(key))
        devices.set(key, { key, description: recording ? app.inputDescription : app.outputDescription, apps: [] })
      devices.get(key).apps.push(app)
    }
    return Array.from(devices.values())
  }
  Repeater {
    model: routes.groups
    delegate: Column {
      id: route
      required property var modelData
      width: routes.width
      spacing: Design.spacing.tight
      Text {
        width: parent.width
        wrapMode: Text.Wrap
        textFormat: Text.PlainText
        text: (routes.recording ? "Recording" : "Playing")
          + (routes.recording || route.modelData.key !== routes.defaultDevice ? " · " + route.modelData.description : "")
        font.family: routes.controller.fontFamily
        font.pixelSize: Design.typography.caption
        color: routes.controller.controlSecondaryText
      }
      Flow {
        width: parent.width
        spacing: Design.spacing.related
        Repeater {
          model: route.modelData.apps
          delegate: Row {
            id: app
            required property var modelData
            objectName: "audioRoute:" + route.modelData.key + ":" + modelData.name
            Accessible.role: Accessible.StaticText
            Accessible.name: appLabel.text + (routes.recording ? ", recording from " : ", playing through ")
              + route.modelData.description
            spacing: Design.spacing.tight
            Item {
              width: Design.icon.header
              height: width
              Image {
                id: image
                anchors.fill: parent
                source: routes.applicationIcon(app.modelData.name)
                sourceSize: Qt.size(32, 32)
                visible: status === Image.Ready
              }
              LucideIcon {
                anchors.fill: parent
                visible: !image.visible
                source: routes.controller.icon(routes.recording ? (app.modelData.muted ? "mic-off" : "mic") : "volume-2")
                color: routes.controller.controlSecondaryText
              }
            }
            Text {
              id: appLabel
              Accessible.ignored: true
              width: Math.max(1, Math.min(implicitWidth, route.width - Design.icon.header - app.spacing))
              text: app.modelData.name + (app.modelData.muted ? " (muted)" : "")
              textFormat: Text.PlainText
              wrapMode: Text.Wrap
              font.family: routes.controller.fontFamily
              font.pixelSize: Design.typography.body
              color: routes.controller.controlPrimaryText
            }
          }
        }
      }
    }
  }
}
