pragma ComponentBehavior: Bound
import QtQuick

Item {
  id: backdrop
  property string motion: "normal"
  property bool editing: false
  // Only the wallpaper is revealed; the lock surface stays opaque.
  property real exitProgress: 0
  property Component previewEffect: null
  property var current: null
  property var pending: null
  property string requestedKey: ""
  readonly property real dim: current?.item?.dim ?? 0
  property real focusAmount: editing ? 1 : 0
  Behavior on focusAmount {
    NumberAnimation { duration: backdrop.motion === "off" ? 0 : backdrop.motion === "reduced" ? 100 : backdrop.editing ? 320 : 480; easing.type: Easing.InOutQuad }
  }

  // Only the incoming layer fades. The old image stays fully opaque until
  // its replacement is decoded and the transition has finished.
  function present(frame) {
    if (!frame?.sharp) {
      if (frame?.solid) {
        requestedKey = ""
        transition.stop()
        pending = null
        current = null
        first.active = second.active = false
      }
      return
    }
    if (transition.running) {
      pending = frame
      return
    }
    if (frame.key && frame.key === requestedKey) return
    requestedKey = frame.key ?? ""
    const target = current === first ? second : first
    target.active = false
    target.frame = frame
    target.z = 1
    target.blend = 0
    target.active = true
  }
  function show(target) {
    // A resize can re-decode either layer while a fade is in flight.
    if (target === current || transition.running) return
    if (motion === "normal" && current && target.frame.options?.smoothWallpaper !== false) {
      transition.target = target
      transition.started = Date.now()
      transition.start()
    } else {
      target.blend = 1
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
  // Only slow wallpaper changes use this cadence. Keep the clock, focus
  // and password feedback on Qt's normal animation driver.
  Timer {
    id: transition
    property var target
    property double started
    interval: 32
    repeat: true
    onTriggered: {
      const t = (Date.now() - started) / 3500
      if (t >= 1 || t < 0) {
        stop()
        target.blend = 1
        backdrop.finish(target)
      } else {
        target.blend = t < 0.5 ? 2 * t * t : 1 - 2 * (1 - t) * (1 - t)
      }
    }
  }
  component Layer: Loader {
    id: slot
    // The software renderer blends in 8 bits. Avoid invalidating the
    // whole display when successive eased values quantize identically.
    property real blend: 0
    opacity: Math.round(blend * 255) / 255
    anchors.fill: parent
    active: false
    property var frame
    sourceComponent: Item {
      readonly property var settings: slot.frame.options ?? ({})
      readonly property real amount: (settings.sharpIdle === false ? 1 : backdrop.focusAmount) * (1 - backdrop.exitProgress)
      readonly property real shade: settings.adaptiveContrast === false ? 0 : (slot.frame.shade ?? 0.12)
      readonly property real brightness: (settings.wallpaperBrightness ?? 78) / 100
      readonly property real dim: 1 - brightness * (1 - shade) * (1 - 0.32 * amount)
      Image {
        anchors.fill: parent
        source: slot.frame.sharp
        layer.enabled: !!backdrop.previewEffect && parent.amount > 0.5
        layer.effect: backdrop.previewEffect
        sourceSize.width: Math.max(1, Math.round(backdrop.width * Screen.devicePixelRatio))
        asynchronous: true
        retainWhileLoading: true
        cache: false
        fillMode: Image.PreserveAspectCrop
        onStatusChanged: {
          if (status === Image.Ready) backdrop.show(slot)
          if (status === Image.Error && slot !== backdrop.current) backdrop.requestedKey = ""
        }
      }
      Image {
        anchors.fill: parent
        source: slot.frame.blur !== slot.frame.sharp ? slot.frame.blur ?? "" : ""
        asynchronous: true
        retainWhileLoading: true
        cache: false
        fillMode: Image.PreserveAspectCrop
        opacity: parent.amount
      }
    }
  }
  Layer { id: first }
  Layer { id: second }
  // Apply contrast once. Stacking two translucent shades during a fade
  // otherwise darkens the midpoint even between identical landscapes.
  Rectangle {
    objectName: "wallpaperShade"
    anchors.fill: parent
    z: 2
    color: "black"
    opacity: (1 - backdrop.exitProgress) * (transition.running && transition.target?.item
      ? backdrop.dim + (transition.target.item.dim - backdrop.dim) * transition.target.opacity
      : backdrop.dim)
  }
}
