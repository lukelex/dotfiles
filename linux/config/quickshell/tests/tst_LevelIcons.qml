import QtQuick
import QtTest
import ".."
import "../LevelIcons.js" as Icons

TestCase {
  name: "LevelIcons"
  when: windowShown
  visible: true
  width: 32
  height: 32

  Rectangle {
    id: tile
    color: "black"
    width: 18
    height: width
    LucideIcon {
      id: icon
      anchors.fill: parent
      color: "white"
      source: Qt.resolvedUrl("../../lucide/svg/wifi.svg")
    }
  }

  function test_wifi() {
    const service = { wifiEnabled: true, wifiHardwareEnabled: true, wifiConnected: false, wifiStrength: 1 }
    compare(Icons.wifiStatus(service), "wifi-zero")
    service.wifiConnecting = true
    compare(Icons.wifiStatus(service), "wifi-connecting")
    service.wifiHardwareEnabled = false
    compare(Icons.wifiStatus(service), "wifi-off")
    service.wifiHardwareEnabled = true
    service.wifiConnecting = false
    service.wifiConnected = true
    for (const [value, name] of [[NaN, "wifi-zero"], [0, "wifi-zero"], [0.24, "wifi-weak"],
        [0.25, "wifi-fair"], [0.5, "wifi-good"], [0.75, "wifi"], [1, "wifi"]]) {
      service.wifiStrength = value
      compare(Icons.wifiStatus(service), name)
    }
  }

  function test_volume() {
    for (const [value, waves] of [[0, 0], [1, 1], [33, 1], [34, 2], [66, 2], [67, 3], [100, 3], [150, 3]]) {
      compare(Icons.volume(value, false), "volume-level-" + waves)
      compare(Icons.volume(value, true), "volume-x")
    }
    compare(Icons.volume(NaN, false), "volume")
  }

  // Check that SVG opacity survives the same tinting used on the bar.
  function test_rendering() {
    for (const size of [16, 18]) {
      tile.width = size
      for (const names of [["wifi-weak", "wifi-fair", "wifi-good", "wifi"],
          ["volume-level-0", "volume-level-1", "volume-level-2", "volume-level-3"]]) {
        let previous = 0
        for (const name of names) {
          icon.source = Qt.resolvedUrl("../../lucide/svg/" + name + ".svg")
          waitForRendering(tile)
          const image = grabImage(tile)
          let brightness = 0
          for (let y = 0; y < size; y++)
            for (let x = 0; x < size; x++)
              brightness += image.red(x, y)
          verify(brightness > previous, name + " at " + size + "px")
          previous = brightness
        }
      }
    }
  }
}
