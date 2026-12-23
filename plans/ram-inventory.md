# USB storage inventory

The Rust snapshot, watcher and pre-action identity checks now share two independent
fast paths. Both reuse the existing output mapping. Setting `QS_STORAGE_UTIL_LINUX`
forces both paths through the original bounded commands, including for the command
fixtures. The automount worker is outside this change.

- Inspect `/sys/block` links for USB ancestry. For direct-access USB SCSI disks,
  check udev bus and filesystem properties, convert 512-byte sectors to bytes,
  decode encoded labels and recheck `diskseq` after reading mountinfo. Keep the
  generation as a decimal string. Unavailable metadata, holders, unsupported
  partition formats, ambiguous mount sources and multiple mounts use `lsblk`.
- Filter `/etc/fstab` through the existing eligibility rules before opening
  `/proc/self/mountinfo`. Stream mount records without touching target paths.
  Keep the last non-autofs match and its mount ID. Unsupported escapes,
  noncanonical targets and matching subvolume roots use `findmnt`.
- Neither path caches action authorization. A device or mount may still change
  between the last check and the external action, as in the command path.

## Synthetic benchmark

Rust 1.81, `CARGO_BUILD_JOBS=2 cargo test --release --bin qs-backend storage::`
from `linux/config/quickshell/backend`. Run the printed test executable twice
with `--ignored inventory_cost --nocapture`, once with `QS_STORAGE_UTIL_LINUX=1`
and once with it unset. Set PATH to a private directory containing only these
executable `/bin/sh` fixtures for the baseline:

```sh
# lsblk
echo '{"blockdevices":[{"name":"sdb","path":"/dev/sdb","disk-seq":9007199254740993,"type":"disk","tran":"usb","size":51200,"children":[{"type":"part","path":"/dev/sdb1","label":"My Disk","fstype":"ext4","size":40960,"mountpoints":["/mnt/my disk"]}]}]}'
# findmnt (both invocations)
echo '{"filesystems":[{"source":"/dev/sdb1","target":"/mnt/my disk","fstype":"ext4","id":42}]}'
```

Each process performs 100 inventories with one disk, partition and eligible
mount. The command baseline runs the retained implementation with three shell
fixtures per iteration. The native test reads synthetic files and an in-memory
fstab string. Wall time covers the loop; `getrusage` CPU and peak RSS cover the
test process and reaped children separately. Child peak RSS is the largest
child, not cumulative or additive with the parent. These figures measure
fixture overhead; they do not estimate live desktop RSS or real util-linux costs.

| Path | Wall ms | CPU ms (parent + children) | Parent peak KiB | Child peak KiB |
| --- | ---: | ---: | ---: | ---: |
| Command fixtures | 347.41 | 32.59 + 321.42 | 5960 | 5960 |
| Native | 8.17 | 11.81 + 0 | 6012 | 0 |

Both runs used fresh children of `/bin/sh` to avoid inheriting compiler resource
usage across exec. The native path removed 300 launches. Parent peak stayed
similar; this does not demonstrate a reduction in persistent memory.

Three native Rust tests, the separate benchmark, 11 Node USB tests, and the
private D-Bus `storage_watch.py` and `server.py` fixtures passed. Integration
fixtures explicitly select the command fallback. No live hardware, desktop
sessions, services or mount operations were exercised.
