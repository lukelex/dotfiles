# KMonad event subscription lifetime

The reported 64 abandoned CLI subscribers in `quickshell.service` accounted
for about 226 MiB PSS. Closing a pipe reader does not wake a subscriber
waiting for manager events. Rust already kills and waits for its child on
worker stop, cursor server change and normal shutdown. SIGKILL skips Drop.

The Linux worker now arms `PR_SET_PDEATHSIG` before exec and checks the
expected parent afterwards to cover death between fork and registration.
SIGKILL is scoped to the read-only CLI subscriber. The spawning thread owns
it for the full subscription. The QML rollback path uses util-linux `setpriv`
and the same parent check, execs in place and explicitly stops the reader's
child on component destruction. Both paths assume an unprivileged foreground
CLI that does not clear the signal or daemonize. Rebuild the resident backend
when deploying; existing children cannot be retrofitted.

Keep one subscription for background failure alerts. Direct IPC could save
the one remaining CLI process, but this repo has no manager socket contract
for cursor replay, framing, restart errors or protocol negotiation. The CLI
already handles those details. Revisit with a supported protocol and a
measurement of the active client's cost.

## Isolated measurements

Compared the copied pre-change release executable with a worktree release
build. Each run used `serve`, a temporary HOME and PATH, a fake snapshot
and a silent subscriber that execs `/bin/sleep 6`. Started eight independent
backends per version, killed only those synthetic backends with SIGKILL
after subscriber startup and sampled 200 ms after the last exit. Baseline
sleepers expired on their own. PSS is from `/proc/*/smaps_rollup`.

| Measurement | Before | After |
| --- | ---: | ---: |
| Surviving subscribers | 8/8 | 0/8 |
| Survivor PSS (KiB) | 888 | 0 |
| First active backend + subscriber PSS after 1 s (KiB) | 3409 + 123 | 3448 + 111 |
| User + system CPU ticks added over 1 idle second, both processes | 0 | 0 |

Single idle samples only; the fake subscriber's size does not estimate real
manager memory. The Rust integration test uses two stop/start cycles followed
by SIGKILL and checks the silent child exits without another event. Run
`CARGO_BUILD_JOBS=2 cargo test --release --locked --test kmonad` in
`linux/config/quickshell/backend`. Node tests exercise the rollback command
with matching and stale parent IDs. No live shell, keyboard or service tests.

## Existing orphans

No automatic process sweep. Prefer an approved full service stop at a
maintenance boundary after confirming systemd uses control-group cleanup.
Verify the cgroup is empty before starting the updated service. A QML reload
alone cannot reclaim old orphans. If uninterrupted cleanup becomes necessary,
first produce a dry-run inventory: same UID and exact unit cgroup, user
systemd as parent, verified manager executable and exact subscription argv,
stdout pipe with no reader anywhere. Skip incomplete visibility or ambiguous
matches. Require approval, pin each candidate with a pidfd, revalidate all
checks and signal only through that descriptor. Never match by name alone.
No real subscribers or services were changed.
