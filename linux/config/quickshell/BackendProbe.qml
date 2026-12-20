import QtQml

BackendChannel {
  id: probe
  property bool fast: false
  property int sequence: 0
  property bool reading: false
  signal sampled(string text, int code, string error)

  function refresh() {
    if (!wanted || stopping || !generation) return
    reading = request({ id: ++sequence, fast })
  }

  onStarted: refresh()
  onReceived: sample => {
    if (sample?.id !== sequence) return
    reading = false
    sampled(sample.text, sample.code, sample.error)
  }
  onInterrupted: {
    reading = false
    if (active) sampled("", 1, "Backend disconnected")
  }
}
