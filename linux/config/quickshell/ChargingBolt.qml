import QtQuick

LucideIcon {
  required property var controller
  required property real iconSize
  objectName: "chargingBolt"
  source: controller.icon("charging-bolt")
  implicitHeight: Math.round(iconSize * 0.8)
  implicitWidth: Math.round(implicitHeight * 10 / 16)
  anchors.verticalCenter: parent.verticalCenter
}
