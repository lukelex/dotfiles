"""Bounded, one-shot picker lookups. Input is a JSON string on stdin."""
import base64
import binascii
import html
import json
import mimetypes
from pathlib import Path
import re
import subprocess
import sys


def files(text):
  home = Path.home()
  command = ["fd", "--color=never", "-0", "-i", "-F", "-t", "f", "-t", "d",
             "--threads", "2", "--max-results", "100", "--exclude", "node_modules"]
  if "/" in text:
    command.append("--full-path")
  result = subprocess.run(command + ["--", text.removeprefix("~/"), "."], cwd=home,
                          stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, timeout=3, check=True)
  paths = [Path(p.decode()) for p in result.stdout.split(b"\0") if p]
  query = text.casefold()
  paths.sort(key=lambda p: (p.name.casefold() != query, not p.name.casefold().startswith(query),
                            len(p.parts), str(p).casefold()))
  rows = []
  for p in paths:
    directory = (home / p).is_dir()
    mime, encoding = mimetypes.guess_type(p.name)
    if encoding:
      mime = "application/" + encoding
    category = (mime or "application").split("/")[0]
    rows.append(dict(name=p.name, detail="~/" + str(p), url=(home / p).as_uri(), directory=directory,
                     parentUrl=(home / p.parent).as_uri(),
                     icon="folder" if directory else (mime or "application/octet-stream").replace("/", "-"),
                     fallbackIcon=category + "-x-generic"))
  return rows


def convert(text):
  decode = text.startswith("decode ")
  value = text[7:] if decode else text.removeprefix("encode ")
  if not value:
    raise ValueError("Enter text to encode or decode")
  rows = []
  if not decode:
    encoded = base64.b64encode(value.encode()).decode()
    rows.append(dict(name=encoded, detail="Encode UTF-8 · Enter to copy", symbol="copy"))
  if not text.startswith("encode "):
    try:
      raw = "".join(value.split()).encode("ascii")
      decoded = base64.b64decode(raw + b"=" * (-len(raw) % 4), altchars=b"-_", validate=True).decode()
      if decoded and "\0" not in decoded:
        rows.insert(0, dict(name=decoded, detail="Decode UTF-8 · Enter to copy", symbol="copy"))
    except (UnicodeError, binascii.Error):
      pass
  if not rows:
    raise ValueError("Expected Base64 containing UTF-8 text")
  return rows


def fetch(url):
  from urllib.request import Request, urlopen
  from urllib.error import HTTPError
  try:
    request = Request(url, headers={"User-Agent": "QuickshellPicker/1.0", "Accept": "application/json"})
    with urlopen(request, timeout=5) as response:
      return json.loads(response.read(512 * 1024))
  except HTTPError as error:
    if error.code == 404:
      raise ValueError("No dictionary entry found") from None
    raise


def definitions(text):
  from urllib.parse import quote
  entries = fetch("https://api.dictionaryapi.dev/api/v2/entries/en/" + quote(text.strip(), safe=""))
  rows = []
  for entry in entries:
    for meaning in entry["meanings"]:
      label = " · ".join(filter(None, [entry["word"], entry.get("phonetic"), meaning["partOfSpeech"]]))
      for item in meaning["definitions"]:
        rows.append(dict(name=item["definition"], detail=label, symbol="layout-list"))
  return rows[:30]


def translation(text):
  from urllib.parse import urlencode
  match = re.fullmatch(r"([a-zA-Z]{2,3})\s+([a-zA-Z]{2,3})\s+(.+)", text.strip(), re.S)
  if not match:
    raise ValueError("Use source and target language codes, e.g. en pt hello")
  source, target, phrase = match.groups()
  if len(phrase.encode()) > 500:
    raise ValueError("MyMemory accepts up to 500 UTF-8 bytes")
  pair = source.lower() + "|" + target.lower()
  response = fetch("https://api.mymemory.translated.net/get?" + urlencode(dict(q=phrase, langpair=pair)))
  if str(response["responseStatus"]) != "200" or response.get("quotaFinished"):
    raise ValueError("Translation unavailable. Check language codes or try later.")
  return [dict(name=html.unescape(response["responseData"]["translatedText"]),
               detail=pair.replace("|", " → ") + " · Enter to copy", symbol="globe")]


if __name__ == "__main__":
  try:
    mode = sys.argv[1]
    text = json.loads(sys.stdin.readline())
    lookup = {"file": files, "base64": convert, "define": definitions, "tr": translation}[mode]
    print(json.dumps(dict(rows=lookup(text))))
  except ValueError as error:
    print(json.dumps(dict(error=str(error) if type(error) is ValueError else "Invalid response")))
  except Exception:
    print(json.dumps(dict(error="Lookup unavailable. Try again.")))
