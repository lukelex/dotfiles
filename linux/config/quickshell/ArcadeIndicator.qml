import QtQuick

Canvas {
  id: marker

  height: 20
  width: 24

  property real mouthAngle: 0.42
  property real ghostOffsetY: 0
  property real ghostScaleX: 1
  property real ghostScaleY: 1
  required property bool active
  required property bool full
  required property color foreground
  required property color outline
  property bool ready: false
  required property int transitionTick
  signal activated()

  // Move the painted ghost as a texture instead of redrawing its
  // outline and eyes for every frame of the bounce.
  transform: [
    Scale {
      origin.x: marker.width / 2
      origin.y: marker.height / 2
      xScale: marker.ghostScaleX
      yScale: marker.ghostScaleY
    },
    Translate { y: marker.ghostOffsetY }
  ]

  function resetGhost() {
    ghostAnimation.stop()
    ghostOffsetY = 0
    ghostScaleX = 1
    ghostScaleY = 1
  }

  Component.onCompleted: ready = true
  onActiveChanged: {
    if (marker.active && marker.ready) {
      marker.resetGhost()
      biteAnimation.restart()
      activated()
    }
    else if (!marker.active) {
      biteAnimation.stop()
      marker.mouthAngle = 0.42
    }
    requestPaint()
  }
  onFullChanged: {
    if (!marker.full)
      marker.resetGhost()
    requestPaint()
  }
  onForegroundChanged: requestPaint()
  onOutlineChanged: requestPaint()
  onMouthAngleChanged: requestPaint()
  onTransitionTickChanged: {
    if (marker.ready && marker.full && !marker.active)
      ghostAnimation.restart()
  }
  onPaint: {
    const context = getContext("2d")
    const centerX = width / 2
    const centerY = height / 2
    const ghost = marker.full && !marker.active

    context.clearRect(0, 0, width, height)

    if (ghost) {
      context.beginPath()
      context.moveTo(4, 18)
      context.lineTo(4, 10)
      context.arc(centerX, centerY, 8, Math.PI, 0)
      context.lineTo(20, 18)
      context.lineTo(17.3, 15)
      context.lineTo(14.7, 18)
      context.lineTo(12, 15)
      context.lineTo(9.3, 18)
      context.lineTo(6.7, 15)
      context.closePath()
      context.lineWidth = 2
      context.strokeStyle = marker.outline
      context.stroke()

      context.fillStyle = marker.foreground
      context.beginPath()
      context.arc(centerX - 3, centerY - 1, 2, 0, Math.PI * 2)
      context.arc(centerX + 3, centerY - 1, 2, 0, Math.PI * 2)
      context.fill()
    }

    if (marker.active) {
      context.beginPath()
      context.moveTo(centerX, centerY)
      context.arc(centerX, centerY, 8, marker.mouthAngle, Math.PI * 2 - marker.mouthAngle)
      context.closePath()
      context.lineWidth = 2
      context.strokeStyle = marker.outline
      context.stroke()

      context.fillStyle = marker.foreground
      context.beginPath()
      context.arc(centerX - 2, centerY - 3, 1, 0, Math.PI * 2)
      context.fill()
    } else if (!marker.full) {
      context.fillStyle = marker.outline
      context.beginPath()
      context.arc(centerX, centerY, 3, 0, Math.PI * 2)
      context.fill()
    }
  }

  SequentialAnimation {
    id: biteAnimation

    NumberAnimation { target: marker; property: "mouthAngle"; to: 0.12; duration: 70 }
    NumberAnimation { target: marker; property: "mouthAngle"; to: 0.42; duration: 70 }
    NumberAnimation { target: marker; property: "mouthAngle"; to: 0.12; duration: 70 }
    NumberAnimation { target: marker; property: "mouthAngle"; to: 0.42; duration: 70 }
  }

  SequentialAnimation {
    id: ghostAnimation

    ParallelAnimation {
      NumberAnimation { target: marker; property: "ghostOffsetY"; to: -2; duration: 70; easing.type: Easing.OutQuad }
      NumberAnimation { target: marker; property: "ghostScaleX"; to: 1.06; duration: 70; easing.type: Easing.OutQuad }
      NumberAnimation { target: marker; property: "ghostScaleY"; to: 0.94; duration: 70; easing.type: Easing.OutQuad }
    }
    ParallelAnimation {
      NumberAnimation { target: marker; property: "ghostOffsetY"; to: 0; duration: 120; easing.type: Easing.InOutSine }
      NumberAnimation { target: marker; property: "ghostScaleX"; to: 1; duration: 120; easing.type: Easing.OutQuad }
      NumberAnimation { target: marker; property: "ghostScaleY"; to: 1; duration: 120; easing.type: Easing.OutQuad }
    }
  }
}
