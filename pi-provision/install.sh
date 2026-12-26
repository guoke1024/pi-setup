#!/usr/bin/env bash
set -euo pipefail

if [ "$(id -u)" -ne 0 ]; then
  echo "请使用 root 权限运行：sudo bash $0"
  exit 1
fi

SRC_DIR="$(cd "$(dirname "$0")" && pwd)"
APP_DIR="/opt/pi-setup"
CONF_DIR="/etc/pi-setup"
STATE_DIR="/var/lib/pi-setup"
NM_DNS_DIR="/etc/NetworkManager/dnsmasq-shared.d"

echo "[1/5] 检查运行环境…"
if ! command -v nmcli >/dev/null 2>&1; then
  echo "没有找到 nmcli（NetworkManager）。这个脚本需要 Raspberry Pi OS Bookworm/Trixie 且 NetworkManager 已启用。"
  exit 1
fi
if [ ! -d /sys/class/net/wlan0 ]; then
  echo "没有找到 wlan0。这个脚本需要带板载 WiFi 的树莓派（无线网卡名为 wlan0）。"
  exit 1
fi

if ! command -v dnsmasq >/dev/null 2>&1; then
  echo "[2/5] 安装 dnsmasq-base…"
  apt-get update -y
  DEBIAN_FRONTEND=noninteractive apt-get install -y dnsmasq-base
else
  echo "[2/5] dnsmasq 已存在，跳过安装。"
fi

echo "[3/5] 复制程序文件…"
# 如果当前正通过配网热点连接，停掉它会断开当前 SSH；这种情况先保留，重启后生效
if nmcli -t -f NAME connection show --active 2>/dev/null | grep -qx 'pi-setup-ap'; then
  echo "当前通过配网热点连接：保留热点服务运行，重启树莓派后新代码生效。"
else
  systemctl stop pi-setup-ap.service pi-setup-portal.service 2>/dev/null || true
fi
install -d -m 755 "$APP_DIR" "$CONF_DIR" "$STATE_DIR" "$NM_DNS_DIR"
install -m 644 "$SRC_DIR/common.py" "$SRC_DIR/count_boot.py" "$SRC_DIR/boot.py" \
               "$SRC_DIR/ap_up.py" "$SRC_DIR/ap_down.py" "$SRC_DIR/portal.py" \
               "$SRC_DIR/portal.html" "$APP_DIR/"
install -m 644 "$SRC_DIR/90-pi-setup-dnsmasq.conf" "$NM_DNS_DIR/pi-setup.conf"
install -m 644 "$SRC_DIR/pi-setup-early.service" "$SRC_DIR/pi-setup-boot.service" \
               "$SRC_DIR/pi-setup-ap.service" "$SRC_DIR/pi-setup-portal.service" \
               /etc/systemd/system/

# 防止空文件（传输/解压异常会留下 0 字节文件）
for f in common.py count_boot.py boot.py ap_up.py ap_down.py portal.py portal.html; do
  if [ ! -s "$APP_DIR/$f" ]; then
    echo "安装失败：$APP_DIR/$f 为空（0 字节），tar 没有正确传到树莓派。请重新 scp 并核对 sha256。"
    exit 1
  fi
done
for f in pi-setup-early.service pi-setup-boot.service pi-setup-ap.service pi-setup-portal.service; do
  if [ ! -s "/etc/systemd/system/$f" ]; then
    echo "安装失败：/etc/systemd/system/$f 为空（0 字节），请重新 scp 并核对 sha256。"
    exit 1
  fi
done

# 热点名称：PiSetup-<wlan0 MAC 后 4 位十六进制>
MAC="$(tr -d ':\n' < /sys/class/net/wlan0/address | tr 'a-f' 'A-F')"
SUFFIX="${MAC: -4}"
echo "PiSetup-${SUFFIX}" > "$CONF_DIR/ap_ssid"
chmod 644 "$CONF_DIR/ap_ssid"

# 计数清零（644 方便普通用户用 cat 查看）
echo 0 > "$STATE_DIR/count"
chmod 644 "$STATE_DIR/count"
: > "$STATE_DIR/history.log"
chmod 644 "$STATE_DIR/history.log"

# 不要删除 pi-setup-wifi：它可能正是树莓派当前连着的 WiFi（配网门户创建的连接），
# 删掉会立即断网。pi-setup-ap 由 ap_up.py 每次启动热点时自行删除重建，这里也不动它。

echo "[4/5] 启用开机服务…"
systemctl daemon-reload
# 如果之前因为空文件被 systemd 当成 masked，先去掉屏蔽
systemctl unmask pi-setup-early.service pi-setup-boot.service \
                pi-setup-ap.service pi-setup-portal.service 2>/dev/null || true
systemctl enable pi-setup-early.service pi-setup-boot.service
systemctl disable pi-setup-ap.service pi-setup-portal.service 2>/dev/null || true
sync

echo "[5/5] 安装完成。"
echo "热点名称: PiSetup-${SUFFIX}"
echo "自动配网：树莓派开机后 60 秒内连不上任何 WiFi/有线网络时，会自动打开上面的热点。"
echo "手动触发（已连网时重新配网）：上电，等绿色指示灯开始闪烁后再数约 10 秒拔电，重复两次；第三次上电等约 15–20 秒看热点。"
