//@ pragma UseQApplication
import Quickshell
import QtQml

Scope {
  Connections {
    target: Quickshell

    function onReloadCompleted() {
      Quickshell.inhibitReloadPopup()
      notifications.instance?.showOsd("Reload", 0, "refresh-cw", "Quickshell Reloaded")
    }
  }

  SystemPreferences { id: systemPreferences }
  OptionalModule {
    id: notifications
    module: "NotificationService.qml"
    initialProperties: () => ({
      preferences: systemPreferences, bluetoothDevices: Qt.binding(() => bar.bluetooth?.connectedBluetoothDevices ?? []),
      historyBeingRead: Qt.binding(() => bar.notificationCenterOpen)
    })
  }
  OptionalModule {
    id: audioLoader
    module: "AudioService.qml"
    initialProperties: () => ({ backend: systemPreferences.backend })
  }
  OptionalModule {
    id: webcamLoader
    module: "WebcamService.qml"
    initialProperties: () => ({ backend: systemPreferences.backend })
  }
  OptionalModule {
    id: headsets
    module: "HeadsetService.qml"
    initialProperties: () => ({ backend: systemPreferences.backend })
  }
  OptionalModule {
    id: openEffects
    module: "OpenEffectsService.qml"
    initialProperties: () => ({ backend: systemPreferences.backend })
  }
  OptionalModule {
    id: timezone
    module: "TimezoneService.qml"
    initialProperties: () => ({ backend: systemPreferences.backend })
  }

  Bar {
    id: bar
    preferences: systemPreferences
    notificationService: notifications.item
    audioService: audioLoader.item
    webcamService: webcamLoader.item
    headsetService: headsets.item
    openEffectsService: openEffects.item
    timezoneService: timezone.item
  }
}
