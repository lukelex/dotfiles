pragma ComponentBehavior: Bound

import QtQuick

Canvas {
  id: printView
  required property var controller
  required property real progress
  readonly property color accent: controller.controlActiveIcon
  readonly property color muted: controller.controlSecondaryText
  property real fill: progress
  implicitWidth: 156
  implicitHeight: 156
  Accessible.ignored: true

  Behavior on fill {
    enabled: printView.visible && printView.progress > 0 && !printView.controller.notificationService?.reduceMotion
    NumberAnimation { duration: 210; easing.type: Easing.OutCubic }
  }
  onFillChanged: requestPaint()
  onAccentChanged: requestPaint()
  onMutedChanged: requestPaint()
  onVisibleChanged: if (visible) requestPaint()

  // Generic ridge artwork. The reader supplies counts only, never an image.
  function ridges(ctx) {
    ctx.beginPath()
    ctx.moveTo(45, 40)
    ctx.bezierCurveTo(63, 23, 93, 22, 111, 40)
    ctx.moveTo(33, 69)
    ctx.bezierCurveTo(36, 48, 54, 35, 77, 35)
    ctx.bezierCurveTo(103, 35, 122, 53, 122, 78)
    ctx.moveTo(34, 80)
    ctx.bezierCurveTo(44, 75, 39, 65, 51, 53)
    ctx.bezierCurveTo(66, 38, 91, 40, 105, 55)
    ctx.moveTo(111, 64)
    ctx.bezierCurveTo(117, 78, 111, 91, 124, 94)
    ctx.moveTo(35, 92)
    ctx.bezierCurveTo(56, 81, 42, 57, 72, 52)
    ctx.moveTo(82, 52)
    ctx.bezierCurveTo(119, 59, 92, 96, 120, 104)
    ctx.moveTo(40, 100)
    ctx.bezierCurveTo(63, 83, 49, 61, 77, 60)
    ctx.bezierCurveTo(107, 60, 85, 103, 114, 112)
    ctx.moveTo(47, 107)
    ctx.bezierCurveTo(59, 97, 62, 87, 64, 78)
    ctx.bezierCurveTo(67, 64, 87, 65, 88, 79)
    ctx.bezierCurveTo(89, 99, 94, 112, 106, 119)
    ctx.moveTo(55, 114)
    ctx.bezierCurveTo(72, 98, 71, 76, 77, 77)
    ctx.bezierCurveTo(83, 77, 75, 104, 96, 124)
    ctx.moveTo(64, 120)
    ctx.quadraticCurveTo(70, 113, 73, 104)
    ctx.moveTo(73, 125)
    ctx.lineTo(77, 117)
    ctx.lineTo(84, 127)
    ctx.stroke()
  }

  onPaint: {
    const ctx = getContext("2d")
    ctx.reset()
    ctx.scale(width / 156, height / 156)
    ctx.lineCap = "round"
    ctx.lineJoin = "round"
    ctx.lineWidth = 4
    ctx.strokeStyle = muted
    ctx.globalAlpha = 0.18
    ctx.beginPath()
    ctx.arc(78, 78, 73, 0, 2 * Math.PI)
    ctx.stroke()
    ctx.globalAlpha = 0.38
    ridges(ctx)
    if (fill <= 0) return
    ctx.globalAlpha = 1
    ctx.strokeStyle = accent
    ctx.beginPath()
    ctx.arc(78, 78, 73, -Math.PI / 2, (2 * fill - 0.5) * Math.PI)
    ctx.stroke()
    ctx.save()
    ctx.beginPath()
    ctx.arc(78, 78, 55 * Math.sqrt(fill), 0, 2 * Math.PI)
    ctx.clip()
    ridges(ctx)
    ctx.restore()
  }
}
