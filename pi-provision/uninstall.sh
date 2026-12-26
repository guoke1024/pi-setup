#!/usr/bin/env bash
set -euo pipefail

if [ "$(id -u)" -ne 0 ]; then
  echo "请使用 root 权限运行：sudo bash $0"
  exit 1
fi

systemctl disable --now pi-setup-early.service pi-setup-boot.service 2>/dev/null || true
systemctl stop pi-setup-ap.service pi-setup-portal.service 2>/dev/null || true
systemctl disable pi-setup-ap.service pi-setup-portal.service 2>/dev/null || true

rm -f /etc/systemd/system/pi-setup-early.service \
      /etc/systemd/system/pi-setup-boot.service \
      /etc/systemd/system/pi-setup-ap.service \
      /etc/systemd/system/pi-setup-portal.service
systemctl daemon-reload

rm -rf /opt/pi-setup /etc/pi-setup /var/lib/pi-setup /run/pi-setup
rm -f /etc/NetworkManager/dnsmasq-shared.d/pi-setup.conf

nmcli connection delete pi-setup-ap >/dev/null 2>&1 || true
nmcli connection delete pi-setup-wifi >/dev/null 2>&1 || true

echo "已卸载 Pi Setup。原来的 WiFi 连接配置没有改动。"
