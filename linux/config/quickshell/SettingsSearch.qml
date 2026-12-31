pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Window
import QtQuick.Controls.Basic as Controls
import "SettingsRegistry.js" as Search
import "DesignTokens.js" as Design

SettingsTextField {
  id: search
  required property var sections
  required property var fields
  property var applications: []
  property string section: ""
  property bool local: false
  property var localCards: []
  onSectionChanged: local = false
  onActiveFocusChanged: if (!activeFocus && !searching) local = false
  readonly property real availableWidth: Window.width - 80
  signal chosen(var result)
  placeholderText: local ? "Search this page" : "Search settings"
  Accessible.name: placeholderText
  readonly property bool searching: text.trim().length > 0
  readonly property var entries: {
    if (!searching) return []
    const all = Search.prepare(sections, fields, controller.batteryAvailable, applications)
    if (!local) return all
    const scoped = all.filter(entry => entry.result.section === section && entry.result.key)
    for (const card of localCards) {
      if (scoped.some(entry => entry.result.label.endsWith(" · " + card.title))) continue
      scoped.push({ terms: Search.normalize(card.title),
        result: { section, label: card.title, card } })
    }
    return scoped
  }
  readonly property var matches: Search.results(text, entries)
  // Update visible labels in place; replacing the whole model discards every delegate.
  ListModel { id: rows }
  onMatchesChanged: {
    if (rows.count > matches.length)
      rows.remove(matches.length, rows.count - matches.length)
    for (let i = 0; i < matches.length; i++) {
      const hit = matches[i]
      const page = sections.find(item => item.key === (hit.section === "display" ? "monitors" : hit.section))
      const row = { label: hit.label, symbol: local ? "" : page?.icon ?? "", standalone: !!hit.card }
      if (i === rows.count) rows.append(row)
      else rows.set(i, row)
    }
    results.currentIndex = matches.length ? 0 : -1
    if (results.contentY !== results.originY)
      results.positionViewAtBeginning()
  }
  onSearchingChanged: {
    if (searching) popup.open()
    else { popup.close(); local = false }
  }
  onVisibleChanged: if (!visible) clear()
  onAccepted: choose(results.currentIndex)
  Keys.onDownPressed: results.incrementCurrentIndex()
  Keys.onUpPressed: results.decrementCurrentIndex()
  Keys.onEscapePressed: event => {
    event.accepted = text.length > 0 || local
    local = false
    clear()
  }
  function startTyping(event) {
    const focused = search.Window.activeFocusItem
    if (focused instanceof TextInput || focused instanceof TextEdit
        || event.modifiers & (Qt.ControlModifier | Qt.AltModifier | Qt.MetaModifier)
        || !event.text.trim() || /[\x00-\x1f\x7f]/.test(event.text))
      return
    forceActiveFocus()
    insert(length, event.text)
    event.accepted = true
  }
  function choose(index) {
    const match = matches[index]
    if (!match) return
    clear()
    chosen(match)
  }
  Shortcut {
    sequences: [StandardKey.Find]
    onActivated: { search.local = false; search.forceActiveFocus(); search.selectAll() }
  }
  Shortcut {
    sequence: "Ctrl+Shift+F"
    enabled: !!search.section
    onActivated: { search.local = true; search.forceActiveFocus(); search.selectAll() }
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
      model: rows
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
        required property string label
        required property string symbol
        required property bool standalone
        property var pressedMatch
        width: results.width
        padding: 10
        Accessible.name: label
        Accessible.selected: result.ListView.isCurrentItem
        onPressed: pressedMatch = search.matches[index]
        onCanceled: pressedMatch = null
        onClicked: {
          const target = pressedMatch
          pressedMatch = null
          if (!target || target === search.matches[index]) search.choose(index)
        }
        background: Rectangle {
          radius: Design.radius.control
          border.width: result.ListView.isCurrentItem ? Design.stroke.focus : 0
          border.color: search.controller.controlActiveIcon
          color: Design.actionFill(search.controller, result.ListView.isCurrentItem, result.hovered, result.down, "transparent")
        }
        contentItem: Row {
          spacing: Design.spacing.related
          LucideIcon {
            id: destinationIcon
            visible: !!result.symbol
            anchors.verticalCenter: parent.verticalCenter
            width: Design.icon.header
            height: width
            source: visible ? search.controller.icon(result.symbol) : ""
            color: result.ListView.isCurrentItem ? search.controller.controlActiveIcon : search.controller.controlSecondaryText
          }
          Column {
            id: resultText
            width: parent.width - (destinationIcon.visible ? destinationIcon.width + parent.spacing : 0)
            readonly property int separator: result.standalone ? -1 : result.label.indexOf(" · ")
            spacing: Design.spacing.tight
            Text {
              width: parent.width
              text: resultText.separator < 0 ? result.label : result.label.slice(resultText.separator + 3)
              wrapMode: Text.Wrap
              textFormat: Text.PlainText
              font.family: search.controller.fontFamily
              font.pixelSize: Design.typography.body
              font.bold: result.ListView.isCurrentItem
              color: search.controller.controlPrimaryText
            }
            Text {
              width: parent.width
              visible: resultText.separator >= 0 && !search.local
              text: result.label.slice(0, resultText.separator)
              wrapMode: Text.Wrap
              textFormat: Text.PlainText
              font.family: search.controller.fontFamily
              font.pixelSize: Design.typography.caption
              color: search.controller.controlSecondaryText
            }
          }
        }
      }
    }
  }
}
