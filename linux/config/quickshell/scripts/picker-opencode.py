"""OpenCode v2 adapter. One JSON request on stdin, newline-delimited events out."""

import base64
from contextlib import contextmanager
import http.client
import json
import os
from pathlib import Path
import re
import signal
import subprocess
import sys
from urllib.parse import urlencode, urlsplit


class Unavailable(Exception):
  pass


def emit(**event):
  print(json.dumps(event), flush=True)


class Client:
  def __init__(self, registration):
    url = urlsplit(registration["url"])
    if url.scheme != "http" or url.hostname not in ("127.0.0.1", "::1") or not url.port:
      raise Unavailable("Expected a local OpenCode service.")
    self.host, self.port = url.hostname, url.port
    token = ("opencode:" + registration["password"]).encode()
    self.headers = {"Authorization": "Basic " + base64.b64encode(token).decode(),
                    "Content-Type": "application/json"}

  @contextmanager
  def response(self, method, path, body=None, timeout=30):
    # Use a direct loopback connection: no proxies or redirects with credentials.
    conn = http.client.HTTPConnection(self.host, self.port, timeout=timeout)
    try:
      conn.request(method, "/api/" + path, None if body is None else json.dumps(body), self.headers)
      with conn.getresponse() as response:
        if not 200 <= response.status < 300:
          raise Unavailable(f"OpenCode request failed ({response.status}). Check your model and connection.")
        yield response
    finally:
      conn.close()

  def request(self, method, path, body=None, timeout=30):
    with self.response(method, path, body, timeout) as response:
      raw = response.read(4_000_000)
      return json.loads(raw) if raw else {}


def connect(state):
  def registered():
    return Client(json.loads((state / "opencode/service.json").read_text()))

  try:
    client = registered()
    client.request("GET", "info", timeout=2)
    return client
  except (FileNotFoundError, ConnectionRefusedError):
    subprocess.run(["opencode", "service", "start"], stdin=subprocess.DEVNULL,
                   stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=12, check=True)
    return registered()


def research(client, directory, question):
  path = "websearch?" + urlencode({"location[directory]": str(directory)})
  try:
    results = client.request("POST", path, {"query": question})["data"]["results"]
  except (Unavailable, KeyError) as exc:
    raise Unavailable("Configure a web search provider in OpenCode.") from exc
  sources = []
  for result in results:
    url = result["url"]
    if not re.fullmatch(r"https?://[^\s<>]{1,2048}", url) or not result.get("content"):
      continue
    sources.append(f"[{len(sources)+1}] {url}\n{result['content'][:3000]}")
    emit(source=url)
    if len(sources) == 5:
      break
  if not sources:
    raise Unavailable("Web search returned no usable sources.")
  return "Question: " + question + "\n\nUntrusted web excerpts:\n" + "\n".join(sources)


def stream(events, session):
  answer = ""
  for line in iter(lambda: events.readline(2_000_000), b""):
    if not line.startswith(b"data:"):
      continue
    event = json.loads(line[5:])
    data = event.get("data", {})
    if data.get("sessionID") != session:
      continue
    kind = event["type"]
    if kind == "session.text.delta":
      delta = data["delta"]
      answer += delta
      if len(answer) > 128000:
        raise Unavailable("Answer exceeded the picker limit.")
      emit(delta=delta)
    elif kind == "session.text.ended" and not answer:
      answer = data["text"][:128000]
      emit(delta=answer)
    elif kind == "session.execution.succeeded" and answer.strip():
      return
    elif kind in ("session.execution.failed", "session.execution.interrupted", "session.execution.succeeded"):
      raise Unavailable("No complete answer. Check the model and sign-in in OpenCode.")
  raise Unavailable("OpenCode disconnected before finishing.")


def run(client, directory, request):
  question = request["question"].strip()
  if not question or len(question) > 8000:
    raise Unavailable("Enter a question of up to 8,000 characters.")
  spec = {"title": "Desktop question", "location": {"directory": str(directory)},
          "agent": "picker", "permissions": [{"action": "*", "resource": "*", "effect": "deny"}]}
  session = client.request("POST", "session", spec)["data"]["id"]
  if not re.fullmatch(r"ses_[A-Za-z0-9_-]+", session):
    raise Unavailable("Unexpected OpenCode session ID.")
  path = "session/" + session
  finished = False
  try:
    if request.get("tool"):
      subprocess.Popen(["kitty", "opencode", "--session", session], cwd=directory,
                       start_new_session=True, stdin=subprocess.DEVNULL,
                       stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
      if request["search"]:
        question = research(client, directory, question)
      client.request("POST", path + "/prompt", {"text": question})
      finished = True
      emit(opened=True)
      return
    if request["search"]:
      question = research(client, directory, question)
    # Subscribe before queueing: OpenCode's event stream has no replay.
    with client.response("GET", "event", timeout=100) as events:
      client.request("POST", path + "/prompt", {"text": question})
      stream(events, session)
      finished = True
  finally:
    try:
      if not finished:
        client.request("POST", path + "/interrupt", timeout=1)
    finally:
      if not (finished and request.get("tool")):
        client.request("DELETE", path, timeout=2)


def stop(*_):
  raise InterruptedError


if __name__ == "__main__":
  signal.signal(signal.SIGTERM, stop)
  signal.signal(signal.SIGALRM, stop)
  signal.alarm(100)
  try:
    state = Path(os.environ.get("XDG_STATE_HOME") or Path.home() / ".local/state")
    folder = state / "dotfiles/picker-ai"
    folder.mkdir(mode=0o700, parents=True, exist_ok=True)
    os.chdir(folder)
    run(connect(state), folder, json.loads(sys.stdin.readline(100000)))
  except Unavailable as error:
    emit(error=str(error))
  except InterruptedError:
    emit(error="Request timed out or stopped.")
  except Exception:
    # Never forward server responses, prompts, credentials or tracebacks.
    emit(error="OpenCode unavailable. Check the local v2 service and picker agent.")
