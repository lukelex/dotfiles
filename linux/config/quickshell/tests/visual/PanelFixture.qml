import QtQuick

QtObject {
  id: host
  default property list<QtObject> children
  required property var controller
  required property var panel
  property bool visible: false
  property bool pinned: true
  property bool pinVisible: pinned
  property bool closing: false
  property bool promotionPending: false
  property bool reducedMotion: true
  property int hoverDelay: 0
  signal preparing(bool fresh)
  signal dismissing()
  signal focused()
  function requestOpen(pin) { preparing(!visible); visible = true }
  function requestClose() { visible = false }
  component Frame: QtObject {
    property real bodyLeft: 0
    property rect capsule: Qt.rect(0, 0, 32, 32)
    required property Item contentItem
  }
  readonly property Frame surface: Frame { contentItem: host.panel.contentItem }
}
