import QtQuick

Item {
  id: backdrop
  property bool editing: false
  property var current: null
  property var pending: null
  property real focusAmount: editing ? 1 : 0
  Behavior on focusAmount {
    NumberAnimation { duration: backdrop.editing ? 320 : 480; easing.type: Easing.InOutQuad }
  }

  // Only the incoming layer fades. The old image stays fully opaque until
  // its replacement is decoded and the transition has finished.
  function present(frame) {
    if (!frame?.sharp) return
    if (transition.running) {
      pending = frame
      return
    }
    const target = current === first ? second : first
    target.active = false
    target.frame = frame
    target.z = 1
    target.opacity = 0
    target.active = true
  }
  function show(target) {
    if (current && target.frame.options?.smoothWallpaper !== false) {
      transition.target = target
      transition.start()
    } else {
      target.opacity = 1
      finish(target)
    }
  }
  function finish(target) {
    if (current && current !== target) current.active = false
    current = target
    current.z = 0
    if (pending) {
      const frame = pending
      pending = null
      present(frame)
    }
  }
  NumberAnimation {
    id: transition
    property: "opacity"
    to: 1
    duration: 3500
    easing.type: Easing.InOutQuad
    onFinished: backdrop.finish(target)
  }
  component Layer: Loader {
    id: slot
    anchors.fill: parent
    active: false
    property var frame
    sourceComponent: Item {
      readonly property var settings: slot.frame.options ?? ({})
      readonly property real amount: settings.sharpIdle === false ? 1 : backdrop.focusAmount
      readonly property real shade: settings.adaptiveContrast === false ? 0 : (slot.frame.shade ?? 0.12)
      readonly property real brightness: (settings.wallpaperBrightness ?? 78) / 100
      Image {
        anchors.fill: parent
        source: slot.frame.sharp
        sourceSize.width: Math.max(1, Math.round(backdrop.width * Screen.devicePixelRatio))
        asynchronous: true
        cache: false
        fillMode: Image.PreserveAspectCrop
        onStatusChanged: if (status === Image.Ready) backdrop.show(slot)
      }
      Image {
        anchors.fill: parent
        source: slot.frame.blur !== slot.frame.sharp ? slot.frame.blur ?? "" : ""
        asynchronous: true
        cache: false
        fillMode: Image.PreserveAspectCrop
        opacity: parent.amount
      }
      Rectangle {
        anchors.fill: parent
        color: "black"
        opacity: 1 - parent.brightness * (1 - parent.shade) * (1 - 0.32 * parent.amount)
      }
    }
  }
  Layer { id: first }
  Layer { id: second }
}
