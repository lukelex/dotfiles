pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Window
import QtQuick.Controls.Basic as Controls

Controls.ScrollView {
  id: scroll
  readonly property Flickable flickable: contentItem as Flickable
  contentWidth: availableWidth
  clip: true
  Connections {
    target: scroll.Window.window
    function onActiveFocusItemChanged() {
      const item = scroll.Window.activeFocusItem
      const view = scroll.flickable
      if (!scroll.visible || !view || !item || view.moving || view.dragging) return
      let ancestor = item
      while (ancestor && ancestor !== view.contentItem) ancestor = ancestor.parent
      if (!ancestor) return
      const top = item.mapToItem(view, 0, 0).y
      const bottom = top + item.height
      if (top < 0) view.contentY += top - 6
      else if (bottom > view.height) view.contentY += bottom - view.height + 6
      else return
      view.returnToBounds()
    }
  }
  function resetPosition() {
    restore.stop()
    if (flickable) flickable.contentY = flickable.originY
  }
  function preservePosition() {
    if (!flickable) return
    restore.offset = flickable.contentY - flickable.originY
    restore.restart()
  }
  Timer {
    id: restore
    property real offset: 0
    interval: 16
    onTriggered: {
      if (!scroll.flickable || scroll.flickable.moving) return
      scroll.flickable.contentY = scroll.flickable.originY + offset
      scroll.flickable.returnToBounds()
    }
  }
  onVisibleChanged: { if (visible) resetPosition() }
  Binding {
    target: scroll.contentItem
    property: "boundsBehavior"
    value: Flickable.StopAtBounds
  }
}
