#!/usr/bin/env bash
# Pi Setup 在线安装脚本（树莓派端配网程序）
#
# 用法（在树莓派上，已联网）：
#   curl -fsSL https://raw.githubusercontent.com/guoke1024/pi-setup/main/get.sh | sudo bash
# 或者先下载再运行：
#   curl -fsSLO https://raw.githubusercontent.com/guoke1024/pi-setup/main/get.sh
#   sudo bash get.sh
#
# 可选环境变量（一般不用改）：
#   PI_SETUP_REPO        GitHub 仓库，默认 guoke1024/pi-setup
#   PI_SETUP_URL         直接指定 pi-provision.tar.gz 的下载地址
#   PI_SETUP_SUMS_URL    直接指定 SHA256SUMS 的下载地址
#   PI_SETUP_SKIP_INSTALL=1  只下载 + 校验 + 解压，不执行 install.sh（测试用）
set -euo pipefail

REPO="${PI_SETUP_REPO:-guoke1024/pi-setup}"
URL="${PI_SETUP_URL:-https://github.com/${REPO}/releases/latest/download/pi-provision.tar.gz}"
SUMS_URL="${PI_SETUP_SUMS_URL:-https://github.com/${REPO}/releases/latest/download/SHA256SUMS}"

if [ "${PI_SETUP_SKIP_INSTALL:-0}" != "1" ] && [ "$(id -u)" -ne 0 ]; then
  echo "需要 root 权限，请这样运行：" >&2
  echo "  curl -fsSL https://raw.githubusercontent.com/${REPO}/main/get.sh | sudo bash" >&2
  exit 1
fi

command -v curl >/dev/null 2>&1 || { echo "缺少 curl，先安装：sudo apt-get update && sudo apt-get install -y curl" >&2; exit 1; }
command -v tar >/dev/null 2>&1 || { echo "缺少 tar" >&2; exit 1; }

TMP="$(mktemp -d)"
cleanup() { rm -rf "$TMP"; }
trap cleanup EXIT

echo "[1/3] 下载配网程序..."
curl -fsSL --connect-timeout 15 --retry 2 -o "$TMP/pi-provision.tar.gz" "$URL"

if curl -fsSL --connect-timeout 15 -o "$TMP/SHA256SUMS" "$SUMS_URL" 2>/dev/null; then
  if command -v sha256sum >/dev/null 2>&1; then
    ( cd "$TMP" && grep -E '[[:space:]]pi-provision\.tar\.gz$' SHA256SUMS | sha256sum -c - ) || { echo "SHA256 校验失败，已中止。" >&2; exit 1; }
  fi
else
  echo "未取到 SHA256SUMS，跳过校验。"
fi

echo "[2/3] 解压..."
tar -xzf "$TMP/pi-provision.tar.gz" -C "$TMP"
[ -f "$TMP/pi-provision/install.sh" ] || { echo "压缩包里没有 pi-provision/install.sh" >&2; exit 1; }

if [ "${PI_SETUP_SKIP_INSTALL:-0}" = "1" ]; then
  trap - EXIT
  echo "跳过安装（PI_SETUP_SKIP_INSTALL=1），已解压到：$TMP/pi-provision"
  exit 0
fi

echo "[3/3] 安装..."
bash "$TMP/pi-provision/install.sh"
