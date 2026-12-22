import QtQuick
import QtQuick.Window
import "DesignTokens.js" as Design

QtObject {
  id: reveal
  required property Flickable view
  property bool enabled: true
  signal scrolled()
  readonly property Connections focusChanges: Connections {
    target: reveal.enabled && reveal.view?.visible ? reveal.view.Window.window : null
    function onActiveFocusItemChanged() { reveal.showFocusedItem() }
  }

  function showFocusedItem() {
    const item = reveal.view.Window.activeFocusItem
    const viewport = reveal.view
    if (!item || viewport.moving || viewport.dragging) return
    let ancestor = item.parent
    while (ancestor && ancestor !== viewport.contentItem) ancestor = ancestor.parent
    if (!ancestor) return

    const top = item.mapToItem(viewport, 0, 0).y
    const bottom = top + item.height
    if (top >= 0 && bottom <= viewport.height) return
    const delta = top < 0 || item.height > viewport.height
      ? top - Design.spacing.tight : bottom - viewport.height + Design.spacing.tight
    const end = viewport.originY + Math.max(0, viewport.contentHeight - viewport.height)
    const y = Math.max(viewport.originY, Math.min(end, viewport.contentY + delta))
    if (y === viewport.contentY) return
    reveal.scrolled()
    viewport.contentY = y
  }
}
