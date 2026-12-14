#!/usr/bin/bash

set -Eeuo pipefail
repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
temporary="$(mktemp -d)"
trap 'rm -rf "$temporary"' EXIT

# Exercise privileged command parsing against a regular fixture file, without
# invoking sudo or writing to the machine's fan interface.
sed -e 's/if \[ "$EUID" -ne 0 \]; then/if false; then/' \
  -e "s|/proc/acpi/ibm/fan|$temporary/fan|g" \
  -e "s|/sys/module/thinkpad_acpi/parameters/fan_control|$temporary/enabled|g" \
  "$repo_root/linux/system/fan-control" > "$temporary/helper"
touch "$temporary/fan"
printf 'Y\n' > "$temporary/enabled"
for profile in auto max full; do
  bash "$temporary/helper" "$profile"
  case "$profile" in
    auto) expected=auto ;;
    max) expected=7 ;;
    full) expected=full-speed ;;
  esac
  grep -Fxq "level $expected" "$temporary/fan"
done
for invalid in off 0 'auto; id' '--help'; do
  if bash "$temporary/helper" "$invalid" 2>/dev/null; then exit 1; fi
  grep -Fxq 'level full-speed' "$temporary/fan"
done
if bash "$temporary/helper" auto extra 2>/dev/null; then exit 1; fi
if bash "$temporary/helper" 2>/dev/null; then exit 1; fi

printf 'N\n' > "$temporary/enabled"
if bash "$temporary/helper" max 2>"$temporary/error"; then exit 1; fi
grep -Fq 'Manual fan control is disabled' "$temporary/error"
grep -Fxq 'level full-speed' "$temporary/fan"
rm "$temporary/fan"
if bash "$temporary/helper" max 2>"$temporary/error"; then exit 1; fi
grep -Fq 'Fan control is unavailable on this system' "$temporary/error"
[ ! -e "$temporary/fan" ]

mkdir -p "$temporary/linux/install" "$temporary/linux/hosts" "$temporary/bin"
mkdir -p "$temporary/linux/config/modprobe.d" "$temporary/linux/config/sudoers.d" "$temporary/linux/system"
cp "$repo_root/linux/config/modprobe.d/thinkpad-fan.conf" "$temporary/linux/config/modprobe.d/"
cp "$repo_root/linux/config/sudoers.d/fan-control" "$temporary/linux/config/sudoers.d/"
cp "$repo_root/linux/system/fan-control" "$temporary/linux/system/"
cp "$repo_root/linux/install/"{fan-control,common.sh,managed-paths.sh} "$temporary/linux/install/"
sed -i "s|/proc/acpi/ibm/fan|$temporary/fan|g" "$temporary/linux/install/fan-control"
printf '{}\n' > "$temporary/linux/hosts/archqms.yaml"
printf '{}\n' > "$temporary/linux/hosts/other.yaml"
printf '#!/usr/bin/bash\nexit 99\n' > "$temporary/bin/sudo"
chmod +x "$temporary/bin/sudo"
for mode in desktop server packages other thinkpad; do
  args=(--host archqms --dry-run)
  case "$mode" in
    server) args+=(--server) ;;
    packages) args+=(--packages-only) ;;
    other) args+=(--host other) ;;
    thinkpad) touch "$temporary/fan" ;;
  esac
  PATH="$temporary/bin:$PATH" bash "$temporary/linux/install/fan-control" \
    "${args[@]}" --replace > "$temporary/$mode"
  if [ "$mode" != packages ]; then
    grep -Fq 'dry-run: sudo chmod 0440 /etc/sudoers.d/fan-control' "$temporary/$mode"
  else
    [ ! -s "$temporary/$mode" ]
  fi
  if [ "$mode" = thinkpad ]; then
    grep -Fq 'dry-run: sudo mkinitcpio -P' "$temporary/$mode"
  else
    ! grep -Fq mkinitcpio "$temporary/$mode"
  fi
done
printf 'fan control: ok\n'
