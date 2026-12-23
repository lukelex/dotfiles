import json
import mimetypes
from pathlib import Path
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


if __name__ == "__main__":
  try:
    text = json.loads(sys.stdin.readline())
    print(json.dumps(dict(rows=files(text))))
  except Exception:
    print(json.dumps(dict(error="Lookup unavailable. Try again.")))
