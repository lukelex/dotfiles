pragma ComponentBehavior: Bound

import Quickshell
import QtQuick
import QtQuick.Layouts
import QtQuick.Controls.Basic as Controls
import "DesignTokens.js" as Design

ColumnLayout {
  id: notifications
  required property var settingsWindow
  signal chooseSound()
  component Label: Text {
    color: notifications.settingsWindow.controller.controlPrimaryText
    font.family: notifications.settingsWindow.controller.fontFamily
    font.pixelSize: 12
    font.underline: activeFocus
    textFormat: Text.PlainText
    wrapMode: Text.Wrap
  }

  component Hint: SettingsHint {
    controller: notifications.settingsWindow.controller
  }

  component Toggle: SettingsToggle {
    controller: notifications.settingsWindow.controller
    reduceMotion: notifications.settingsWindow.service?.reduceMotion ?? true
  }

  component SoundButton: SettingsButton {
    controller: notifications.settingsWindow.controller
  }

  component Choice: SettingsChoice {
    id: choice
    controller: notifications.settingsWindow.controller
    property var selectedValue
    signal chosen(var value)
    textRole: "label"
    valueRole: "value"
    currentIndex: model.findIndex(entry => entry.value === selectedValue)
    onActivated: chosen(currentValue)
  }

  component ScheduleTime: SettingsTextField {
    id: timeInput
    controller: notifications.settingsWindow.controller
    required property int minutesValue
    signal edited(int minutes)
    text: notifications.settingsWindow.service.formatScheduleTime(minutesValue)
    implicitWidth: 76
    implicitHeight: 36
    horizontalAlignment: TextInput.AlignHCenter
    font.family: notifications.settingsWindow.controller.fontFamily
    font.pixelSize: 12
    color: notifications.settingsWindow.controller.controlPrimaryText
    selectByMouse: true
    // Permit intermediate values (e.g. "1" or "19:") while typing; the
    // complete value is still checked before it is committed.
    validator: RegularExpressionValidator { regularExpression: /([01]?[0-9]|2[0-3])?:?[0-5]?[0-9]?/ }
    onEditingFinished: {
      if (/^([01][0-9]|2[0-3]):[0-5][0-9]$/.test(text)) {
        const parts = text.split(":")
        edited(Number(parts[0]) * 60 + Number(parts[1]))
      }
      text = Qt.binding(() => notifications.settingsWindow.service.formatScheduleTime(timeInput.minutesValue))
    }
    onActiveFocusChanged: {
      if (!activeFocus && !acceptableInput)
        text = Qt.binding(() => notifications.settingsWindow.service.formatScheduleTime(timeInput.minutesValue))
    }
  }

  function monitorChoices() {
    const entries = [{ label: "All monitors", value: "all" }, { label: "Focused monitor", value: "focused" }]
    for (const screen of Quickshell.screens)
      entries.push({ label: screen.name, value: screen.name })
    const saved = notifications.settingsWindow.service.popupMonitor
    if (!entries.some(entry => entry.value === saved))
      entries.push({ label: saved + " (disconnected)", value: saved })
    return entries
  }

  function applicationIcon(application) {
    const systemIcons = {
      "bluetooth connections": "bluetooth",
      "usb connections": "usb",
      "power connection": "battery-charging",
      "system": "settings"
    }
    if (Object.prototype.hasOwnProperty.call(systemIcons, application.key))
      return { kind: "lucide", source: systemIcons[application.key] }
    return notifications.settingsWindow.service.iconFor({ appName: application.appName })
  }

  component SettingsSubsection: SettingsSection {
    controller: notifications.settingsWindow.controller
  }

  component GeneralOptions: ColumnLayout {
    id: notificationOptions
    required property var scrollView
    property bool quietHoursExpanded: false
    property bool soundExpanded: false
    property bool presentationExpanded: false
    property bool privacyExpanded: false
    Connections {
      target: notifications.settingsWindow
      function onRevealField(key) {
        const card = ({ quietHours: quietCard, sound: soundCard, presentation: popupCard, privacy: privacyCard })[key]
        if (!card) return
        notificationOptions[key + "Expanded"] = true
        notificationOptions.scrollView.restoreHeaderOffset(card.y)
      }
    }
    function toggleDetails(key) {
      const offset = scrollView.contentY - scrollView.originY
      notificationOptions[key] = !notificationOptions[key]
      scrollView.restoreHeaderOffset(offset)
    }
    spacing: 16
    SettingsSubsection {
      Layout.fillWidth: true
      title: "Notification delivery"
      iconName: "bell"
    Toggle {
      Layout.fillWidth: true
      text: "Do Not Disturb"
      showHint: false
      iconName: "bell-off"
      description: "Pauses popups and sounds, except allowed critical alerts. Notifications from enabled apps are still saved in history."
      checked: notifications.settingsWindow.service.doNotDisturb
      onClicked: notifications.settingsWindow.service.setDoNotDisturb(!notifications.settingsWindow.service.doNotDisturb)
    }
    Rectangle { Layout.fillWidth: true; implicitHeight: 1; color: notifications.settingsWindow.controller.controlSurfaceBorder }
    Toggle {
      Layout.fillWidth: true
      text: "Notification sounds"
      showHint: false
      iconName: checked ? "volume-2" : "volume-x"
      description: "Controls sound for all apps without changing popups or history. Per-app sound preferences are preserved while muted."
      checked: !notifications.settingsWindow.service.notificationSoundsMuted
      onClicked: notifications.settingsWindow.service.setNotificationSoundsMuted(!notifications.settingsWindow.service.notificationSoundsMuted)
    }
    }
    SettingsSubsection {
      id: quietCard
      Layout.fillWidth: true
      iconName: "clock"
      title: "Quiet hours"
      summary: notifications.settingsWindow.service.dndScheduleEnabled ? repeatDays.displayText + " · "
        + notifications.settingsWindow.service.formatScheduleTime(notifications.settingsWindow.service.dndStartMinutes) + "–"
        + notifications.settingsWindow.service.formatScheduleTime(notifications.settingsWindow.service.dndEndMinutes) : "Off"
      description: "Schedule Do Not Disturb and choose whether critical alerts can interrupt it."
      collapsible: true
      expanded: notificationOptions.quietHoursExpanded
      onToggled: notificationOptions.toggleDetails("quietHoursExpanded")
    Toggle {
      Layout.fillWidth: true
      text: "Schedule Do Not Disturb"
      iconName: "clock"
      description: "Quiet hours use local time. Manual DND changes last until the next scheduled boundary. Disabling the schedule leaves the current DND state unchanged."
      checked: notifications.settingsWindow.service.dndScheduleEnabled
      onClicked: notifications.settingsWindow.service.setDndSchedule(!notifications.settingsWindow.service.dndScheduleEnabled, notifications.settingsWindow.service.dndStartMinutes,
        notifications.settingsWindow.service.dndEndMinutes, notifications.settingsWindow.service.dndScheduleDays)
    }
    SettingsGrid {
      visible: notifications.settingsWindow.service.dndScheduleEnabled
      Layout.fillWidth: true
      columnSpacing: 12
      rowSpacing: 12
      Label { text: "Quiet hours" }
      RowLayout {
        Layout.alignment: Qt.AlignRight
        spacing: 8
        ScheduleTime {
          minutesValue: notifications.settingsWindow.service.dndStartMinutes
          Accessible.name: "Quiet hours start (24-hour local time)"
          onEdited: minutes => notifications.settingsWindow.service.setDndSchedule(true, minutes,
            notifications.settingsWindow.service.dndEndMinutes, notifications.settingsWindow.service.dndScheduleDays)
        }
        Label { text: "–" }
        ScheduleTime {
          minutesValue: notifications.settingsWindow.service.dndEndMinutes
          Accessible.name: "Quiet hours end (24-hour local time)"
          onEdited: minutes => notifications.settingsWindow.service.setDndSchedule(true, notifications.settingsWindow.service.dndStartMinutes,
            minutes, notifications.settingsWindow.service.dndScheduleDays)
        }
      }
      Label { text: "Repeat" }
      Choice {
        id: repeatDays
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        model: [
          { label: "Every day", value: 127 },
          { label: "Weekdays", value: 31 },
          { label: "Weekends", value: 96 }
        ]
        selectedValue: notifications.settingsWindow.service.dndScheduleDays
        Accessible.name: "Quiet hours repeat on these start days"
        onChosen: value => notifications.settingsWindow.service.setDndSchedule(true, notifications.settingsWindow.service.dndStartMinutes,
          notifications.settingsWindow.service.dndEndMinutes, value)
      }
    }
    Label {
      Layout.fillWidth: true
      visible: text !== ""
      text: notifications.settingsWindow.service.dndScheduleError || notifications.settingsWindow.service.dndScheduleStatus
      color: notifications.settingsWindow.service.dndScheduleError ? notifications.settingsWindow.controller.controlWarningText : notifications.settingsWindow.controller.controlSecondaryText
    }
    Toggle {
      Layout.fillWidth: true
      text: "Allow critical alerts during DND"
      iconName: "bell"
      description: "Allows critical popups and sounds through manual or scheduled DND. App blocking, sound mute, sender silence and popup privacy still apply. Earlier suppressed alerts do not replay."
      checked: notifications.settingsWindow.service.allowCriticalDuringDnd
      onClicked: notifications.settingsWindow.service.setAllowCriticalDuringDnd(!notifications.settingsWindow.service.allowCriticalDuringDnd)
    }
    }
    SettingsSubsection {
      id: soundCard
      Layout.fillWidth: true
      iconName: "volume-2"
      title: "Notification sound"
      summary: notifications.settingsWindow.service.notificationSoundsMuted ? "Muted" : notifications.settingsWindow.service.notificationSoundName
      description: "Choose, preview or reset the notification sound. Current sound: " + notifications.settingsWindow.service.notificationSoundName
      collapsible: true
      expanded: notificationOptions.soundExpanded
      onToggled: {
        notificationOptions.toggleDetails("soundExpanded")
        if (!notificationOptions.soundExpanded) notifications.settingsWindow.service?.stopSoundPreview()
      }
    RowLayout {
      Layout.fillWidth: true
      spacing: 8
      Label {
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        text: notifications.settingsWindow.service.notificationSoundName
        activeFocusOnTab: true
        maximumLineCount: 1
        elide: Text.ElideMiddle
        Accessible.name: "Notification sound: " + text
        HoverHandler { id: soundNameHover }
        Hint {
          text: notifications.settingsWindow.service.notificationSoundPath
          requested: soundNameHover.hovered || soundNameHover.parent.activeFocus
        }
      }
      SoundButton {
        iconName: "search"
        text: "Choose file…"
        description: "Choose a notification sound from this computer"
        showHint: false
        onClicked: notifications.chooseSound()
      }
      SoundButton {
        iconName: notifications.settingsWindow.service.soundPreviewPlaying ? "x" : "play"
        description: notifications.settingsWindow.service.soundPreviewPlaying ? "Stop preview" : "Preview sound (up to 10 seconds, even when muted)"
        onClicked: notifications.settingsWindow.service.soundPreviewPlaying
          ? notifications.settingsWindow.service?.stopSoundPreview() : notifications.settingsWindow.service.previewNotificationSound()
      }
      SoundButton {
        iconName: "refresh-cw"
        description: "Reset to the default ICQ sound"
        enabled: notifications.settingsWindow.service.customNotificationSoundPath !== ""
        onClicked: notifications.settingsWindow.service.setNotificationSoundFile("")
      }
    }
    Label {
      Layout.fillWidth: true
      visible: text !== ""
      text: notifications.settingsWindow.service.soundSelectionError
      color: notifications.settingsWindow.controller.controlWarningText
    }
    }
    SettingsSubsection {
      id: popupCard
      Layout.fillWidth: true
      iconName: "settings"
      title: "Popups"
      summary: popupPosition.displayText + " · " + popupDuration.displayText
      description: "Choose where popups appear, how long they stay and whether notifications animate."
      collapsible: true
      expanded: notificationOptions.presentationExpanded
      onToggled: notificationOptions.toggleDetails("presentationExpanded")
      Rectangle {
        Layout.fillWidth: true
        implicitHeight: 118
        color: notifications.settingsWindow.controller.controlBackground
        radius: Design.radius.control
        Accessible.name: "Example popup: " + popupPosition.displayText
        Rectangle {
          width: Math.min(225, parent.width - 28)
          height: sampleText.implicitHeight + 16
          x: notifications.settingsWindow.service.popupCorner.endsWith("right") ? parent.width - width - 8 : 8
          y: notifications.settingsWindow.service.popupCorner.startsWith("bottom") ? parent.height - height - 8 : 8
          radius: Design.radius.control
          color: notifications.settingsWindow.controller.controlSurface
          Label {
            id: sampleText
            anchors.centerIn: parent
            width: parent.width - 16
            text: "Calendar · Sample\n" + (notifications.settingsWindow.service.popupPreviews ? "Meeting in 10 minutes" : "New notification")
          }
        }
      }
    SettingsGrid {
      Layout.fillWidth: true
      columnSpacing: 12
      rowSpacing: 12
      Label { text: "Popup monitor" }
      Choice {
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        model: notifications.monitorChoices()
        selectedValue: notifications.settingsWindow.service.popupMonitor
        Accessible.name: "Popup monitor"
        onChosen: value => notifications.settingsWindow.service.setPopupMonitor(value)
      }
      Label { text: "Popup corner" }
      Choice {
        id: popupPosition
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        model: [
          { label: "Top right", value: "top-right" },
          { label: "Top left", value: "top-left" },
          { label: "Bottom right", value: "bottom-right" },
          { label: "Bottom left", value: "bottom-left" }
        ]
        selectedValue: notifications.settingsWindow.service.popupCorner
        Accessible.name: "Popup corner"
        onChosen: value => notifications.settingsWindow.service.setPopupCorner(value)
      }
      Label {
        text: "Popup duration"
        activeFocusOnTab: true
        HoverHandler { id: durationHover }
        Hint {
          text: "Default lifetime for new notifications. Explicit app timeouts and critical alerts keep their own lifetime. Hover pauses expiry; history remains after expiry."
          requested: durationHover.hovered || durationHover.parent.activeFocus
        }
      }
      Choice {
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        id: popupDuration
        model: [
          { label: "5 seconds", value: 5 },
          { label: "10 seconds", value: 10 },
          { label: "20 seconds (default)", value: 20 },
          { label: "30 seconds", value: 30 },
          { label: "1 minute", value: 60 },
          { label: "Until dismissed", value: 0 }
        ]
        selectedValue: notifications.settingsWindow.service.popupDurationSeconds
        Accessible.name: "Default popup duration"
        Accessible.description: "Applies to new notifications using the default timeout."
        onChosen: value => notifications.settingsWindow.service.setPopupDurationSeconds(value)
      }
    }
    Toggle {
      Layout.fillWidth: true
      text: "Reduce notification motion"
      iconName: "bell"
      checked: notifications.settingsWindow.service.reduceMotion
      description: "Skip popup slides, notification history animations and settings switch motion."
      onClicked: notifications.settingsWindow.service.setReduceMotion(!notifications.settingsWindow.service.reduceMotion)
    }
    }
    SettingsSubsection {
      id: privacyCard
      Layout.fillWidth: true
      iconName: "lock"
      title: "Privacy & history"
      summary: retention.displayText
      description: "Control message previews, lock-screen visibility and how long notification history is kept."
      collapsible: true
      expanded: notificationOptions.privacyExpanded
      onToggled: notificationOptions.toggleDetails("privacyExpanded")
    Toggle {
      Layout.fillWidth: true
      text: "Popup message previews"
      iconName: "lock"
      checked: notifications.settingsWindow.service.popupPreviews
      description: "When off, popups show the app name and New notification, hiding message text, images and action labels. Full content remains in history."
      onClicked: notifications.settingsWindow.service.setPopupPreviews(!notifications.settingsWindow.service.popupPreviews)
    }
    SettingsGrid {
      Layout.fillWidth: true
      columnSpacing: 12
      rowSpacing: 12
      Label {
        text: "Lock screen"
        activeFocusOnTab: true
        HoverHandler { id: lockPrivacyHover }
        Hint {
          text: "Controls the lock-screen notification panel. Message bodies are always hidden; choose whether titles or app names are shown."
          requested: lockPrivacyHover.hovered || lockPrivacyHover.parent.activeFocus
        }
      }
      Choice {
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        model: [
          { label: "Show titles", value: "show" },
          { label: "App names only", value: "redact" },
          { label: "Hide notifications", value: "hide" }
        ]
        selectedValue: notifications.settingsWindow.service.lockScreenPrivacy
        Accessible.name: "Lock-screen notification privacy"
        onChosen: value => notifications.settingsWindow.service.setLockScreenPrivacy(value)
      }
      Label {
        text: "Keep history"
        activeFocusOnTab: true
        HoverHandler { id: retentionHover }
        Hint {
          text: "Removes older inactive notifications, up to the existing 100-entry limit. Live notifications are kept; cleanup pauses while history is open. App preferences are kept."
          requested: retentionHover.hovered || retentionHover.parent.activeFocus
        }
      }
      Choice {
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        id: retention
        model: [
          { label: "No age limit", value: 0 },
          { label: "1 day", value: 1 },
          { label: "7 days", value: 7 },
          { label: "30 days", value: 30 }
        ]
        selectedValue: notifications.settingsWindow.service.historyRetentionDays
        Accessible.name: "Keep notification history"
        Accessible.description: "Removes older inactive history. Up to 100 entries are kept, regardless of age limit."
        onChosen: value => notifications.settingsWindow.service.setHistoryRetentionDays(value)
      }
    }
    }
  }

  readonly property alias viewport: applicationList
  spacing: 12
  Label {
    text: "Notifications"
    font.pixelSize: Design.settings.title
    font.bold: true
    Accessible.description: "Apps appear here after sending a notification and stay listed after their history is cleared."
  }
  ListView {
    id: applicationList
    readonly property var appHeader: headerItem
    function focusRow(row) { row?.focusNotifications() }
    property string query: ""
    property bool alphabetical: false
    // Freeze the explicit sort so newly discovered apps append instead of
    // moving a different toggle under the pointer.
    property var sortOrder: new Map()
    onAlphabeticalChanged: sortOrder = new Map(alphabetical ? notifications.settingsWindow.service.applications.slice()
      .sort((a, b) => a.appName.localeCompare(b.appName)).map((app, index) => [app.key, index]) : [])
    readonly property var entries: {
      const needle = query.trim().toLowerCase()
      const list = notifications.settingsWindow.service.applications.filter(app => app.appName.toLowerCase().includes(needle))
      return alphabetical ? list.sort((a, b) => (sortOrder.get(a.key) ?? sortOrder.size)
        - (sortOrder.get(b.key) ?? sortOrder.size)) : list
    }
    function restoreHeaderOffset(offset) {
      restoreHeader.offset = offset
      restoreHeader.restart()
    }
    Timer {
      id: restoreHeader
      property real offset: 0
      interval: 16
      onTriggered: {
        if (applicationList.moving) return
        applicationList.forceLayout()
        applicationList.contentY = applicationList.originY + offset
        applicationList.returnToBounds()
      }
    }
    Component.onCompleted: restoreHeaderOffset(0)
    Connections {
      target: notifications.settingsWindow
      function onVisibleChanged() { if (notifications.settingsWindow.visible) applicationList.restoreHeaderOffset(0) }
      function onRevealField(key) {
        if (!key.startsWith("app:")) return
        applicationList.appHeader.clearFilter()
        const index = applicationList.entries.findIndex(app => app.key === key.slice(4))
        if (index < 0) return
        applicationList.forceLayout()
        applicationList.positionViewAtIndex(index, ListView.Center)
        applicationList.focusRow(applicationList.itemAtIndex(index))
      }
    }
    onVisibleChanged: {
      if (visible) restoreHeaderOffset(0)
    }
    Layout.fillWidth: true
    Layout.fillHeight: true
    clip: true
    spacing: 0
    boundsBehavior: Flickable.StopAtBounds
    model: entries.length
    Controls.ScrollBar.vertical: Controls.ScrollBar {}

    // One subsection surface spans the header, virtualized app rows and footer.
    Rectangle {
      parent: applicationList.contentItem
      z: -1
      y: applicationList.appHeader ? applicationList.appHeader.y + applicationList.appHeader.applicationsY : 0
      width: applicationList.width
      height: applicationList.appHeader ? Math.max(0, applicationList.contentHeight - applicationList.appHeader.applicationsY) : 0
      radius: 18
      color: notifications.settingsWindow.controller.controlSurface
      border.color: notifications.settingsWindow.controller.controlSurfaceBorder
    }

    header: ColumnLayout {
      readonly property real applicationsY: applicationsHeading.y
      function clearFilter() { appSearch.clear() }
      width: applicationList.width
      spacing: 16
      GeneralOptions {
        Layout.fillWidth: true
        scrollView: applicationList
      }
      SettingsSubsection {
        id: applicationsHeading
        Layout.fillWidth: true
        framed: false
        title: "Applications"
        iconName: "box"
        SettingsTextField {
          id: appSearch
          Layout.fillWidth: true
          controller: notifications.settingsWindow.controller
          placeholderText: "Filter applications"
          Accessible.name: placeholderText
          onTextChanged: applicationList.query = text
        }
        Toggle {
          Layout.fillWidth: true
          text: "Sort alphabetically"
          checked: applicationList.alphabetical
          onClicked: applicationList.alphabetical = !applicationList.alphabetical
        }
      }
    }

    delegate: Item {
      id: applicationRow
      function focusNotifications() { appNotifications.forceActiveFocus(Qt.ShortcutFocusReason) }
      required property int index
      readonly property var application: applicationList.entries[index] ?? { key: "", appName: "", enabled: false, sound: false }
      readonly property var appIcon: notifications.applicationIcon(application)
      width: applicationList.width
      height: rowContent.implicitHeight + 28
      Rectangle {
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.leftMargin: 14
        anchors.rightMargin: 14
        height: 1
        color: notifications.settingsWindow.controller.controlSurfaceBorder
      }

      RowLayout {
        id: rowContent
        anchors.fill: parent
        anchors.margins: 14
        spacing: 12

        Item {
          Layout.preferredWidth: 24
          Layout.preferredHeight: 24
          LucideIcon {
            anchors.fill: parent
            visible: applicationRow.appIcon.kind === "lucide"
            source: visible ? notifications.settingsWindow.controller.icon(applicationRow.appIcon.source) : ""
            color: notifications.settingsWindow.controller.controlSecondaryText
          }
          Image {
            anchors.fill: parent
            visible: applicationRow.appIcon.kind === "image"
            source: visible ? applicationRow.appIcon.source : ""
            fillMode: Image.PreserveAspectFit
            sourceSize: Qt.size(48, 48)
          }
        }

        Label {
          Layout.fillWidth: true
          Layout.minimumWidth: 0
          text: applicationRow.application.appName
          font.bold: true
        }

        RowLayout {
          spacing: 12
          Toggle {
            id: appNotifications
            Layout.preferredWidth: 72
            iconName: checked ? "bell" : "bell-off"
            description: (checked ? "Notifications on. " : "Notifications off. ")
              + "Turning this off blocks new popups, sounds and history entries from this app. Existing history is kept."
            Accessible.name: applicationRow.application.appName + " notifications"
            checked: applicationRow.application.enabled
            onClicked: notifications.settingsWindow.service.setApplicationPreference(applicationRow.application.key, "enabled", !applicationRow.application.enabled)
          }
          Toggle {
            Layout.preferredWidth: 72
            iconName: checked ? "volume-2" : "volume-x"
            description: (checked ? "Sound on for this app. " : "Sound off for this app. ")
              + "Global sound mute, Do Not Disturb and the sender’s silent-notification preference still apply."
            Accessible.name: applicationRow.application.appName + " notification sound"
            enabled: applicationRow.application.enabled
            checked: applicationRow.application.sound
            onClicked: notifications.settingsWindow.service.setApplicationPreference(applicationRow.application.key, "sound", !applicationRow.application.sound)
          }
        }
      }
    }

    footer: Label {
      width: applicationList.width
      height: applicationList.count === 0 ? implicitHeight + 28 : 14
      topPadding: 12
      leftPadding: 14
      rightPadding: 14
      horizontalAlignment: Text.AlignHCenter
      color: notifications.settingsWindow.controller.controlSecondaryText
      text: applicationList.count ? "" : applicationList.query.trim() ? "No matching applications."
        : "Apps appear here after sending their first notification."
    }
  }
}
