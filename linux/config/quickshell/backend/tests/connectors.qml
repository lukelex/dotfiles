import Quickshell
import QtQuick

// No windows, setting changes or real device actions. Run via connectors.py.
Scope {
  id: fixture
  readonly property bool rust: Quickshell.env("QS_BACKEND") === "rust"
  property bool page: true
  property int phase: 0
  property int original: 0
  readonly property int seconds: Number(Quickshell.env("QS_FIXTURE_SECONDS") || 0)
  Timer {
    id: finish
    interval: fixture.seconds * 1000
    onTriggered: {
      if (camera.directMonitorReady && agent.ready && storage.ready && !storage.error)
        console.log("MEASURED")
      Qt.quit()
    }
  }
  SystemPreferences { id: preferences }
  WebcamService { id: camera; backend: preferences.backend }
  BluetoothManager { id: agent; backend: preferences.backend; active: fixture.page }
  UsbStorageService { id: storage; backend: preferences.backend; visible: fixture.page }

  Timer {
    running: true
    repeat: true
    interval: 50
    onTriggered: {
      const backend = preferences.backend
      if (phase === 2) {
        if (agent.ready || (rust && (storage.ready || agent.channel.generation || storage.channel.generation))) return
        phase = 3
        page = true
        return
      }
      if (!camera.directMonitorReady || !agent.ready || !storage.ready || storage.busy) return
      if (rust !== backend.ready || rust === camera.directAccess.running || rust === agent.process.running) return
      if (preferences.x11 && !(rust ? preferences.watchingInput : preferences.inputEvents.running)) return
      if (!preferences.x11 && (preferences.watchingInput || preferences.inputEvents.running)) return
      if (phase === 0) {
        if (storage.devices.length !== 1) return
        if (fixture.seconds) {
          stop()
          finish.start()
          console.log("MEASURING")
          return
        }
        const volume = storage.devices[0].volumes[0]
        phase = 1
        storage.run("mount", volume.path, volume.diskSequence ?? "")
        agent.scan()
      } else if (phase === 1) {
        if (storage.result !== "fixture mounted" || !agent.scanError) return
        phase = 2
        page = false
      } else if (phase === 3 && rust) {
        original = backend.process.processId
        phase = 4
        backend.process.signal(9)
      } else if (phase === 4 && original !== backend.process.processId) {
        // Leave the pipe open: only the camera heartbeat watchdog can detect this.
        original = backend.process.processId
        phase = 5
        backend.process.signal(19)
      } else if (phase === 3 || (phase === 5 && original !== backend.process.processId)) {
        console.log("CONNECTORS_OK")
        Qt.quit()
      }
    }
  }
  Timer {
    running: true
    interval: 20000 + fixture.seconds * 1000
    onTriggered: {
      console.error("fixture timeout", phase, preferences.backend.ready, camera.directMonitorReady,
        agent.ready, agent.error, storage.ready, storage.error, preferences.watchingInput)
      if (phase === 5) preferences.backend.process.signal(9)
      Qt.quit()
    }
  }
}
