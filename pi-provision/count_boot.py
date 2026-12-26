#!/usr/bin/env python3
"""Increment the boot counter as early as possible on every boot."""

from common import log_history, read_count, write_count


if __name__ == "__main__":
    n = read_count() + 1
    write_count(n)
    print(f"[pi-setup-early] boot counter -> {n}", flush=True)
    log_history(f"early: counter -> {n}")
