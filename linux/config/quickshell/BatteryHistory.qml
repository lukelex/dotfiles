pragma ComponentBehavior: Bound

import QtQuick
import "DesignTokens.js" as Design

Column {
  id: chart
  required property var controller
  property string currentReading: ""
  readonly property var samples: controller.powerService?.panelData.samples ?? []
  readonly property bool charging: controller.batteryState === "charging"
  readonly property var points: samples.filter(row => row[2] === (charging ? 1 : 2)
    && Number.isFinite(row[1]) && row[1] >= 0 && row[0] >= -1800 && row[0] <= 0)
  readonly property real ceilingWatts: Math.max(1, Math.ceil(points.reduce((peak, row) => Math.max(peak, row[1]), 0)))
  readonly property real average: points.length ? points.reduce((sum, row) => sum + row[1], 0) / points.length : 0
  visible: controller.batteryAvailable && (charging || controller.batteryState === "discharging") && points.length > 0
  spacing: Design.spacing.small

  Flow {
    width: parent.width
    spacing: Design.spacing.tight
    Text {
      id: summary
      width: Math.min(parent.width, implicitWidth)
      text: (chart.charging ? "Charging" : "Discharge") + " · 30 min · Avg " + chart.average.toFixed(1) + " W"
      wrapMode: Text.Wrap
      font.family: chart.controller.fontFamily
      font.pixelSize: Design.typography.body
      color: chart.controller.controlPrimaryText
    }
    Text {
      visible: !!text
      text: chart.currentReading
      width: Math.min(parent.width, Math.max(implicitWidth, parent.width - summary.width - parent.spacing))
      horizontalAlignment: width > implicitWidth ? Text.AlignRight : Text.AlignLeft
      wrapMode: Text.Wrap
      font.family: chart.controller.fontFamily
      font.pixelSize: Design.typography.body
      font.bold: true
      color: chart.controller.controlPrimaryText
    }
  }

  Canvas {
    id: plot
    width: parent.width - scaleLabel.width - Design.spacing.small
    height: 52
    property color ink: chart.controller.controlActiveIcon
    property color axisColor: chart.controller.controlSurfaceBorder
    onAxisColorChanged: requestPaint()
    onWidthChanged: requestPaint()
    property var values: chart.points
    onInkChanged: requestPaint()
    onValuesChanged: requestPaint()
    onVisibleChanged: if (visible) requestPaint()
    onPaint: {
      const ctx = getContext("2d")
      ctx.clearRect(0, 0, width, height)
      ctx.fillStyle = axisColor
      ctx.fillRect(0, height - 1, width, 1)
      ctx.fillStyle = ink
      for (const [age, watts] of values) {
        const h = height * watts / chart.ceilingWatts
        ctx.fillRect((width - 2) * (1 + age / 1800), height - h, 2, h)
      }
    }
    Text {
      id: scaleLabel
      x: parent.width + Design.spacing.small
      text: chart.ceilingWatts + " W"
      color: chart.controller.controlSecondaryText
      font.family: chart.controller.fontFamily
      font.pixelSize: Design.typography.caption
    }
    Text {
      x: scaleLabel.x
      y: parent.height - height
      text: "0 W"
      color: scaleLabel.color
      font: scaleLabel.font
    }
  }
}
