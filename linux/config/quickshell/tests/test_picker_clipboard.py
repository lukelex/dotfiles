from pathlib import Path
import subprocess as sp
import sys
import tempfile
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "scripts"))
from clipboard_history import History, TEXT, URI, MIB
import clipboard_service as service


class Clipboard(unittest.TestCase):
  def setUp(self):
    temp = tempfile.TemporaryDirectory()
    self.addCleanup(temp.cleanup)
    self.home = Path(temp.name)
    self.history = History(self.home / "dotfiles/clipboard")
    self.addCleanup(self.history.db.close)

  def test_exact_text_persists_after_reordering(self):
    data = "it's $HOME\n你好\xa0--hello\n".encode()
    self.history.put(TEXT, data)
    key = self.history.rows()[0]["key"]
    self.history.put(TEXT, b"other")
    other = History(self.history.root)
    self.addCleanup(other.db.close)
    self.assertEqual(other.payload(key), (TEXT, data))
    other.put(TEXT, data)
    self.assertEqual([r["key"] == key for r in self.history.rows()], [True, False])
    other.change("delete", key)
    with self.assertRaises(ValueError):
      self.history.payload(key)

  def test_budget_pins_and_cleanup(self):
    store = self.history
    store.configure(3, 1)
    store.put(TEXT, b"a" * 700000)
    key = store.rows()[0]["key"]
    store.change("pin", key)
    store.put(TEXT, b"b" * 700000)
    self.assertEqual(store.status()["count"], 1)
    for text in [b"1", b"2", b"3"]:
      store.put(TEXT, text)
    self.assertEqual([r["name"] for r in store.rows()[1:]], ["3", "2"])
    store.configure(1, 1)
    self.assertTrue(store.status()["full"])
    self.assertEqual(store.rows()[0]["key"], key)
    store.change("unpin", key)
    store.put(TEXT, b"4")
    self.assertEqual(store.rows()[0]["name"], "4")
    store.change("clear", None)
    self.assertEqual(store.db.execute("SELECT count(*) FROM payloads").fetchone(), (0,))

  @patch("clipboard_history.thumbnail")
  def test_thumbnail_reuse_and_cleanup(self, thumbnail):
    def write(mime, data, path):
      return path.write_bytes(b"png")
    thumbnail.side_effect = write
    for _ in range(2):
      self.history.put("image/png", b"\x89PNG\0\xff")
    thumbnail.assert_called_once()
    row, = self.history.rows()
    path = self.history.root / (row["key"] + ".png")
    self.assertEqual(row["thumbnail"], path.as_uri())
    self.assertEqual(self.history.payload(row["key"]), ("image/png", b"\x89PNG\0\xff"))
    self.history.change("clear", None)
    self.assertFalse(path.exists())

  @patch("clipboard_service.read")
  def test_capture_rejects_sensitive_offers_and_prefers_files(self, read):
    for wayland in (False, True):
      read.side_effect = [b"UTF8_STRING\nx-kde-passwordManagerHint\n"]
      self.assertIsNone(service.capture(wayland, MIB))
      read.side_effect = [b"UTF8_STRING\ntext/plain\ntext/uri-list\n", b"file:///example"]
      self.assertEqual(service.capture(wayland, MIB), (URI, b"file:///example"))
      self.assertEqual(read.call_args.args[0][-1], URI)

  @patch("subprocess.run")
  def test_copy_file_from_picker(self, write):
    path = self.home / "report #1 你好.pdf"
    path.touch()
    for wayland in (False, True):
      service.copy_file(wayland, path.as_uri())
      self.assertEqual(write.call_args.args[0][-1], URI)
      self.assertEqual(write.call_args.kwargs["input"], (path.as_uri() + "\r\n").encode())
    path.unlink()
    with self.assertRaises(ValueError):
      service.copy_file(False, path.as_uri())
    self.assertEqual(write.call_count, 2)

  @patch("subprocess.run")
  def test_multifile_cut_restores_as_copy(self, write):
    paths = [self.home / name for name in ("song #1.mp3", "photo 你好.png")]
    for path in paths:
      path.touch()
    uri = "\r\n".join(p.as_uri() for p in paths)
    self.history.put(URI, ("cut\n" + uri).encode())
    item, = self.history.rows()
    self.assertIn("audio", item["terms"])
    self.assertIn("image", item["terms"])
    self.assertIn("song #1", item["name"])
    for wayland in (False, True):
      service.restore(wayland, self.history.payload(item["key"]))
      self.assertEqual(write.call_args.args[0][-1], URI)
      self.assertEqual(write.call_args.kwargs["input"], (uri + "\r\n").encode())
    paths[0].unlink()
    with self.assertRaises(ValueError):
      self.history.payload(item["key"])
    with self.assertRaises(ValueError):
      self.history.put(URI, b"file://other.host/a.png")

  def test_shortcut_and_fallback_share_history(self):
    self.history.put(TEXT, b"sample\ntext")
    (self.home / "dotfiles/linux/config").mkdir(parents=True)
    (self.home / "dotfiles/linux/config/quickshell").symlink_to(ROOT)
    for name, script in {
      "qs": 'echo "$@" >> "$HOME/calls"\necho "$RESULT"',
      "rofi": 'echo rofi >> "$HOME/calls"; cat >/dev/null; echo 0',
      "u_fuzzel": 'echo fuzzel >> "$HOME/calls"; cat >/dev/null; echo 0',
      "xclip": 'cat > "$HOME/x11"',
      "wl-copy": 'cat > "$HOME/wayland"',
    }.items():
      path = self.home / name
      path.write_text("#!/bin/sh\n" + script + "\n")
      path.chmod(0o700)
    for session in ("x11", "wayland"):
      for result in ("ok", "unavailable"):
        sp.run([ROOT.parents[1] / "scripts/clipboard"], check=True,
               env={"PATH": f"{self.home}:/usr/bin", "HOME": str(self.home), "RESULT": result,
                    "XDG_STATE_HOME": str(self.home), "XDG_SESSION_TYPE": session})
      self.assertEqual((self.home / session).read_bytes(), b"sample\ntext")
    calls = (self.home / "calls").read_text().splitlines()
    self.assertEqual([line.split()[-1] for line in calls],
                     ["openClipboard", "openClipboard", "rofi", "openClipboard", "openClipboard", "fuzzel"])
