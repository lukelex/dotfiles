pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts

DesktopPage {
  id: page
  helper: "date_time"
  requestOptions: ({ zoneDetails: true })
  timeoutSeconds: 65
  property string revealKey: ""
  property string requestedZone: ""
  property string failedZone: ""
  onErrorChanged: {
    if (error && requestedZone) {
      failedZone = requestedZone
      requestedZone = ""
    }
  }
  onSnapshotChanged: {
    if (!snapshot) return
    failedZone = requestedZone && snapshot.zone !== requestedZone ? requestedZone : ""
    if (requestedZone && !failedZone)
      controller.timezoneService?.observeZone(snapshot.zone)
    requestedZone = ""
  }
  Connections {
    target: page.settingsWindow
    function onRevealField(key) { page.revealKey = key }
  }
  TimeZoneSettings {
    hostPage: page
    controller: page.controller
    Layout.fillWidth: true
    visible: !!page.snapshot
  }
  SettingsSection {
    id: timeCard
    controller: page.controller
    Layout.fillWidth: true
    title: "Automatic time"
    iconName: "clock"
    SettingsToggle {
      controller: page.controller
      Layout.fillWidth: true
      text: "Use network time"
      enabled: !!page.snapshot?.canNtp
      checked: !!page.snapshot?.ntp
      onClicked: page.run("ntp", { value: !page.snapshot.ntp }, timeCard)
    }
    PageText {
      controller: page.controller
      visible: !!page.snapshot
      text: !page.snapshot?.canNtp ? "No network time service available."
        : page.snapshot.synced ? "Clock synchronized" : "Clock not synchronized"
    }
  }
  SettingsSection {
    id: localeCard
    controller: page.controller
    Layout.fillWidth: true
    visible: !!page.snapshot
    title: "System locale"
    iconName: "globe"
    PageText { controller: page.controller; text: "Current: " + (page.snapshot?.locale || "Not set") }
    SettingsTextField {
      id: filter
      Layout.fillWidth: true
      controller: page.controller
      placeholderText: "Filter system locales"
      Accessible.name: placeholderText
    }
    SettingsChoice {
      id: options
      Layout.fillWidth: true
      controller: page.controller
      Accessible.name: "System locale"
      model: (page.snapshot?.locales ?? []).filter(name => name.toLowerCase().includes(filter.text.trim().toLowerCase()))
      currentIndex: model.indexOf(page.snapshot?.locale)
      displayText: currentIndex >= 0 ? currentText : count ? "Select…" : "No matches"
    }
    PageText {
      controller: page.controller
      text: "Language and formats change at next login for all users."
    }
    SettingsButton {
      controller: page.controller
      text: "Apply system locale"
      enabled: !!options.currentText && options.currentText !== page.snapshot?.locale
      onClicked: page.run("locale", { value: options.currentText }, localeCard)
    }
  }
}
