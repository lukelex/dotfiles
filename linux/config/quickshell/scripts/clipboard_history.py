"""Private, content-addressed clipboard storage shared by both sessions."""
import hashlib
import json
import mimetypes
from pathlib import Path
import sqlite3
import subprocess as sp
from urllib.parse import unquote, urlsplit


MIB = 1024 * 1024
URI = "text/uri-list"
TEXT = "text/plain;charset=utf-8"
IMAGES = ("image/png", "image/jpeg", "image/webp", "image/gif", "image/bmp")


def files(data):
  lines = [s for s in data.decode().splitlines() if s and not s.startswith("#")]
  if lines and lines[0] in ("cut", "copy"):
    lines.pop(0)
  if not lines:
    raise ValueError
  paths = []
  for line in lines:
    url = urlsplit(line)
    path = Path(unquote(url.path))
    if (url.scheme != "file" or url.netloc not in ("", "localhost") or not path.is_absolute()
        or url.query or url.fragment or "\0" in str(path)):
      raise ValueError
    paths.append(path)
  return paths


def describe(mime, data):
  if mime == URI:
    paths = files(data)
    # File managers may advertise a cut as well. Never replay the move.
    data = "".join(p.as_uri() + "\r\n" for p in paths).encode()
    types = [mimetypes.guess_type(p.name)[0] or "File" for p in paths]
    name = paths[0].name or "/"
    label = types[0]
    if len(paths) > 1:
      name += f" + {len(paths) - 1} more"
      label = f"{len(paths)} files"
    icon = {"image": "gallery-horizontal-end", "audio": "headphones",
            "video": "clapperboard"}.get(label.split("/")[0], "box")
    detail = label + " · " + " ".join(map(str, paths))
    return data, dict(name=name, detail=detail[:1024], kind="file", symbol=icon,
                      terms=" ".join(sorted(set(types)))[:512])
  if mime in IMAGES:
    return data, dict(name=mime[6:].upper() + " image", kind="image",
                      detail=f"{max(1, len(data) // 1024)} KiB", terms=mime)
  if mime != TEXT or b"\0" in data:
    raise ValueError
  name = " ".join(data.decode()[:2048].split())[:512]
  return data, dict(name=name or "Whitespace", detail="Text", kind="text", symbol="copy", terms=TEXT)


def thumbnail(mime, data, target):
  # Force a raster decoder; never let image contents select a delegate.
  fmt = mime[6:]
  result = sp.run(["magick", "-limit", "thread", "1", "-limit", "memory", "96MiB",
                   "-limit", "map", "0", "-limit", "disk", "0", f"{fmt}:-[0]",
                   "-thumbnail", "80x80>", "-strip", "png:-"], input=data,
                  stdout=sp.PIPE, stderr=sp.DEVNULL, timeout=4, check=True)
  if not result.stdout or len(result.stdout) > 65536:
    raise ValueError
  target.write_bytes(result.stdout)
  return len(result.stdout)


class History:
  def __init__(self, root):
    root.mkdir(mode=0o700, parents=True, exist_ok=True)
    self.root = root
    self.db = sqlite3.connect(root / "history.sqlite", timeout=2)
    self.db.executescript("""
      PRAGMA auto_vacuum=FULL;
      PRAGMA secure_delete=ON;
      PRAGMA foreign_keys=ON;
      CREATE TABLE IF NOT EXISTS entries(
        key TEXT PRIMARY KEY, recent INTEGER NOT NULL, pinned INTEGER DEFAULT 0,
        size INTEGER NOT NULL, preview TEXT NOT NULL);
      CREATE TABLE IF NOT EXISTS payloads(
        key TEXT PRIMARY KEY REFERENCES entries ON DELETE CASCADE, mime TEXT, data BLOB);
    """)
    self.count, self.budget = 100, 128 * MIB

  def status(self):
    count, size, pins, pinned_size = self.db.execute("""
      SELECT count(*),coalesce(sum(size),0),coalesce(sum(pinned),0),
             coalesce(sum(size*pinned),0) FROM entries
    """).fetchone()
    return dict(count=count, size=size, full=pins >= self.count or pinned_size >= self.budget)

  def configure(self, count, mib):
    if not 1 <= count <= 500 or not 1 <= mib <= 1024:
      raise ValueError
    self.count, self.budget = count, mib * MIB
    with self.db:
      self.trim()
    live = {key for key, in self.db.execute("SELECT key FROM entries")}
    for path in self.root.glob("*.png"):
      if path.stem not in live:
        path.unlink(missing_ok=True)

  def trim(self):
    count, size = 0, 0
    expired = []
    for key, pinned, length in self.db.execute(
        "SELECT key,pinned,size FROM entries ORDER BY pinned DESC,recent DESC"):
      if not pinned and (count >= self.count or size + length > self.budget):
        expired.append((key,))
      else:
        count += 1
        size += length
    self.db.executemany("DELETE FROM entries WHERE key=?", expired)
    return expired

  def put(self, mime, data):
    if not data or len(data) > self.budget:
      return
    data, row = describe(mime, data)
    key = hashlib.sha256(mime.encode() + b"\0" + data).hexdigest()
    size = len(data)
    path = self.root / (key + ".png")
    exists = self.db.execute("SELECT 1 FROM entries WHERE key=?", (key,)).fetchone()
    if not exists and mime in IMAGES:
      try:
        size += thumbnail(mime, data, path)
        row["thumbnail"] = path.as_uri()
      except (OSError, ValueError, sp.SubprocessError):
        row["symbol"] = "gallery-horizontal-end"
    with self.db:
      # A repeated copy touches only the small metadata table.
      self.db.execute("""INSERT INTO entries(key,recent,size,preview)
        VALUES(?,(SELECT coalesce(max(recent),0)+1 FROM entries),?,?)
        ON CONFLICT(key) DO UPDATE SET recent=excluded.recent""", (key, size, json.dumps(row)))
      if not exists:
        self.db.execute("INSERT INTO payloads VALUES(?,?,?)", (key, mime, data))
      expired = self.trim()
    self.cleanup(expired)

  def cleanup(self, expired):
    for key, in expired:
      (self.root / (key + ".png")).unlink(missing_ok=True)

  def rows(self):
    result = []
    for key, pinned, preview in self.db.execute(
        "SELECT key,pinned,preview FROM entries ORDER BY pinned DESC,recent DESC"):
      row = json.loads(preview)
      if pinned:
        row["name"] = "★ " + row["name"]
      result.append(dict(row, key=key, pinned=bool(pinned)))
    return result

  def change(self, action, key):
    with self.db:
      if action == "clear":
        expired = self.db.execute("DELETE FROM entries RETURNING key").fetchall()
      elif action == "delete":
        expired = self.db.execute("DELETE FROM entries WHERE key=? RETURNING key", (key,)).fetchall()
        if not expired:
          raise ValueError
      elif action in ("pin", "unpin"):
        if not self.db.execute("UPDATE entries SET pinned=? WHERE key=?", (action == "pin", key)).rowcount:
          raise ValueError
        expired = self.trim()
      else:
        raise ValueError
    self.cleanup(expired)

  def payload(self, key):
    record = self.db.execute("SELECT mime,data FROM payloads WHERE key=?", (key,)).fetchone()
    if not record:
      raise ValueError
    mime, data = record
    if mime == URI and not all(p.exists() for p in files(data)):
      raise ValueError
    return mime, data
