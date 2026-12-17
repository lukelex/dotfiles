import QtQuick

// Local modules load synchronously on the triggering event. Keep a closed
// panel warm across hover reversals, then release its windows and controls.
OptionalModule {
  id: loader
  property bool available: true
  property bool requested: false
  property int idleInterval: 15000
  // Compile on the QML worker, without allocating a panel for every screen.
  readonly property Component compiled: available ? Qt.createComponent(module, Component.Asynchronous) : null
  property var center: item
  signal releasing(var center)
  active: available && requested

  function acquire() {
    requested = true
  }

  Timer {
    interval: loader.idleInterval
    running: loader.requested && !loader.center?.visible && !loader.center?.promotionPending
    onTriggered: {
      if (loader.item) loader.releasing(loader.item)
      loader.requested = false
    }
  }
}
