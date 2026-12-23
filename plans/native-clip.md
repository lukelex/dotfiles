# Native clipboard transfers

`qs-clipboard` keeps the history database and the existing generation checks for
pause, clear and newer copies. Its mutation thread starts a receiver on first
use. Each request opens a fresh display connection. The receiver sends one
bounded result over a private socket; a three-second deadline covers the
entire request. Timeout kills the receiver and discards the capture. A later
event can start a fresh receiver. Reusing the process avoids loading the
backend's shared libraries for every change.

- X11 uses CLIPBOARD, TARGETS, bounded properties and incremental reads.
  XFixes catches changes during reads, including a new selection from the
  same window. Quickshell's existing X11 signal still triggers capture.
- Wayland uses wlr-data-control v1 on a single seat. The watcher examines
  offered types without requesting payloads. The first selection is ignored
  by QML on each subscription. Clear and rejected offers cancel pending work.
  The capture process checks the actual offer again before receiving it.
- Both paths apply the same sensitive-type veto, format priority, Latin-1
  conversion for STRING, history budget, 1 MiB text/file and 32 MiB image
  limits. Thumbnail processing is unchanged.
- A separate owner reads an anonymous file and confirms ownership within
  four seconds. It survives worker exit and exits on replacement. Wayland
  confirmation uses a compositor round trip and checks for cancellation;
  there is no explicit success event. Up to eight simultaneous Wayland
  writes are allowed, with a four-second deadline for pipe readers.
- The existing commands remain available when display variables are absent,
  wlr-data-control is unavailable, seat choice is ambiguous, XFixes is
  missing for capture, or X11 ownership would need incremental sending.
  Only an explicit unsupported result before dispatch permits fallback.
  Refusal, disconnect, timeout and uncertain ownership are terminal for
  that operation. The Python backend retains its original watcher.

## Private validation

Rust 1.81, `CARGO_BUILD_JOBS=2`, locked debug builds of `qs-clipboard` at
`e2b2f348` and the change. Separate temporary homes and state roots, Xvfb
with a server-assigned display and headless Sway with a private runtime
directory. No desktop clipboard, user history or running shell involved.

| Session | CPU ms/capture before → after | Loaded PSS KiB before → after |
| --- | ---: | ---: |
| X11 | 6.04 → 2.05 | 10,660 → 16,340 |
| Wayland | 4.08 → 1.90 | 10,364 → 16,050 |

One paired run per session: configure, capture the same UTF-8 text with
trailing newlines 32 times, list and exit. CPU includes startup and reaped
children divided by 32. PSS sums `/proc/*/smaps_rollup` for the worker and
receiver after capture, excluding the producer and watcher. The persistent
receiver costs about 5.6 MiB extra in these builds.

Separately, 64 sequential Wayland changes with the watcher running alone
used 60 ms CPU for `wl-paste --watch` plus its shell children and under one
10 ms tick for the native watcher in the final run. Standalone PSS was
212 → 10,809 KiB. Shared pages mean these standalone figures cannot simply
be added to the worker measurements. Release measurements follow below.

Both sessions passed repeated external pastes after worker exit, a 900,000-byte
text round trip with clipboard tools excluded from the worker's PATH, rejection
of 1 MiB + 1 byte, and a 1,200,000-byte synthetic binary offer containing NUL,
non-UTF-8 and CRLF transferred directly between native processes. Replacing
the offer terminated each owner. The Wayland watcher reported initial, change
and clear events. Multi-seat, other compositors and very large X11 fallback
were not exercised live.

From `linux/config/quickshell/backend`: `cargo build --locked --bin qs-clipboard`,
`cargo test --locked --lib clipboard`, `cargo test --locked --test clipboard`.
Also run `python3 -B linux/config/quickshell/tests/lint_qml.py` and
`git diff --check` from the repository root.

## Release comparison

Rust 1.81, `e2b2f348` → `a9cab48f`, medians of five alternating paired
runs in private Xvfb and headless Sway sessions. Capture CPU includes startup
and children amortized over 32 captures. The watcher excludes the producer.

| Workload | CPU ms before → after | PSS KiB before → after |
| --- | ---: | ---: |
| X11 per capture | 4.618 → 0.924 | 1,853 → 2,515 |
| Wayland per capture | 2.839 → 0.929 | 1,781 → 2,549 |
| Wayland watcher, 64 changes | 69.754 → 2.558 | 212 → 1,464 |

## Watcher investigation

After the first Wayland capture, history, watch and receive can all be
resident. `ClipboardService.qml` debounces the watcher's events for 25 ms.
`native/mod.rs` reuses a receiver process, but `native/wayland.rs` opens a
new connection and enumerates globals for each request. The offer used for
capture can therefore differ from the one that triggered the event.

Evaluate sharing the watcher's connection and current offer with the receiver.
Keep the history worker's deadline and independent paste ownership. A blocked
producer must not prevent the watcher observing replacement or clear events.
Invalidate pending reads on pause, skip the initial offer on each subscription,
and preserve fallback on unsupported seats. Compare total simultaneous PSS
across all three processes before and after; standalone PSS overstates the
recoverable memory when executable pages are shared.
