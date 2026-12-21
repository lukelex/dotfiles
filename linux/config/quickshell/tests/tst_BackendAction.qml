import QtQuick
import QtTest
import ".."

TestCase {
  name: "BackendAction"
  QtObject {
    id: bus
    property bool ready: true
    property bool actions: true
    property int serial: 0
    property var calls: []
    signal frame(var message)
    function send(module, generation, op, data) {
      calls.push({ module, generation, op, data })
      return true
    }
  }
  BackendAction { id: job; backend: bus }
  SignalSpy { id: done; target: job; signalName: "finished" }

  function init() {
    bus.ready = true
    bus.actions = true
    bus.calls = []
    done.clear()
  }

  function test_reply() {
    verify(job.run(["desktop", "appearance", "read"], 5, { key: "value" }))
    verify(!job.run(["quote"], 5))
    compare(bus.calls.length, 1)
    compare(bus.calls[0].data.payload.key, "value")
    const reply = { module: "action", generation: job.generation, event: "data",
      data: { code: 0, text: "done", error: "" } }
    bus.frame(Object.assign({}, reply, { generation: reply.generation - 1 }))
    verify(job.running)
    bus.frame(reply)
    bus.frame(Object.assign({}, reply, { event: "stopped" }))
    compare(done.count, 1)
    compare(done.signalArguments[0][1], "done")
    verify(!job.running)
  }

  function test_cancelAndTimeout() {
    verify(job.run(["quote"], 5))
    const old = job.generation
    job.cancel()
    compare(bus.calls[1].op, "stop")
    compare(done.count, 0)
    verify(job.run(["quote"], 0.02))
    bus.frame({ module: "action", generation: old, event: "failed" })
    tryCompare(done, "count", 1)
    compare(done.signalArguments[0][0], 124)
    compare(bus.calls[3].op, "stop")
  }

  function test_disconnect() {
    bus.actions = false
    verify(!job.run(["quote"], 5))
    bus.actions = true
    verify(job.run(["quote"], 5))
    bus.ready = false
    compare(done.count, 1)
    verify(!job.running)
    bus.ready = true
    compare(bus.calls.length, 1)
  }
}
