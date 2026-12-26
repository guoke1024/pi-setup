#!/usr/bin/env python3
"""Captive portal web server for Pi Setup provisioning.

GET  /              -> portal page
GET  /api/status    -> JSON state
POST /api/connect   -> {ssid, password, hidden}; starts WiFi switch in background
Any other GET       -> 302 to http://192.168.4.1/ (captive portal trigger)
"""

import json
import os
import subprocess
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

from common import (BASE, AP_IP, STATE_JSON, WIFI_CONN, ap_ssid, ensure_dirs,
                    run, write_count)

PORT = 80
LOCK = threading.Lock()
STATE = {"state": "idle", "message": "", "ssid": ""}


def set_state(state, message, ssid=None):
    global STATE
    with LOCK:
        STATE = {"state": state, "message": message, "ssid": ssid or ""}
    try:
        with open(STATE_JSON, "w", encoding="utf-8") as f:
            json.dump(STATE, f, ensure_ascii=False)
    except OSError:
        pass


def get_state():
    with LOCK:
        d = dict(STATE)
    d["ap_ssid"] = ap_ssid()
    return d


def try_begin_connecting(ssid):
    """Atomically move to 'connecting' unless another attempt is running."""
    global STATE
    with LOCK:
        if STATE["state"] == "connecting":
            return False
        STATE = {"state": "connecting", "message": "正在连接…", "ssid": ssid}
        return True


def valid_ssid(s):
    if not isinstance(s, str):
        return False
    try:
        b = s.encode("utf-8")
    except UnicodeEncodeError:
        return False
    return 1 <= len(b) <= 32 and not any(c < 32 or c == 127 for c in b)


def valid_password(p):
    if p == "":
        return True
    if not isinstance(p, str):
        return False
    try:
        b = p.encode("utf-8")
    except UnicodeEncodeError:
        return False
    if len(b) == 64 and all(ch in "0123456789abcdefABCDEF" for ch in p):
        return True
    return 8 <= len(b) <= 63 and not any(c < 32 or c == 127 for c in b)


def connect_worker(ssid, password, hidden):
    out = ""
    rc = 1
    try:
        set_state("connecting", "正在关闭热点，切换到「%s」…" % ssid, ssid)
        run(["systemctl", "stop", "pi-setup-ap.service"], timeout=30)
        time.sleep(1.0)

        run(["nmcli", "connection", "delete", WIFI_CONN], timeout=20)
        run(["nmcli", "device", "disconnect", "wlan0"], timeout=20)

        args = ["nmcli", "connection", "add", "type", "wifi",
                "con-name", WIFI_CONN, "ifname", "wlan0",
                "ssid", ssid,
                "802-11-wireless.hidden", "yes" if hidden else "no",
                "connection.autoconnect", "yes",
                "connection.autoconnect-priority", "100"]
        if password:
            args += ["wifi-sec.key-mgmt", "wpa-psk", "wifi-sec.psk", password]
        rc, out = run(args, timeout=30)
        if rc == 0:
            run(["nmcli", "device", "wifi", "rescan", "ifname", "wlan0"], timeout=20)
            time.sleep(3.0)
            rc, out = run(["nmcli", "--wait", "45", "connection", "up", WIFI_CONN], timeout=60)
            if rc == 0:
                vrc, vout = run(["nmcli", "-t", "-f", "GENERAL.STATE,GENERAL.CONNECTION",
                                 "device", "show", "wlan0"], timeout=15)
                if ("GENERAL.CONNECTION:" + WIFI_CONN) not in vout:
                    rc = 1
                    out = vout

        if rc != 0:
            last = out.strip().splitlines()[-1] if out.strip() else "未知错误"
            run(["nmcli", "connection", "delete", WIFI_CONN], timeout=20)
            subprocess.call(["systemctl", "start", "pi-setup-ap.service"])
            set_state("failed", "连接失败，请检查 WiFi 名称、密码和信号后重试。（%s）" % last[:160], ssid)
            return

        write_count(0)
        set_state("success", "已连接「%s」，树莓派将重启并自动连上该 WiFi，热点会关闭。" % ssid, ssid)
        time.sleep(2.0)
        subprocess.call(["systemctl", "reboot"])
    except Exception as e:
        try:
            run(["nmcli", "connection", "delete", WIFI_CONN], timeout=20)
            subprocess.call(["systemctl", "start", "pi-setup-ap.service"])
        except Exception:
            pass
        set_state("failed", "连接出错：%s" % e, ssid)


class Handler(BaseHTTPRequestHandler):
    server_version = "PiSetup/1.0"

    def log_message(self, fmt, *args):
        try:
            sys.stdout.write("%s - %s\n" % (self.address_string(), fmt % args))
            sys.stdout.flush()
        except Exception:
            pass

    def _client_ok(self):
        addr = self.client_address[0]
        return addr.startswith("192.168.4.") or addr in ("127.0.0.1", "::1")

    def _send(self, code, body, ctype="text/html; charset=utf-8", extra=None):
        if isinstance(body, str):
            body = body.encode("utf-8")
        self.send_response(code)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        if extra:
            for k, v in extra.items():
                self.send_header(k, v)
        self.end_headers()
        try:
            self.wfile.write(body)
        except Exception:
            pass

    def do_GET(self):
        if not self._client_ok():
            self._send(403, "Forbidden", "text/plain; charset=utf-8")
            return
        path = self.path.split("?", 1)[0]
        if path == "/api/status":
            self._send(200, json.dumps(get_state(), ensure_ascii=False),
                       "application/json; charset=utf-8")
            return
        if path in ("/", "/index.html"):
            try:
                with open(os.path.join(BASE, "portal.html"), "rb") as f:
                    self._send(200, f.read())
            except OSError:
                self._send(500, "portal.html missing", "text/plain; charset=utf-8")
            return
        self._send(302, "", extra={"Location": "http://%s/" % AP_IP})

    def do_POST(self):
        if not self._client_ok():
            self._send(403, "Forbidden", "text/plain; charset=utf-8")
            return
        if self.path.split("?", 1)[0] != "/api/connect":
            self._send(404, "Not found", "text/plain; charset=utf-8")
            return
        try:
            length = int(self.headers.get("Content-Length", "0"))
        except ValueError:
            length = 0
        if length <= 0 or length > 8192:
            self._send(400, json.dumps({"ok": False, "error": "请求无效"}, ensure_ascii=False),
                       "application/json; charset=utf-8")
            return
        try:
            data = json.loads(self.rfile.read(length).decode("utf-8"))
            ssid = data.get("ssid", "")
            password = data.get("password", "")
            hidden = bool(data.get("hidden", False))
        except Exception:
            self._send(400, json.dumps({"ok": False, "error": "请求格式错误"}, ensure_ascii=False),
                       "application/json; charset=utf-8")
            return
        if not valid_ssid(ssid):
            self._send(400, json.dumps({"ok": False, "error": "WiFi 名称无效（1–32 字节）"},
                                       ensure_ascii=False),
                       "application/json; charset=utf-8")
            return
        if not valid_password(password):
            self._send(400, json.dumps({"ok": False, "error": "WiFi 密码无效（应为 8–63 位）"},
                                       ensure_ascii=False),
                       "application/json; charset=utf-8")
            return
        if not try_begin_connecting(ssid):
            self._send(409, json.dumps({"ok": False, "error": "正在连接中，请稍候"},
                                       ensure_ascii=False),
                       "application/json; charset=utf-8")
            return
        threading.Thread(target=connect_worker, args=(ssid, password, hidden),
                         daemon=True).start()
        self._send(200, json.dumps({"ok": True}, ensure_ascii=False),
                   "application/json; charset=utf-8")


def main():
    ensure_dirs()
    set_state("idle", "")
    ThreadingHTTPServer.allow_reuse_address = True
    httpd = ThreadingHTTPServer(("0.0.0.0", PORT), Handler)
    sys.stdout.write("portal listening on 0.0.0.0:%s\n" % PORT)
    sys.stdout.flush()
    httpd.serve_forever()


if __name__ == "__main__":
    main()
