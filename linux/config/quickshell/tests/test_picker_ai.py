from contextlib import redirect_stdout
import io
import json
from pathlib import Path
import runpy
import unittest
from unittest.mock import patch

adapter = runpy.run_path(Path(__file__).parents[1] / "scripts/picker-opencode.py")


class Service:
  def __init__(self):
    self.calls = []
    self.events = io.BytesIO()

  def response(self, method, path, timeout):
    self.calls.append((method, path, None))
    self.events.seek(0)
    return self.events

  def request(self, method, path, body=None, **kwargs):
    self.calls.append((method, path, body))
    if path == "session":
      return {"data": {"id": "ses_example"}}
    if path.startswith("websearch?"):
      return {"data": {"results": [
        {"url": "file:///private", "content": "discard"},
        {"url": "https://example.com", "content": "evidence"}
      ]}}

  def send(self, kind, session="ses_example", **fields):
    event = {"type": "session." + kind, "data": dict(sessionID=session, **fields)}
    self.events.write(b"data: " + json.dumps(event).encode() + b"\n\n")


class PickerAI(unittest.TestCase):
  def setUp(self):
    self.service = Service()

  def submit(self, **kwargs):
    with redirect_stdout(io.StringIO()) as output:
      adapter["run"](self.service, Path("/example"), dict(question="hello", **kwargs))
    return [json.loads(line) for line in output.getvalue().splitlines()]

  def test_search_and_stream(self):
    self.service.send("text.delta", "ses_other", delta="unrelated")
    self.service.send("execution.succeeded", "ses_other")
    self.service.send("text.delta", delta="one")
    self.service.send("text.delta", delta=" two")
    self.service.send("text.ended", text="one two")
    self.service.send("execution.succeeded")
    self.assertEqual(self.submit(search=True), [
      {"source": "https://example.com"}, {"delta": "one"}, {"delta": " two"}])
    calls = self.service.calls
    self.assertEqual(calls[0][2]["permissions"], [{"action": "*", "resource": "*", "effect": "deny"}])
    self.assertEqual(calls[2][1], "event")
    self.assertIn("evidence", calls[3][2]["text"])
    self.assertNotIn("discard", calls[3][2]["text"])
    self.assertEqual(calls[-1][:2], ("DELETE", "session/ses_example"))

  def test_disconnect(self):
    with self.assertRaises(adapter["Unavailable"]):
      self.submit(search=False)
    self.assertEqual([call[1] for call in self.service.calls[-2:]],
                     ["session/ses_example/interrupt", "session/ses_example"])

  @patch("subprocess.Popen")
  def test_handoff_keeps_session_and_prompt_out_of_argv(self, launch):
    self.assertEqual(self.submit(search=False, tool=True), [{"opened": True}])
    self.assertEqual(launch.call_args.args[0], ["kitty", "opencode", "--session", "ses_example"])
    self.assertEqual([call[1] for call in self.service.calls], ["session", "session/ses_example/prompt"])

  def test_reject_remote_endpoint(self):
    with self.assertRaises(adapter["Unavailable"]):
      adapter["Client"]({"url": "https://example.com:443", "password": "example"})
