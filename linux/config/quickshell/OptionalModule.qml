import QtQuick

// Resolve the URL at the feature boundary, so a component error stays local.
Loader {
  required property url module
  // Loader.item is a QObject; optional module interfaces are resolved at runtime.
  readonly property var instance: item
  property var initialProperties: () => ({})

  focus: true
  visible: status === Loader.Ready
  Component.onCompleted: setSource(module, initialProperties())
}
