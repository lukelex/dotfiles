#!/usr/bin/env python3
"""Conservative, opt-in system timezone suggestions from public IP location."""

import json
import re
import shutil
import subprocess
import sys
from pathlib import Path


def command(*args, timeout=8):
    return subprocess.run(args, text=True, capture_output=True, timeout=timeout, check=True).stdout.strip()


def vpn_absent():
    # Never trust an IP geolocation result if we cannot rule out known tunnels.
    try:
        types = command("nmcli", "-t", "-f", "TYPE", "connection", "show", "--active").splitlines()
        if any(kind.lower() in ("vpn", "wireguard", "tun") for kind in types):
            return False
        for interface in Path("/sys/class/net").iterdir():
            name = interface.name.lower()
            if re.match(r"^(tun|tap|wg|tailscale|nordlynx|ppp|zt)[0-9a-z_.-]*$", name):
                return False
            if (interface / "tun_flags").exists():
                return False
        if shutil.which("nordvpn"):
            status = command("env", "LC_ALL=C", "nordvpn", "status")
            if not re.search(r"^Status:\s*Disconnected\s*$", status, re.MULTILINE):
                return False
    except (OSError, subprocess.SubprocessError):
        return False
    return True


def current_zone():
    return command("timedatectl", "show", "--property=Timezone", "--value")


def detected_zone():
    # The frequent safety probe only checks local VPN state.
    import urllib.request
    from zoneinfo import ZoneInfo, ZoneInfoNotFoundError

    with urllib.request.urlopen("https://ipwho.is/", timeout=8) as response:
        body = response.read(65537)
    if len(body) > 65536:
        return ""
    payload = json.loads(body)
    if not isinstance(payload, dict) or payload.get("success") is not True:
        return ""
    timezone = payload.get("timezone")
    zone = timezone.get("id") if isinstance(timezone, dict) else None
    if not isinstance(zone, str) or not re.fullmatch(r"[A-Za-z0-9_+\-/]+", zone):
        return ""
    try:
        ZoneInfo(zone)
    except (ZoneInfoNotFoundError, ValueError):
        return ""
    return zone


def checked_zone():
    if not vpn_absent():
        return None
    zone = detected_zone()
    if not zone:
        return None
    # A VPN can connect while the HTTP request is running.
    return zone if vpn_absent() else None


def main():
    action = sys.argv[1] if len(sys.argv) > 1 else ""
    if action == "safe":
        print(json.dumps({"safe": vpn_absent()}))
        return
    if action not in ("check", "apply"):
        raise ValueError("usage: timezone-suggestion check|safe|apply <zone> <current>")
    zone = checked_zone()
    if zone is None:
        print(json.dumps({"safe": False}))
        return
    current = current_zone()
    if action == "check":
        print(json.dumps({"safe": True, "zone": zone, "current": current}))
        return
    if len(sys.argv) != 4 or zone != sys.argv[2] or current != sys.argv[3]:
        print(json.dumps({"safe": True, "error": "The suggested or current timezone changed. Check again."}))
        return
    if not vpn_absent():
        print(json.dumps({"safe": False}))
        return
    try:
        command("timedatectl", "set-timezone", zone, timeout=45)
        if current_zone() != zone:
            raise RuntimeError("The system did not confirm the new timezone.")
    except (OSError, subprocess.SubprocessError, RuntimeError):
        print(json.dumps({"safe": True, "error": "Could not change the system timezone. Check authorization."}))
        return
    print(json.dumps({"safe": True, "applied": zone}))


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, KeyError, subprocess.SubprocessError):
        print(json.dumps({"safe": False}))
