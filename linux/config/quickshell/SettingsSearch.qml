pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Window
import QtQuick.Controls.Basic as Controls
import "SettingsSearch.js" as Search
import "DesignTokens.js" as Design

SettingsTextField {
  id: search
  required property var sections
  required property var fields
  readonly property real availableWidth: Window.width - 80
  signal chosen(var result)
  placeholderText: "Search settings"
  Accessible.name: placeholderText
  readonly property bool searching: text.trim().length > 0
  readonly property var entries: searching ? Search.prepare(sections, fields, controller.batteryAvailable) : []
  readonly property var matches: Search.results(text, entries)
  onMatchesChanged: results.currentIndex = matches.length ? 0 : -1
  onSearchingChanged: {
    if (searching) popup.open()
    else popup.close()
  }
  onVisibleChanged: if (!visible) clear()
  onAccepted: choose(results.currentIndex)
  Keys.onDownPressed: results.incrementCurrentIndex()
  Keys.onUpPressed: results.decrementCurrentIndex()
  Keys.onEscapePressed: event => {
    event.accepted = text.length > 0
    clear()
  }
  function choose(index) {
    const match = matches[index]
    if (!match) return
    clear()
    chosen(match)
  }
  Shortcut {
    sequences: [StandardKey.Find]
    onActivated: { search.forceActiveFocus(); search.selectAll() }
  }
  Controls.Popup {
    id: popup
    y: search.height + 4
    width: Math.min(420, search.availableWidth)
    x: search.width - width
    height: Math.min(300, Math.max(48, results.contentHeight + 12))
    padding: 6
    onClosed: search.clear()
    background: Rectangle {
      radius: Design.radius.control
      color: search.controller.controlSurface
      border.color: search.controller.controlSurfaceBorder
    }
    contentItem: ListView {
      id: results
      clip: true
      boundsBehavior: Flickable.StopAtBounds
      model: search.matches
      Controls.ScrollBar.vertical: Controls.ScrollBar {}
      Text {
        anchors.centerIn: parent
        visible: !results.count
        text: "No matching settings"
        font.family: search.controller.fontFamily
        font.pixelSize: Design.typography.body
        color: search.controller.controlSecondaryText
      }
      delegate: Controls.ItemDelegate {
        id: result
        required property int index
        required property var modelData
        width: results.width
        padding: 10
        Accessible.name: modelData.label
        onClicked: search.choose(index)
        background: Rectangle {
          radius: Design.radius.control
          color: result.ListView.isCurrentItem ? search.controller.controlActive
            : result.hovered ? search.controller.controlHover : "transparent"
        }
        contentItem: Text {
          text: result.modelData.label
          wrapMode: Text.Wrap
          textFormat: Text.PlainText
          font.family: search.controller.fontFamily
          font.pixelSize: Design.typography.body
          color: search.controller.controlPrimaryText
        }
      }
    }
  }
}
