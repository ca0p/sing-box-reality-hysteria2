#!/usr/bin/env bash
# HY2-only sing-box installer/manager
# Installs the latest stable sing-box release and creates a Hysteria 2-only server.
# Supported: systemd-based Linux (Debian/Ubuntu, RHEL family, Alpine with systemd).
set -Eeuo pipefail
umask 077

APP_DIR="/etc/sing-box"
CONFIG="$APP_DIR/config.json"
INFO="$APP_DIR/hy2-info.json"
CERT="$APP_DIR/server.crt"
KEY="$APP_DIR/server.key"
UNIT="/etc/systemd/system/sing-box.service"
BIN="/usr/local/bin/sing-box"
MANAGER_DIR="/usr/local/lib/hy2-only"
MANAGER="$MANAGER_DIR/manager.sh"
SHORTCUT="/usr/local/bin/capper"
MARKER="$APP_DIR/.hy2-only-managed"

red(){ printf '\033[31m%s\033[0m\n' "$*"; }
green(){ printf '\033[32m%s\033[0m\n' "$*"; }
yellow(){ printf '\033[33m%s\033[0m\n' "$*"; }

need_root(){
  if [[ ${EUID:-$(id -u)} -ne 0 ]]; then
    red "请使用 root 运行：sudo bash $0"
    exit 1
  fi
}

install_deps(){
  local missing=()
  for c in curl jq openssl tar ss; do
    command -v "$c" >/dev/null 2>&1 || missing+=("$c")
  done
  if ((${#missing[@]} == 0)); then return; fi

  yellow "正在安装依赖..."
  if command -v apt-get >/dev/null 2>&1; then
    apt-get update -y
    apt-get install -y curl jq openssl tar iproute2 ca-certificates
  elif command -v dnf >/dev/null 2>&1; then
    dnf install -y curl jq openssl tar iproute ca-certificates
  elif command -v yum >/dev/null 2>&1; then
    yum install -y curl jq openssl tar iproute ca-certificates
  elif command -v apk >/dev/null 2>&1; then
    apk add --no-cache curl jq openssl tar iproute2 ca-certificates
  else
    red "无法识别包管理器，请手动安装 curl、jq、openssl、tar、ss 后重试。"
    exit 1
  fi
}

check_systemd(){
  if ! command -v systemctl >/dev/null 2>&1; then
    red "此脚本需要 systemd。当前系统未检测到 systemctl。"
    exit 1
  fi
}

get_arch(){
  case "$(uname -m)" in
    x86_64|amd64) echo amd64 ;;
    aarch64|arm64) echo arm64 ;;
    armv7l|armv7) echo armv7 ;;
    *) red "暂不支持的 CPU 架构：$(uname -m)"; return 1 ;;
  esac
}

latest_stable_tag(){
  local json tag
  json="$(curl -fsSL --retry 3 https://api.github.com/repos/SagerNet/sing-box/releases/latest)"
  tag="$(jq -r '.tag_name // empty' <<<"$json")"
  [[ -n "$tag" && "$tag" != "null" ]] || { red "无法从 GitHub 获取 sing-box 最新稳定版版本号。"; return 1; }
  printf '%s' "$tag"
}

download_singbox(){
  # Arguments: destination_path
  local destination="$1" tag version arch package url tmp extracted
  tag="$(latest_stable_tag)"
  version="${tag#v}"
  arch="$(get_arch)"
  package="sing-box-${version}-linux-${arch}"
  url="https://github.com/SagerNet/sing-box/releases/download/${tag}/${package}.tar.gz"
  tmp="$(mktemp -d)"

  yellow "正在下载 sing-box 稳定版 ${tag}（${arch}）..."
  if ! curl -fL --retry 3 "$url" -o "$tmp/sing-box.tar.gz"; then
    rm -rf "$tmp"
    red "下载 sing-box 失败。"
    return 1
  fi
  if ! tar -xzf "$tmp/sing-box.tar.gz" -C "$tmp"; then
    rm -rf "$tmp"
    red "解压 sing-box 压缩包失败。"
