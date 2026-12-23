# Native session operations

Idle startup checks logind and takes the existing startup lock. It selects the
user manager after subscribing and reading Environment. It retains the previous
session check before stopping the lock, waits up to 15 seconds per job, replaces
only the nine session variables with UnsetAndSetEnvironment, reloads and starts
idle. The shared manager bounds method replies at two seconds. A failed retired
unit lookup can still use a read-only CLI query. Lock activation waits for the
shared start job (18 seconds), then checks MainPID, ActiveState and the pidfd
before releasing the delay inhibitor.

Explicit alphanumeric session IDs outside a terminal use logind TerminateSession
with interactive authorization allowed and a 120-second reply timeout. GIO exposes
the interactive flag. The connection worker never sends a request. Keep loginctl
for special selectors and terminal authentication, and systemctl for power and
sleep so its inhibitor checks, authorization and version-specific behavior remain
in effect. Desktop-specific exits and lock-before-sleep are unchanged.

CLI selection happens before dispatch. Denial, timeout or a lost mutation reply
ends the operation; check manager state before manual recovery. No automatic
replay or compensating restart. To roll back, revert this commit and rebuild
the backend. No unit files or persistent settings changed.

## Private validation

Rust 1.81, CARGO_BUILD_JOBS=2, debug build. From the backend directory run
`cargo build --locked --bin qs-backend` and `cargo test --locked --lib systemd::`.
The private mocks cover environment replacement, successful and denied logout,
early and unrelated signals, job failure, timeout and fallback. Existing
`tests/lock.py` and `tests/services.py` ran separately under dbus-run-session
with the backend on PYTHONPATH. They exercise CLI compatibility and readiness.
No live session, polkit prompt, power transition or real manager was tested.

For each of `QS_JOB_BENCH=cli` and `QS_JOB_BENCH=native`, run
`cargo test --locked --lib systemd::tests::private_jobs -- --nocapture`.
One run per mode, 100 simulated service requests:

| Mode | Process CPU ms | Child CPU ms | Process peak KiB | Child peak KiB |
| --- | ---: | ---: | ---: | ---: |
| Bounded CLI shell stub | 76.73 | 222.18 | 24448 | 24448 |
| Shared service job | 194.73 | 0 | 24708 | 0 |

getrusage includes the in-process mock manager and test harness, excludes the
bus daemon, and reports separate high-water marks that cannot be summed.
This measures transport overhead; the stub only logs its arguments. No recurring
worker or polling was added.
