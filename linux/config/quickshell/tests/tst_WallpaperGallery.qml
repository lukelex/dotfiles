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
  height: 560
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
  SignalSpy { id: likes; target: gallery; signalName: "favorite" }
  SignalSpy { id: apply; target: gallery; signalName: "apply" }
  SignalSpy { id: zoom; target: gallery; signalName: "enlarged" }
  function init() {
    gallery.records = []
    gallery.filter = 0
    gallery.width = test.width
    gallery.favorites = []
    gallery.albums = {}
    gallery.album = ""
    gallery.density = 1
    gallery.sizes = {}
    findChild(gallery, "wallpaperOrientation").currentIndex = 0
    findChild(gallery, "wallpaperResolution").currentIndex = 0
    findChild(gallery, "wallpaperSearch").text = ""
    findChild(gallery, "wallpaperOrder").currentIndex = 0
    preview.clear()
    likes.clear()
    apply.clear()
    zoom.clear()
  }
  function test_collectionFilters() {
    const a = "file:///a.jpg", b = "file:///b.jpg", c = "file:///c.jpg"
    gallery.records = [a, b, c].map(url => ({url, modified: 0}))
    gallery.albums = {Scenery: [a, c]}
    gallery.album = "Scenery"
    compare(gallery.matches.length, 2)
    gallery.sizes = {[a]: [3840, 2160], [b]: [1200, 1200], [c]: [1080, 1920]}
    const orientation = findChild(gallery, "wallpaperOrientation")
    const resolution = findChild(gallery, "wallpaperResolution")
    orientation.currentIndex = 2
    resolution.currentIndex = 1
    compare(gallery.matches, [c])
    resolution.currentIndex = 3
    compare(gallery.matches.length, 0)
    orientation.currentIndex = 1
    compare(gallery.matches, [a])
    const tile = findChild(gallery, "wallpaperTile0")
    const medium = tile.width
    gallery.density = 2
    verify(tile.width > medium)
    gallery.albums = {}
    compare(gallery.album, "")
  }
  function test_actions() {
    gallery.records = [{url: "file:///folder/b.png", modified: 20}, {url: "file:///folder/nested/a.png", modified: 10}]
    const order = findChild(gallery, "wallpaperOrder")
    order.currentIndex = 1
    compare(gallery.displayed[0], gallery.records[1].url)
    order.currentIndex = 2
    compare(gallery.displayed[0], gallery.records[0].url)
    const tile = findChild(gallery, "wallpaperTile0")
    tryVerify(() => tile.mapToItem(gallery, 0, 0).y > 60)
    mouseClick(findChild(tile, "favorite-" + gallery.displayed[0]))
    compare(likes.count, 1)
    compare(preview.count, 0)
    tile.forceActiveFocus()
    keyClick(Qt.Key_F)
    compare(likes.count, 2)
    keyClick(Qt.Key_Right)
    verify(findChild(gallery, "wallpaperTile1").activeFocus)
    mouseDoubleClickSequence(tile)
    compare(apply.count, 1)
    compare(apply.signalArguments[0][0], gallery.displayed[0])
  }
  function test_fullscreen() {
    gallery.filter = 2
    const tile = findChild(gallery, "wallpaperTile0")
    tile.forceActiveFocus()
    keyClick(Qt.Key_Space)
    tryCompare(zoom, "count", 1)
    compare(zoom.signalArguments[0][0], true)
    gallery.visible = false
    tryCompare(zoom, "count", 2)
    gallery.visible = true
    compare(apply.count, 0)
    compare(preview.count, 0)
  }
  function test_missingFolder() {
    gallery.folderUrl = Qt.resolvedUrl("missing-wallpaper-folder")
    compare(gallery.collection.length, 0)
    gallery.folderUrl = Qt.resolvedUrl(".")
  }
  function test_previewIsExplicit() {
    gallery.filter = 2
    const tile = findChild(gallery, "wallpaperTile0")
    verify(tile)
    // The preceding fullscreen test hides the gallery. Wait for its grid
    // and controls to be laid out again before sending pointer events.
    waitForRendering(tile)
    tryVerify(() => tile.mapToItem(gallery, 0, 0).y > 50)
    compare(preview.count, 0)
    mouseClick(tile)
    compare(preview.count, 1)
    compare(preview.signalArguments[0][0], gallery.recent[0])
    compare(gallery.selected, "")
    const search = findChild(gallery, "wallpaperSearch")
    search.text = "absent"
    compare(gallery.matches.length, 0)
    search.text = "MONITOR"
    compare(gallery.matches.length, 1)
    gallery.filter = 1
    compare(gallery.matches.length, 0)
    gallery.favorites = gallery.recent
    compare(gallery.matches.length, 1)
    gallery.width = 210
    tryCompare(findChild(gallery, "wallpaperTile0"), "width", 210)
    compare(preview.count, 1)
  }
}
