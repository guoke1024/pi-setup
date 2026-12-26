#!/usr/bin/env python3
"""Pi Setup shared helpers."""

import os
import subprocess

BASE = "/opt/pi-setup"
CONF = "/etc/pi-setup"
STATE = "/var/lib/pi-setup"
RUN = "/run/pi-setup"
COUNT_FILE = os.path.join(STATE, "count")
SSID_FILE = os.path.join(CONF, "ap_ssid")
STATE_JSON = os.path.join(RUN, "state.json")
HISTORY_FILE = os.path.join(STATE, "history.log")

AP_CONN = "pi-setup-ap"
WIFI_CONN = "pi-setup-wifi"
AP_IP = "192.168.4.1"
WLAN = "wlan0"


def ensure_dirs():
    for d in (STATE, RUN, CONF):
        os.makedirs(d, exist_ok=True)


def read_count():
    try:
        with open(COUNT_FILE, "r", encoding="utf-8") as f:
            return int(f.read().strip() or "0")
    except (OSError, ValueError):
        return 0


def write_count(n):
    ensure_dirs()
    tmp = COUNT_FILE + ".tmp"
    with open(tmp, "w", encoding="utf-8") as f:
        f.write(str(int(n)) + "\n")
        f.flush()
        os.fsync(f.fileno())
    os.replace(tmp, COUNT_FILE)
    try:
        fd = os.open(STATE, os.O_DIRECTORY)
        try:
            os.fsync(fd)
        finally:
            os.close(fd)
    except OSError:
        pass


def run(cmd, timeout=60):
    """Run command; return (returncode, combined output). Never raises."""
    try:
        p = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                           text=True, timeout=timeout)
        return p.returncode, (p.stdout or "")
    except subprocess.TimeoutExpired as e:
        out = e.output or ""
        if isinstance(out, bytes):
            out = out.decode("utf-8", "replace")
        return 124, out + "\n[timeout]"
    except Exception as e:
        return 1, str(e)


def ap_ssid():
    try:
        with open(SSID_FILE, "r", encoding="utf-8") as f:
            return f.read().strip()
    except OSError:
        return "PiSetup"


def _boot_id():
    try:
        with open("/proc/sys/kernel/random/boot_id", "r", encoding="utf-8") as f:
            return f.read().strip()[:8]
    except OSError:
        return "unknown"


def _uptime():
    try:
        with open("/proc/uptime", "r", encoding="utf-8") as f:
            return float(f.read().split()[0])
    except (OSError, ValueError, IndexError):
        return -1.0


def log_history(msg):
    """Append a line to a persistent log (survives power cuts). Best effort."""
    try:
        ensure_dirs()
        line = f"boot={_boot_id()} uptime={_uptime():.1f}s {msg}\n"
        with open(HISTORY_FILE, "a", encoding="utf-8") as f:
            f.write(line)
            f.flush()
            os.fsync(f.fileno())
    except OSError:
        pass
