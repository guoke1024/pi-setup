#!/usr/bin/env python3
"""Boot decision.

- The boot counter is increased on every boot by pi-setup-early.service.
- When it reaches 3 (two short boots, then a third boot, each within RESET_AFTER
  seconds), start the provisioning hotspot and captive portal immediately.
- Otherwise this was a normal boot: wait for a WiFi or Ethernet connection. If
  no network comes up within AUTO_AP_AFTER seconds (e.g. the known WiFi is gone
  or the hotspot is off), start the provisioning hotspot automatically.
- If a network is up, clear the boot counter after RESET_AFTER seconds so a
  failed trigger attempt can simply be retried.
"""

import subprocess
import time

from common import ensure_dirs, log_history, read_count, run, write_count

RESET_AFTER = 30
AUTO_AP_AFTER = 60


def log(msg):
    print(f"[pi-setup-boot] {msg}", flush=True)
    log_history(f"boot: {msg}")


def start_setup():
    rc = subprocess.call(["systemctl", "start", "pi-setup-ap.service", "pi-setup-portal.service"])
    log(f"systemctl start ap/portal returned {rc}")


def network_up():
    """True if wlan0 or eth0 is connected (NetworkManager state starts with 'connected')."""
    rc, out = run(["nmcli", "-t", "-f", "DEVICE,STATE", "device"], timeout=15)
    if rc != 0:
        return False
    for line in out.splitlines():
        parts = line.split(":", 1)
        if len(parts) == 2 and parts[0] in ("wlan0", "eth0") and parts[1].startswith("connected"):
            return True
    return False


def main():
    ensure_dirs()
    n = read_count()
    log(f"boot: count={n}")
    if n >= 3:
        log("quick-power-cycle trigger -> starting setup hotspot")
        start_setup()
        return
    deadline = time.monotonic() + AUTO_AP_AFTER
    while time.monotonic() < deadline:
        if network_up():
            break
        time.sleep(1)
    else:
        log("no network after boot -> starting setup hotspot (auto fallback)")
        start_setup()
        return
    time.sleep(RESET_AFTER)
    if read_count() == n:
        log("up long enough -> reset counter to 0")
        write_count(0)


if __name__ == "__main__":
    main()
