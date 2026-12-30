# Fingerprint recovery history

Review the last four weeks, including previous boots retained by journald:

```sh
journalctl --since '4 weeks ago' -t dotfiles-fingerprint
```

To correlate a failure with a suspend, a rejected device claim, or an actual
daemon restart, narrow the time range and include the two system services:

```sh
journalctl --since '1 hour ago' SYSLOG_IDENTIFIER=dotfiles-fingerprint \
  + _SYSTEMD_UNIT=fprintd.service + UNIT=fprintd.service \
  + _SYSTEMD_UNIT=dotfiles-fprint-recovery.service + UNIT=dotfiles-fprint-recovery.service
```

`resuming` or the first `unavailable` starts the timer. `ready` means the
reader reported it could accept a scan. `service_request_accepted` means
systemd queued the check; the check may decline to restart a healthy daemon.
`exhausted` means the retry budget ran out, `failed` means recovery stopped
on an error, and `interrupted` means the prompt or recovery ended before
readiness was confirmed. Elapsed milliseconds exclude time asleep.

Count outcomes by retry count, separating ordinary wake-ups from retries:

```sh
journalctl --since '4 weeks ago' -t dotfiles-fingerprint -o json |
  jq -r 'select(.READER_EVENT | IN("ready","exhausted","failed","interrupted"))
    | [.READER_EVENT, .READER_RETRIES] | @tsv' | sort | uniq -c
```

Events are local and best-effort. A full journal socket or abrupt process
termination can leave gaps. The locker records no password input, biometric
data, PAM text, or individual match results in these events.
