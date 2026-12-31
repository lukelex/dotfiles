pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import QtQuick.Controls.Basic as Controls
import "DesignTokens.js" as Design
import "ZoneDisplay.js" as Zones

Controls.Popup {
  id: picker
  required property var section
  objectName: "zonePicker"
  property string key: ""
  property string role: ""
  property var preferred: []
  readonly property string existing: key ? section.prefs.value(key, "") : section.current
  readonly property string other: !key ? "" : role === "Home" ? section.away : section.home
  readonly property string selected: list.currentIndex >= 0 ? list.model[list.currentIndex] ?? "" : ""
  parent: Controls.Overlay.overlay
  anchors.centerIn: parent
  width: Math.min(480, parent.width - 32)
  height: Math.min(500, parent.height - 32)
  padding: Design.spacing.card
  modal: true
  focus: true
  function edit(field: string, name: string): void {
    key = field
    role = name
    preferred = [existing, section.current, section.home, section.away]
    search.clear()
    open()
  }
  onOpened: search.forceActiveFocus()
  background: Rectangle {
    radius: Design.radius.card
    color: picker.section.controller.controlSurface
    border.color: picker.section.controller.controlBorder
  }
  contentItem: ColumnLayout {
    spacing: Design.spacing.related
    PageText {
      controller: picker.section.controller
      font.bold: true
      text: picker.key ? picker.role + " time zone" : "Change system time zone"
    }
    SettingsTextField {
      id: search
      objectName: "zoneSearch"
      controller: picker.section.controller
      Layout.fillWidth: true
      placeholderText: "Search city, country or time zone"
      Accessible.name: placeholderText
      Keys.onDownPressed: if (list.currentIndex < list.count - 1) list.incrementCurrentIndex()
      Keys.onUpPressed: if (list.currentIndex > 0) list.decrementCurrentIndex()
      onAccepted: if (commit.enabled) commit.forceActiveFocus()
    }
    ListView {
      id: list
      Layout.fillWidth: true
      Layout.fillHeight: true
      boundsBehavior: Flickable.StopAtBounds
      clip: true
      model: !picker.visible ? [] : search.text.trim()
        ? Zones.matches(picker.section.zones, picker.section.details, search.text)
        : Zones.preferredFirst(picker.section.zones, picker.preferred)
      onModelChanged: {
        currentIndex = search.text.trim() && model.length ? 0 : model.indexOf(picker.preferred[0] || picker.preferred[1])
        positionViewAtBeginning()
      }
      Controls.ScrollBar.vertical: Controls.ScrollBar {}
      PageText {
        controller: picker.section.controller
        visible: list.count === 0
        anchors.centerIn: parent
        text: "No matching time zones"
      }
      delegate: Controls.ItemDelegate {
        id: option
        required property int index
        required property string modelData
        readonly property bool selected: list.currentIndex === index
        width: list.width - 12
        padding: Design.spacing.small
        focusPolicy: Qt.NoFocus
        Accessible.name: modelData
        Accessible.role: Accessible.RadioButton
        Accessible.checked: selected
        onClicked: list.currentIndex = index
        background: Rectangle {
          radius: Design.radius.control
          color: Design.actionFill(picker.section.controller, option.selected, option.hovered, option.down, "transparent")
        }
        contentItem: RowLayout {
          ColumnLayout {
            Layout.fillWidth: true
            spacing: Design.spacing.tight
            PageText {
              controller: picker.section.controller
              text: Zones.place(option.modelData, picker.section.details[option.modelData])
              font.bold: option.selected
            }
            PageText {
              controller: picker.section.controller
              color: picker.section.controller.controlSecondaryText
              text: [option.modelData.includes("/") ? option.modelData : "",
                option.modelData === picker.section.current ? "Current" : ""].filter(Boolean).join(" · ")
              visible: !!text
            }
          }
          PageText {
            controller: picker.section.controller
            Layout.fillWidth: false
            text: picker.section.clock(option.modelData)?.time ?? ""
          }
          LucideIcon {
            Layout.preferredWidth: 16
            Layout.preferredHeight: 16
            source: picker.section.controller.icon("circle-check")
            opacity: option.selected ? 1 : 0
            color: picker.section.controller.controlActiveIcon
          }
        }
      }
    }
    PageText {
      controller: picker.section.controller
      color: picker.section.controller.controlSecondaryText
      text: picker.selected && picker.selected === picker.other ? "Already saved as " + (picker.role === "Home" ? "Away." : "Home.")
        : picker.key ? "Saving leaves the system time zone unchanged." : "Applies to all users and may require authentication."
    }
    RowLayout {
      Layout.alignment: Qt.AlignRight
      SettingsButton {
        controller: picker.section.controller
        text: "Cancel"
        onClicked: picker.close()
      }
      SettingsButton {
        id: commit
        objectName: "commitZone"
        controller: picker.section.controller
        text: picker.key ? "Save " + picker.role : "Apply time zone"
        primary: true
        description: text + ": " + picker.selected
        Keys.onReturnPressed: click()
        Keys.onEnterPressed: click()
        enabled: !!picker.selected && picker.selected !== picker.existing && picker.selected !== picker.other
          && (picker.key ? picker.section.canEdit : picker.section.canSwitch)
        onClicked: {
          const zone = picker.selected
          if (picker.key) picker.section.prefs.setValue(picker.key, zone)
          else picker.section.change(zone)
          picker.close()
        }
      }
    }
  }
}
