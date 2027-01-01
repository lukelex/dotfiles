pragma ComponentBehavior: Bound

import Quickshell
import Quickshell.Services.SystemTray
import QtQuick
import "DesignTokens.js" as Design
import QtQuick.Controls as Controls

Item {
  id: tray
  objectName: "systemTray"

  required property var controller
  required property var panel

  readonly property var items: SystemTray.items
  readonly property bool available: items.values.length > 0
  // Keep the panel open during the deferred handoff to the native menu.
  readonly property bool menuOpen: !!activeMenuCell || menuAnchor.visible
  property var activeMenuCell: null
  property var activeMenuItem: null

  signal menuClosed()

  height: available ? surface.height : 0
  implicitHeight: available ? surface.height : 0
  visible: available

  function tooltipText(item) {
    const title = item.tooltipTitle?.trim() || item.title?.trim() || item.id?.trim() || "Tray application"
    const detail = item.tooltipDescription?.trim()
    return detail && detail !== title ? title + "\n" + detail : title
  }

  function openMenu(item, cell) {
    if (!item.hasMenu || !item.menu)
      return

    const menu = item.menu
    if (menuAnchor.visible)
      menuAnchor.close()
    tray.panel.cancelHoverClose()
    tray.activeMenuItem = item
    tray.activeMenuCell = cell
    Qt.callLater(function() {
      if (!tray.activeMenuCell || tray.activeMenuCell !== cell || tray.activeMenuItem !== item || menuAnchor.visible)
        return
      // The application can withdraw or replace its menu before the next turn.
      if (!item || !item.hasMenu || !menu || item.menu !== menu) {
        tray.closeMenu()
        return
      }
      menuAnchor.open()
    })
  }

  function closeMenu() {
    if (menuAnchor.visible)
      menuAnchor.close()
    else if (tray.activeMenuCell) {
      tray.activeMenuItem = null
      tray.activeMenuCell = null
      tray.menuClosed()
    }
  }

  onVisibleChanged: {
    if (!visible)
      tray.closeMenu()
  }

  Rectangle {
    id: surface

    width: parent.width
    height: body.implicitHeight + 28
    color: tray.controller.controlSurface
    radius: 18

    Column {
      id: body

      x: 14
      y: 14
      width: parent.width - 28
      spacing: 10

      Row {
        width: parent.width
        Text {
          width: parent.width - countLabel.width
          color: tray.controller.controlPrimaryText
          font.family: tray.controller.fontFamily
          font.pixelSize: Design.typography.section
          text: "System tray"
          font.bold: true
        }
        Text {
          id: countLabel
          anchors.verticalCenter: parent.verticalCenter
          color: tray.controller.controlSecondaryText
          font.family: tray.controller.fontFamily
          font.pixelSize: Design.typography.caption
          text: iconScroll.overflow ? tray.items.values.length + " items" : ""
        }
      }

      Flickable {
        id: iconScroll
        readonly property int cellSize: 36
        readonly property int maxRows: 3
        // Decide overflow before reserving the gutter, independent of grid height.
        readonly property bool overflow: cells.count > maxRows * columnsFor(width)
        function columnsFor(space) {
          return Math.max(1, Math.floor((space + iconGrid.columnSpacing) / (cellSize + iconGrid.columnSpacing)))
        }

        width: parent.width
        height: Math.min(maxRows * cellSize + (maxRows - 1) * iconGrid.rowSpacing, iconGrid.implicitHeight)
        contentWidth: width
        contentHeight: iconGrid.implicitHeight
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        flickableDirection: Flickable.VerticalFlick

        Grid {
          id: iconGrid

          width: iconScroll.width - (iconScroll.overflow ? 12 : 0)
          columns: iconScroll.columnsFor(width)
          columnSpacing: 8
          rowSpacing: 8

          Repeater {
            id: cells
            model: tray.items
            onItemRemoved: (index, removed) => {
              if (hint.cell === removed) hint.cell = null
              if (tray.activeMenuCell === removed) tray.closeMenu()
            }

            delegate: Item {
              id: cell

              required property var modelData
              required property int index
              objectName: "tray:" + modelData.id
              readonly property string description: tray.tooltipText(modelData)

              width: iconScroll.cellSize
              height: iconScroll.cellSize
              opacity: modelData.status === Status.Passive ? 0.55 : 1
              Accessible.name: description
              Accessible.description: (modelData.status === Status.NeedsAttention ? "Needs attention. " : "")
                + (modelData.onlyMenu ? "Open menu" : "Activate application")
              Accessible.role: Accessible.Button
              Accessible.onPressAction: activateItem()
              activeFocusOnTab: true
              function activateItem() {
                if (cell.modelData.onlyMenu)
                  tray.openMenu(cell.modelData, cell)
                else
                  cell.modelData.activate()
              }
              Keys.onSpacePressed: event => { if (!event.isAutoRepeat) activateItem() }
              Keys.onReturnPressed: event => { if (!event.isAutoRepeat) activateItem() }
              Keys.onEnterPressed: event => { if (!event.isAutoRepeat) activateItem() }
              Keys.onPressed: event => {
                if (event.key === Qt.Key_F10 && event.modifiers === Qt.ShiftModifier) {
                  event.accepted = true
                  if (!event.isAutoRepeat) tray.openMenu(cell.modelData, cell)
                  return
                }
                if (event.modifiers !== Qt.NoModifier) return
                const columns = iconGrid.columns
                const column = index % columns
                let next = index
                switch (event.key) {
                case Qt.Key_Left: if (column > 0) next--; break
                case Qt.Key_Right: if (column + 1 < columns) next++; break
                case Qt.Key_Up: next -= columns; break
                case Qt.Key_Down: next += columns; break
                case Qt.Key_Home: next = 0; break
                case Qt.Key_End: next = cells.count - 1; break
                default: return
                }
                event.accepted = true
                if (next >= 0 && next < cells.count && next !== index)
                  cells.itemAt(next)?.forceActiveFocus()
              }
              Keys.onMenuPressed: event => {
                if (!event.isAutoRepeat) tray.openMenu(cell.modelData, cell)
              }
              Keys.onEscapePressed: event => {
                event.accepted = tray.menuOpen
                if (event.accepted) tray.closeMenu()
              }
              onActiveFocusChanged: {
                if (!activeFocus) {
                  if (!mouseArea.containsMouse && hint.cell === cell) hint.cell = null
                  return
                }
                if (y < iconScroll.contentY) iconScroll.contentY = y
                else if (y + height > iconScroll.contentY + iconScroll.height)
                  iconScroll.contentY = y + height - iconScroll.height
              }

              Rectangle {
                anchors.fill: parent
                color: cell.modelData.status === Status.NeedsAttention
                  ? Qt.rgba(tray.controller.urgent.r, tray.controller.urgent.g, tray.controller.urgent.b, 0.2)
                  : mouseArea.containsMouse ? tray.controller.controlHover : "transparent"
                border.width: cell.activeFocus ? 2 : 0
                border.color: tray.controller.controlActiveIcon
                radius: 10
              }

              Image {
                id: nativeIcon
                anchors.centerIn: parent
                asynchronous: true
                fillMode: Image.PreserveAspectFit
                height: 24
                smooth: true
                source: cell.modelData.icon
                sourceSize: Qt.size(24, 24)
                width: 24
              }

              LucideIcon {
                anchors.centerIn: parent
                width: Design.icon.section
                height: width
                visible: nativeIcon.status === Image.Null || nativeIcon.status === Image.Error
                source: visible ? tray.controller.icon("box") : ""
                color: tray.controller.controlPrimaryText
              }

              Rectangle {
                anchors.right: parent.right
                anchors.top: parent.top
                color: tray.controller.urgent
                height: 7
                radius: 4
                visible: cell.modelData.status === Status.NeedsAttention
                width: 7
              }

              MouseArea {
                id: mouseArea

                anchors.fill: parent
                acceptedButtons: Qt.LeftButton | Qt.MiddleButton | Qt.RightButton
                cursorShape: Qt.PointingHandCursor
                hoverEnabled: true
                onExited: if (!cell.activeFocus && hint.cell === cell) hint.cell = null
                onClicked: function(mouse) {
                  if (mouse.button === Qt.LeftButton) {
                    cell.activateItem()
                  } else if (mouse.button === Qt.RightButton) {
                    tray.openMenu(cell.modelData, cell)
                  } else if (mouse.button === Qt.MiddleButton) {
                    cell.modelData.secondaryActivate()
                  }
                }
              }

              // Only move the shared tooltip after the pointer settles.
              Timer {
                interval: 500
                running: (mouseArea.containsMouse || cell.activeFocus) && cell.description !== "" && !tray.menuOpen
                onTriggered: hint.cell = cell
              }
            }
          }
        }

        Controls.ScrollBar.vertical: Controls.ScrollBar {
          policy: Controls.ScrollBar.AsNeeded
        }
      }
    }
  }

  Controls.ToolTip {
    id: hint
    property var cell: null
    parent: cell || tray
    text: cell?.description ?? ""
    visible: text !== "" && !tray.menuOpen
    delay: 0
    padding: 8
    contentItem: Text {
      color: tray.controller.controlPrimaryText
      font.family: tray.controller.fontFamily
      font.pixelSize: 11
      textFormat: Text.PlainText
      text: hint.text
      width: Math.min(280, implicitWidth)
      wrapMode: Text.Wrap
    }
    background: Rectangle {
      color: tray.controller.controlSurface
      border.color: tray.controller.controlSecondaryText
      radius: 7
    }
  }

  QsMenuAnchor {
    id: menuAnchor
    objectName: "trayMenuAnchor"

    menu: tray.activeMenuItem ? tray.activeMenuItem.menu : null
    anchor.item: tray.activeMenuCell
    onClosed: {
      tray.activeMenuItem = null
      tray.activeMenuCell = null
      tray.menuClosed()
    }
  }
}
