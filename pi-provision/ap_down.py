#!/usr/bin/env python3
"""Tear down the provisioning hotspot."""

from common import AP_CONN, run


if __name__ == "__main__":
    run(["nmcli", "connection", "delete", AP_CONN], timeout=25)
    run(["nmcli", "device", "disconnect", "wlan0"], timeout=20)
