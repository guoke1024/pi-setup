#!/usr/bin/env python3
"""Bring up the provisioning hotspot via NetworkManager (AP mode + shared IPv4)."""

import sys
import time

from common import AP_CONN, AP_IP, WLAN, ap_ssid, ensure_dirs, run


def main():
    ensure_dirs()
    ssid = ap_ssid()

    run(["rfkill", "unblock", "wifi"], timeout=15)
    run(["nmcli", "radio", "wifi", "on"], timeout=20)

    # Remove any stale profile with the same name.
    run(["nmcli", "connection", "delete", AP_CONN], timeout=20)

    rc, out = run([
        "nmcli", "connection", "add", "type", "wifi",
        "con-name", AP_CONN, "ifname", WLAN,
        "ssid", ssid,
        "802-11-wireless.mode", "ap",
        "802-11-wireless.band", "bg",
        "802-11-wireless.channel", "6",
        "ipv4.method", "shared",
        "ipv4.addresses", AP_IP + "/24",
        "ipv6.method", "disabled",
        "connection.autoconnect", "no",
    ], timeout=30)
    if rc != 0:
        print(out, file=sys.stderr)
        sys.exit(1)

    rc, out = run(["nmcli", "--wait", "30", "connection", "up", AP_CONN], timeout=45)
    if rc != 0:
        print(out, file=sys.stderr)
        sys.exit(1)

    for _ in range(10):
        rc, out = run(["nmcli", "-t", "-f", "NAME", "connection", "show", "--active"], timeout=15)
        if AP_CONN in out.splitlines():
            return
        time.sleep(0.5)
    print("AP did not become active:\n" + out, file=sys.stderr)
    sys.exit(1)


if __name__ == "__main__":
    main()
