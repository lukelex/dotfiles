import QtQuick
import QtTest
import ".."

TestCase {
  name: "StorageRows"
  when: windowShown
  visible: true
  StorageRows {
    id: drives
    key: "id"
    entries: []
    delegate: Item {
      id: drive
      required property var entry
      property alias volumes: rows
      StorageRows {
        id: rows
        key: "path"
        entries: drive.entry.volumes
        delegate: Item { required property var entry }
      }
    }
  }
  function test_survivingVolume() {
    drives.entries = [{ id: "disk", volumes: [{ path: "a" }, { path: "b", mounts: [] }] }]
    const original = drives.itemAt(0).volumes.itemAt(1)
    original.forceActiveFocus()
    drives.entries = [{ id: "disk", volumes: [{ path: "c" }, { path: "b", mounts: ["/media"] }] }]
    const volumes = drives.itemAt(0).volumes
    compare(volumes.count, 2)
    compare(volumes.itemAt(0), original)
    compare(original.entry.mounts[0], "/media")
    verify(original.activeFocus)
    compare(volumes.itemAt(1).entry.path, "c")
  }
}
