#!/usr/bin/env python3
"""Boot decision.

- The boot counter is increased on every boot by pi-setup-early.service.
- When it reaches 3 (two short boots, then a third boot, each within RESET_AFTER
  seconds), start the provisioning hotspot and captive portal immediately.
- Otherwise this was a normal boot: after RESET_AFTER seconds the counter is
  cleared to 0, so a failed trigger attempt can be retried quickly.
"""

import subprocess
import time

from common import ensure_dirs, log_history, read_count, write_count

RESET_AFTER = 30


def log(msg):
    print(f"[pi-setup-boot] {msg}", flush=True)
    log_history(f"boot: {msg}")


def start_setup():
    rc = subprocess.call(["systemctl", "start", "pi-setup-ap.service", "pi-setup-portal.service"])
    log(f"systemctl start ap/portal returned {rc}")


def main():
    ensure_dirs()
    n = read_count()
    log(f"boot: count={n}")
    if n >= 3:
        log("quick-power-cycle trigger -> starting setup hotspot")
        start_setup()
        return
    time.sleep(RESET_AFTER)
    if read_count() == n:
        log("up long enough -> reset counter to 0")
        write_count(0)


if __name__ == "__main__":
    main()
