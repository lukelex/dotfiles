pragma ComponentBehavior: Bound

import QtQuick

// Only the active preview is attached to the screen's native window. Keep
// pinned windows independent so their keyboard grabs and snapshots survive.
QtObject {
  id: preview
  required property var window
  required property MorphingSurface surface
  property bool visible: false
  default property alias data: holder.data
  readonly property Item contentItem: Item {
    id: holder
    parent: preview.window?.currentPreview === preview ? preview.window.contentItem : null
    anchors.fill: parent
  }

  onVisibleChanged: {
    if (visible) {
      const previous = window.currentPreview
      if (previous && previous !== preview) {
        previous.surface.releaseOutgoing()
        surface.takeOver(previous.surface)
      }
      window.currentPreview = preview
      if (previous && previous !== preview) {
        const old = previous.surface
        if ((!(old instanceof BarMorph) || !old.pinnedWindow?.visible) && surface.origin && old.travel === 1)
          old.fadeInto(surface, previous)
        else
          previous.visible = false
      }
    } else if (window.currentPreview === preview) {
      window.currentPreview = null
    }
  }
}
