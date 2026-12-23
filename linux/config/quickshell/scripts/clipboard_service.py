"""Quickshell clipboard worker. Only metadata crosses the JSON-lines pipe."""
import json
import os
from pathlib import Path
import queue
import subprocess as sp
import sys
import threading

from clipboard_history import History, IMAGES, MIB, TEXT, URI, files


SENSITIVE = {"x-kde-passwordmanagerhint", "application/x-keepassxc",
             "application/x-qt-image-sensitive", "application/x-1password"}
GNOME = "x-special/gnome-copied-files"


def read(command, limit):
  # Bound both memory and time, including an owner that never closes the pipe.
  with sp.Popen(["timeout", "-k", "1", "3", *command], stdout=sp.PIPE, stderr=sp.DEVNULL) as proc:
    data = proc.stdout.read(limit + 1)
    proc.stdout.close()
    if proc.wait() or len(data) > limit:
      raise ValueError
    return data


def capture(wayland, budget):
  xclip = ["xclip", "-selection", "clipboard", "-out", "-target"]
  listing = ["wl-paste", "--list-types"] if wayland else xclip + ["TARGETS"]
  offered = read(listing, 16384).decode().splitlines()
  if SENSITIVE.intersection(s.lower() for s in offered):
    return
  for target in (URI, GNOME, *IMAGES, TEXT, "UTF8_STRING", "text/plain", "STRING"):
    if target not in offered:
      continue
    mime = URI if target in (URI, GNOME) else target if target in IMAGES else TEXT
    limit = min(budget, 32 * MIB if mime in IMAGES else MIB)
    cmd = ["wl-paste", "--no-newline", "--type", target] if wayland else xclip + [target]
    data = read(cmd, limit)
    if target == "STRING":
      data = data.decode("latin1").encode()
    return mime, data


def restore(wayland, payload):
  mime, data = payload
  if wayland:
    command = ["wl-copy", "--type", mime]
  else:
    command = ["xclip", "-selection", "clipboard", "-in", "-target", "UTF8_STRING" if mime == TEXT else mime]
  sp.run(command, input=data, stdout=sp.DEVNULL, stderr=sp.DEVNULL, timeout=4, check=True)


def copy_file(wayland, url):
  path, = files(url.encode())
  if not path.exists():
    raise ValueError
  restore(wayland, (URI, (path.as_uri() + "\r\n").encode()))


def fallback(history, wayland):
  rows = history.rows()
  if not rows:
    return
  command = (["u_fuzzel", "--dmenu", "--index", "--prompt=clip: "] if wayland else
             ["rofi", "-dmenu", "-format", "i", "-p", "clip"])
  labels = "".join(" ".join((r["name"] + " · " + r["detail"]).split()) + "\n" for r in rows)
  choice = sp.run(command, input=labels.encode(), stdout=sp.PIPE)
  if choice.returncode == 0 and choice.stdout.strip().isdigit():
    restore(wayland, history.payload(rows[int(choice.stdout)]["key"]))


def serve(history, wayland):
  # Serialize mutations, but keep snapshot reads independent of slow clipboard
  # owners and image decoders. Coalesce bursts before starting another capture.
  pending = queue.Queue()
  output = threading.Lock()
  generation = 0

  def send(**response):
    with output:
      print(json.dumps(response, ensure_ascii=False), flush=True)

  def worker():
    store = History(history.root)
    while True:
      request = pending.get()
      if request is None:
        return
      action = request["action"]
      try:
        if action == "capture":
          if request["generation"] != generation:
            continue
          try:
            item = capture(wayland, store.budget)
          except (OSError, ValueError, sp.SubprocessError):
            continue
          if not item or request["generation"] != generation:
            continue
          store.put(*item)
        elif action == "configure":
          store.configure(request["count"], request["mib"])
        elif action == "restore":
          restore(wayland, store.payload(request["key"]))
        elif action == "copyFile":
          copy_file(wayland, request["key"])
        else:
          store.change(action, request.get("key"))
        send(action=action, **store.status())
      except Exception:
        send(action=action, failed=True)

  thread = threading.Thread(target=worker)
  thread.start()
  try:
    for line in sys.stdin:
      request = json.loads(line)
      action = request["action"]
      if action == "list":
        try:
          send(action=action, id=request["id"], rows=history.rows())
        except Exception:
          send(action=action, id=request["id"], failed=True)
      else:
        if action in ("capture", "clear", "pause"):
          generation += 1
          request["generation"] = generation
        if action != "pause":
          pending.put(request)
  finally:
    pending.put(None)
    thread.join()


if __name__ == "__main__":
  os.umask(0o077)
  state = Path(os.environ.get("XDG_STATE_HOME") or Path.home() / ".local/state")
  try:
    history = History(state / "dotfiles/clipboard")
    wayland = os.environ.get("XDG_SESSION_TYPE") == "wayland"
    if sys.argv[1:] == ["fallback"]:
      fallback(history, wayland)
    else:
      serve(history, wayland)
  except Exception:
    # Never include clipboard contents in diagnostics.
    sys.exit(1)
