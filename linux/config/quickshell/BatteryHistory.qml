pragma ComponentBehavior: Bound

import QtQuick
import "DesignTokens.js" as Design

Column {
  id: chart
  required property var controller
  readonly property var samples: controller.powerService?.panelData.samples ?? []
  readonly property bool charging: controller.batteryState === "charging"
  readonly property var points: samples.filter(row => row[2] === (charging ? 1 : 2))
  readonly property real average: points.length ? points.reduce((sum, row) => sum + row[1], 0) / points.length : 0
  visible: controller.batteryAvailable && points.length > 0
  spacing: Design.spacing.small

  Text {
    width: parent.width
    text: (chart.charging ? "Charging" : "Discharge") + " · Last 30 min · Average " + chart.average.toFixed(1) + " W"
    wrapMode: Text.Wrap
    font.family: chart.controller.fontFamily
    font.pixelSize: Design.typography.body
    color: chart.controller.controlPrimaryText
  }

  Canvas {
    id: plot
    width: parent.width
    height: 52
    property color ink: chart.controller.controlActiveIcon
    property var values: chart.points
    onInkChanged: requestPaint()
    onValuesChanged: requestPaint()
    onVisibleChanged: if (visible) requestPaint()
    onPaint: {
      const ctx = getContext("2d")
      ctx.clearRect(0, 0, width, height)
      const peak = Math.max(0.01, ...values.map(row => row[1]))
      ctx.fillStyle = ink
      for (const [age, watts] of values) {
        const h = Math.max(1, height * watts / peak)
        ctx.fillRect((width - 2) * (1 + age / 1800), height - h, 2, h)
      }
    }
  }
}
