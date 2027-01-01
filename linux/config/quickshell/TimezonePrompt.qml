pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import "DesignTokens.js" as Design

Column {
  id: prompt
  required property var controller
  required property var service
  spacing: Design.spacing.related
  focus: true
  Keys.onEscapePressed: if (!service.applying) service.reject()

  function label(zone: string): string {
    const prefs = controller.preferences
    if (zone && zone === prefs.value("dateTime.homeZone", "")) return zone + " (Home)"
    if (zone && zone === prefs.value("dateTime.awayZone", "")) return zone + " (Away)"
    return zone
  }

  component Label: Text {
    font.family: prompt.controller.fontFamily
    font.pixelSize: Design.typography.body
    color: prompt.controller.controlSecondaryText
    wrapMode: Text.Wrap
    textFormat: Text.PlainText
  }

  component Decision: SettingsButton {
    property bool apply: false
    property var target: null
    controller: prompt.controller
    enabled: !prompt.service.applying && (!apply || !prompt.service.checking)
    onPressed: target = [prompt.service.currentZone, prompt.service.suggestedZone]
    onCanceled: target = null
    onClicked: {
      const service = prompt.service
      const original = target
      target = null
      if (original && (original[0] !== service.currentZone || original[1] !== service.suggestedZone)) return
      if (apply) service.accept()
      else service.reject()
    }
  }

  RowLayout {
    width: parent.width
    Label {
      Layout.fillWidth: true
      text: "Change system timezone?"
      font.pixelSize: Design.typography.heading
      font.bold: true
      color: prompt.controller.controlPrimaryText
    }
    Decision {
      iconName: "x"
      description: "Keep current timezone and dismiss until next Monday"
      implicitWidth: Design.panel.headerHeight
      implicitHeight: implicitWidth
    }
  }
  GridLayout {
    width: parent.width
    columns: 2
    columnSpacing: Design.spacing.related
    Label { text: "Current" }
    Label {
      Layout.fillWidth: true
      text: prompt.label(prompt.service.currentZone)
      color: prompt.controller.controlPrimaryText
    }
    Label { text: "Suggested" }
    Label {
      objectName: "suggested"
      Layout.fillWidth: true
      text: prompt.label(prompt.service.suggestedZone)
      color: prompt.controller.controlPrimaryText
      font.bold: true
    }
  }
  Label {
    width: parent.width
    text: "Based on your public IP. A VPN or proxy can change the detected location."
  }
  Label {
    width: parent.width
    visible: !!text
    text: prompt.service.error || ""
    color: prompt.controller.controlWarningText
  }
  Flow {
    width: parent.width
    spacing: Design.spacing.small
    Decision {
      objectName: "keep"
      text: "Keep current"
    }
    Decision {
      objectName: "change"
      apply: true
      primary: true
      text: prompt.service.applying ? "Updating…" : prompt.service.checking ? "Checking…" : "Change timezone"
      description: "Change system timezone to " + prompt.service.suggestedZone
    }
  }
  Label {
    width: parent.width
    font.pixelSize: Design.typography.caption
    text: "Keeping the current zone hides this suggestion until next Monday."
  }
}
