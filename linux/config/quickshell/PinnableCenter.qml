pragma ComponentBehavior: Bound

import Quickshell
import QtQuick

Scope {
  id: popup

  required property var controller
  required property var panel
  required property Item trigger
  property bool reducedMotion: controller.notificationService?.reduceMotion ?? true
  property bool hoverDismissal: false
  property int hoverDelay: controller.preferences.value("desktop.hoverCloseDelayMs", 600)
  readonly property bool pinVisible: pinnedPopup.visible
  readonly property alias surface: content
  signal preparing(bool fresh)
  signal dismissing()
  signal focused()
  property bool pinned: false
  property bool closing: false
  property bool promotionPending: false
  property var promotionSnapshot: null
  property var promotionWindow: null
  property int pinRequest: 0
  readonly property bool visible: preview.visible || pinnedPopup.visible
  function openPinned(request) {
    if (request !== popup.pinRequest)
      return
    if (popup.pinned && !popup.closing)
      pinnedPopup.open()
    popup.promotionPending = false
  }

  function requestOpen(pin = false) {
    if (!pin && popup.closing && popup.pinned)
      return
    popup.preparing(!popup.visible && !popup.pinned)
    popup.hoverDismissal = false
    popup.cancelClose()
    popup.closing = false
    if (pin || popup.pinned) {
      popup.pinned = true
      if (pinnedPopup.visible || popup.promotionPending)
        return
      popup.promotionPending = true
      const request = ++popup.pinRequest
      if (preview.visible) {
        content.animate(true)
        const captured = content.grabToImage(result => {
          if (request !== popup.pinRequest || !popup.pinned || popup.closing)
            return
          popup.promotionSnapshot = result
        })
        if (!captured) {
          popup.promotionPending = false
          popup.pinned = false
        }
      } else {
        Qt.callLater(popup.openPinned, request)
      }
    } else {
      preview.visible = true
      content.animate(true)
    }
  }

  function requestClose(immediate = false, hover = false) {
    popup.hoverDismissal = hover
    popup.dismissing()
    popup.pinRequest++
    popup.promotionPending = false
    popup.promotionSnapshot = null
    popup.promotionWindow = null
    popup.closing = true
    popup.cancelClose()
    if (pinnedPopup.visible) {
      pinnedPopup.close(immediate)
    } else {
      popup.pinned = false
    }
    if (immediate) {
      preview.visible = false
    } else if (preview.visible) {
      content.animate(false)
    }
  }

  function scheduleClose() {
    if (!popup.pinned)
      closeTimer.restart()
  }

  function resumeHover() {
    popup.cancelClose()
    if (popup.closing && popup.hoverDismissal) popup.requestOpen()
  }

  function cancelClose() {
    closeTimer.stop()
  }

  onVisibleChanged: {
    if (!visible) {
      popup.pinned = false
      popup.hoverDismissal = false
      closeTimer.stop()
      popup.pinRequest++
      popup.promotionPending = false
      popup.promotionSnapshot = null
      popup.promotionWindow = null
      content.reset()
    }
  }

  MorphPreview {
    id: preview
    surface: content
    window: popup.panel.previewWindow

    Image {
      anchors.fill: parent
      source: popup.promotionSnapshot ? popup.promotionSnapshot.url : ""
      visible: popup.promotionSnapshot !== null
      z: 1
      onStatusChanged: {
        if (status === Image.Ready)
          Qt.callLater(popup.openPinned, popup.pinRequest)
      }
    }
  }

  Connections {
    target: popup.promotionWindow
    function onFrameSwapped() {
      if (pinnedPopup.visible && popup.promotionSnapshot) {
        preview.visible = false
        popup.promotionSnapshot = null
        popup.promotionWindow = null
      }
    }
  }

  MorphPopup {
    id: pinnedPopup
    surface: content
    grabFocus: true

    function open() {
      pinnedPopup.visible = true
      // The preview snapshot bridges the first pinned frame.
      if (popup.promotionSnapshot) {
        popup.promotionWindow = content.nativeWindow
        preview.contentItem.Window.window.raise()
      }
      content.forceActiveFocus()
      popup.focused()
      content.animate(true)
    }

    function close(immediate = true) {
      preview.visible = !immediate && !popup.reducedMotion
      popup.pinned = false
      pinnedPopup.visible = false
      popup.promotionSnapshot = null
      popup.promotionWindow = null
    }
    onVisibleChanged: if (!visible && popup.pinned) popup.requestClose(true)
  }

  Timer {
    id: closeTimer
    interval: popup.hoverDelay
    onTriggered: {
      if (!popup.pinned && !content.overTrigger)
        popup.requestClose(false, true)
    }
  }

  BarMorph {
    id: content
    host: popup
    previewWindow: preview
    pinnedWindow: pinnedPopup
    HoverHandler {
      onHoveredChanged: {
        if (hovered)
          popup.resumeHover()
        else
          popup.scheduleClose()
      }
    }
  }
}
