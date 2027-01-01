pragma ComponentBehavior: Bound

import QtQuick

Item {
  id: effects
  required property var controller
  required property var service
  height: effects.controller.barFontSize
  width: effects.controller.barFontSize
  readonly property bool available: effects.service.available || effects.service.pending || effects.service.error.length > 0

  readonly property string action: service.pending ? "wait" : !service.available ? "refresh" : "toggle"
  function activate(intent) {
    if (intent !== action) return
    if (intent === "refresh") service.refresh()
    else if (intent === "toggle") service.toggle()
  }
  SettingsHint {
    controller: effects.controller
    requested: effectsHover.containsMouse && effects.service.description !== ""
    text: effects.service.description
  }
  LucideIcon {
    anchors.fill: parent
    source: effects.controller.icon(effects.service.pending ? "refresh-cw" : effects.service.error ? "info" : "sparkles")
    color: effects.service.error ? effects.controller.urgent
      : !effects.service.available || effects.service.bypass ? effects.controller.muted : effects.controller.controlActiveIcon
  }
  Rectangle {
    anchors.centerIn: parent
    width: effects.controller.barFontSize + 2
    height: 2
    rotation: -45
    color: effects.controller.muted
    visible: effects.service.available && effects.service.bypass && !effects.service.pending && !effects.service.error
  }
  PanelTrigger {
    id: effectsHover
    controller: effects.controller
    panelOpen: false
    property string intent: ""
    cursorShape: effects.service.pending ? Qt.BusyCursor : Qt.PointingHandCursor
    Accessible.role: Accessible.Button
    Accessible.name: effects.service.description
    Accessible.onPressAction: effects.activate(effects.action)
    onEntered: if (effects.action === "toggle") effects.service.refresh()
    onPressed: intent = effects.action
    onClicked: effects.activate(intent)
  }
}
