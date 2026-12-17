import QtQuick
import QtTest
import ".."

TestCase {
  id: testCase
  name: "OptionalModule"
  when: windowShown
  visible: true
  property int reading: 12
  PanelLoader {
    id: panel
    idleInterval: 40
    module: "data:text/plain," + encodeURIComponent("import QtQuick\nQtObject { property bool visible: true; property bool promotionPending: false }")
  }

  function test_panelLifetime() {
    compare(panel.item, null)
    panel.acquire()
    tryCompare(panel, "status", Loader.Ready)
    const first = panel.center
    first.promotionPending = true
    first.visible = false
    wait(80)
    compare(panel.center, first)
    first.promotionPending = false
    first.visible = true
    wait(80)
    compare(panel.center, first)
    first.visible = false
    tryCompare(panel, "item", null)
    panel.acquire()
    tryCompare(panel, "status", Loader.Ready)
    verify(panel.center.visible)
  }
  OptionalModule {
    id: lazy
    active: false
    module: healthy.module
    initialProperties: () => ({ reading: Qt.binding(() => testCase.reading) })
  }

  function test_reopen() {
    for (let i = 0; i < 2; ++i) {
      compare(lazy.item, null)
      lazy.active = true
      tryCompare(lazy, "status", Loader.Ready)
      compare(lazy.implicitWidth, reading)
      lazy.active = false
    }
  }

  Row {
    id: row
    spacing: 8
    OptionalModule {
      id: broken
      module: "data:text/plain," + encodeURIComponent("import Missing.OptionalPlugin\nimport QtQuick\nItem {}")
    }
    OptionalModule {
      id: healthy
      module: "data:text/plain," + encodeURIComponent("import QtQuick\nItem { required property int reading; implicitWidth: reading; implicitHeight: 16 }")
      initialProperties: () => ({ reading: Qt.binding(() => testCase.reading) })
    }
  }

  function test_failedSiblingDoesNotAffectLayoutOrUpdates() {
    tryCompare(broken, "status", Loader.Error)
    tryCompare(healthy, "status", Loader.Ready)
    compare(broken.visible, false)
    compare(row.implicitWidth, 12)
    const original = healthy.item
    reading = 24
    tryCompare(row, "implicitWidth", 24)
    compare(healthy.item, original)
  }
}
