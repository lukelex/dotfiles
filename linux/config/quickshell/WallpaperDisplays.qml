pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls.Basic as Controls
import "DesignTokens.js" as Design

Item {
  id: map
  required property var action
  required property var controller
  required property var collectionService
  readonly property var bounds: action.bounds
  readonly property real factor: Math.min(width / bounds.width, 130 / bounds.height)
  implicitHeight: Math.ceil(bounds.height * factor)
  Repeater {
    model: map.visible ? map.action.geometry : []
    delegate: Controls.Button {
      id: monitor
      required property var modelData
      readonly property bool chosen: map.action.output === modelData.name || map.action.span
      readonly property string key: map.action.layout.outputs[modelData.name] ? modelData.name : ""
      x: (map.width - map.bounds.width * map.factor) / 2 + (modelData.x - map.bounds.x) * map.factor + 2
      y: (modelData.y - map.bounds.y) * map.factor + 2
      width: Math.max(1, modelData.width * map.factor - 4)
      height: Math.max(1, modelData.height * map.factor - 4)
      padding: 3
      Accessible.name: modelData.name + " · " + modelData.width + " × " + modelData.height
      Accessible.selected: chosen
      onClicked: map.action.selectOutput(modelData.name)
      background: Rectangle {
        color: map.controller.controlBackground
        radius: Design.radius.control
        border.width: 2
        border.color: monitor.activeFocus || monitor.chosen || target.containsDrag
          ? map.controller.controlActiveIcon : map.controller.controlSurfaceBorder
      }
      contentItem: Item {
        clip: true
        Image {
          id: picture
          anchors.fill: parent
          asynchronous: true
          autoTransform: true
          cache: false
          sourceSize.width: 420
          source: map.collectionService.state.previews?.[monitor.key] || ""
          fillMode: Image.PreserveAspectCrop
          Connections {
            target: map.action
            function onApplied() {
              picture.source = ""
              picture.source = Qt.binding(() => map.collectionService.state.previews?.[monitor.key] || "")
            }
          }
        }
        Rectangle {
          anchors.bottom: parent.bottom
          width: parent.width
          height: nameLabel.implicitHeight + 6
          color: target.containsDrag ? map.controller.controlActive : map.controller.controlSurface
          Text {
            id: nameLabel
            anchors.centerIn: parent
            width: parent.width - 4
            font.family: map.controller.fontFamily
            font.pixelSize: Design.typography.caption
            color: map.controller.controlPrimaryText
            horizontalAlignment: Text.AlignHCenter
            elide: Text.ElideRight
            text: (monitor.chosen ? "✓ " : "") + monitor.modelData.name
          }
        }
        DropArea {
          id: target
          anchors.fill: parent
          onDropped: drop => map.action.acceptDrop(drop, monitor.modelData.name)
        }
      }
      SettingsHint {
        controller: map.controller
        requested: monitor.hovered || monitor.activeFocus
        text: monitor.Accessible.name
      }
    }
  }
}
