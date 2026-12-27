# Brightness controls

The baseline already has isolated sysfs and libddcutil.so.5 workers.
Reuse one worker for discovery, set and readback in one-shot requests
and for the lock dim pass. Drop it before waiting for unlock. Restore
uses fresh discovery and the saved raw level. Once unlock starts, the dim
process and its restore helpers ignore systemd's TERM so it cannot interrupt
a write after supervisor EOF. Each restore remains bounded and is never
replayed. The lock fixture covers TERM before a write and worker loss after it.

Keep DDC-first routing, bus and EDID checks, existing deadlines, stream
cancellation and PATH overrides. The single-panel path checks the open
file's identity before issuing one write. Permission denial at open can
still use light. Ambiguous initial panel selection and light's own
save/import operations stay with light. Keep ddcutil for unsupported
native operations before dispatch. Its percentage fallback assumes a
100-point scale; reject readings outside it. Native VCP uses the device
maximum. No live driver, permission policy or hardware testing.

## Isolated measurements

Rust 1.81 release, one build job. In bubblewrap with synthetic sysfs,
private /dev and the fake library from tests/brightness_benchmark.py,
alternate 100 runs per binary of `brightness set 55` including readback.
For the panel use an empty display list and a 100-step file. Linux wait4
means include user and system CPU with a child subreaper for workers;
RSS is the largest process peak per run. Host load and process startup
affect these numbers. They exclude physical I2C latency.

| Fixture | Baseline CPU / RSS | Shared worker CPU / RSS |
| --- | ---: | ---: |
| DDC, max 1000 | 57.912 ms / 16735 KiB | 29.676 ms / 16586 KiB |
| Single panel | 70.414 ms / 16803 KiB | 29.105 ms / 16696 KiB |

DDC scans fell from three to one. Injected set failure logged one
scan and one failed write. Checked release build, Rust brightness tests,
Node routing and preference tests, private D-Bus lock fixture, rustfmt
and whitespace.
