import QtQuick
import QtTest
import ".."
import "../DesignTokens.js" as Design

TestCase {
  id: test
  name: "WallpaperGallery"
  when: windowShown
  visible: true
  width: 430
  height: 200
  WallpaperGallery {
    id: gallery
    width: test.width
    controller: Object.assign({}, Design.palette(true), {
      fontFamily: "Sans",
      icon: name => Qt.resolvedUrl("../../lucide/svg/" + name + ".svg")
    })
    folderUrl: Qt.resolvedUrl(".")
    recent: [Qt.resolvedUrl("../../lucide/svg/monitor.svg").toString()]
    selected: ""
  }
  SignalSpy { id: preview; target: gallery; signalName: "preview" }
  function test_previewIsExplicit() {
    tryVerify(() => gallery.headerItem.width > 130)
    compare(preview.count, 0)
    mouseClick(gallery.headerItem, 100, 35)
    compare(preview.count, 1)
    compare(preview.signalArguments[0][0], gallery.recent[0])
    compare(gallery.selected, "")
  }
}
