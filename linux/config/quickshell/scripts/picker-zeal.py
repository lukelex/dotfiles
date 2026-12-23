"""Discover Zeal keywords and suggest symbol names from local docsets."""
import configparser
import heapq
import json
import os
from pathlib import Path
import plistlib
import re
import sqlite3
import sys
from contextlib import closing


def docsets():
  config = configparser.ConfigParser(interpolation=None, strict=False)
  config.read(Path(os.getenv("XDG_CONFIG_HOME") or "~/.config").expanduser() / "Zeal/Zeal.conf")
  default = Path(os.getenv("XDG_DATA_HOME") or "~/.local/share").expanduser() / "Zeal/Zeal/docsets"
  root = Path(config.get("docsets", "path", fallback=str(default)).strip('"')).expanduser()
  for bundle in sorted(root.glob("*.docset")):
    contents = bundle / "Contents"
    index = contents / "Resources/docSet.dsidx"
    if not index.is_file():
      continue
    try:
      info = plistlib.loads((contents / "Info.plist").read_bytes())
      keys = [info.get(field) for field in
              ("DocSetPlatformFamily", "DashDocSetPluginKeyword", "DashDocSetKeyword")]
      family = info.get("DashDocSetFamily", "")
      if "dashtoc" not in family:
        keys.append(family)
      meta = bundle / "meta.json"
      if meta.exists():
        keys.extend(json.loads(meta.read_text()).get("extra", {}).get("keywords", []))
      yield index, {k.lower() for k in keys if isinstance(k, str) and re.fullmatch("[a-zA-Z][a-zA-Z0-9-]*", k)}
    except (OSError, ValueError, TypeError, AttributeError, plistlib.InvalidFileException):
      continue


def rank(name, query, parts):
  symbol = name.lower()
  if symbol.startswith(query):
    return (0, len(name), name)
  # Prefer adjacent letters, especially at class and method boundaries.
  cursor = 0
  penalty = 0
  for part_index, part in enumerate(parts):
    # Don't consume "find" in FinderMethods when the method is find_by.
    if part_index == len(parts) - 1:
      member = symbol.rfind("." + part, max(0, cursor - 1))
      if member >= 0:
        cursor = member + 1
    for i, char in enumerate(part):
      pos = symbol.find(char, cursor)
      if i == 0:
        if pos and symbol[pos - 1] not in ".:#_ ":
          penalty += 5
      elif pos != cursor and symbol[pos - 1] not in ".:#_ ":
        penalty += 2
      cursor = pos + 1
  if cursor < len(symbol):
    penalty += 1
  return (1, penalty, cursor, len(name), name)


def suggest(keyword, text):
  query = text.strip().lower()
  if not query or len(query) > 128:
    return []
  # Ruby's Array#map and JavaScript's Array.prototype.map use different
  # separators. Keep literal operators (including SQL wildcards) searchable.
  parts = re.findall(r"[^\s.#:]+", query) or [query]
  pattern = "%" + "%".join("\\" + c if c in "\\%_" else c for c in "".join(parts)) + "%"
  names = set()
  for index, keys in docsets():
    if keyword not in keys:
      continue
    try:
      # Zeal exposes searchIndex as a view for older Apple-format docsets.
      with closing(sqlite3.connect(index.as_uri() + "?mode=ro", uri=True, timeout=0.1)) as db:
        rows = db.execute(r"SELECT name FROM searchIndex WHERE name LIKE ? ESCAPE '\'", (pattern,))
        names.update(name for name, in rows if isinstance(name, str))
    except sqlite3.Error:
      continue
  return heapq.nsmallest(12, names, key=lambda name: rank(name, query, parts))


if __name__ == "__main__":
  if sys.argv[1] == "keywords":
    print(json.dumps(sorted({key for _, keys in docsets() for key in keys})))
  else:
    print(json.dumps(suggest(*json.loads(sys.stdin.readline()))))
