#!/usr/bin/env bash
set -euo pipefail

SOURCE_URL='https://raw.githubusercontent.com/ca0p/sing-box-reality-hysteria2/main/install.sh'
ORIGINAL='/root/install-original.sh'
OUTPUT='/root/install-hy2.sh'

if [[ "${EUID:-$(id -u)}" -ne 0 ]]; then
  echo '请使用 root 用户运行：sudo bash make-hy2-only.sh' >&2
  exit 1
fi
if ! command -v curl >/dev/null 2>&1; then
  echo '缺少 curl，请先安装 curl。' >&2
  exit 1
fi
if ! command -v python3 >/dev/null 2>&1; then
  echo '缺少 python3，请先安装 python3。' >&2
  exit 1
fi

curl -fsSL "$SOURCE_URL" -o "$ORIGINAL"

python3 - "$ORIGINAL" "$OUTPUT" <<'PY'
from pathlib import Path
import re
import subprocess
import sys

src_path = Path(sys.argv[1])
out_path = Path(sys.argv[2])
text = src_path.read_text(encoding="utf-8")


def sub_once(pattern: str, replacement: str, label: str, flags: int = 0) -> None:
    global text
    text, count = re.subn(pattern, replacement, text, count=1, flags=flags)
    if count != 1:
        raise SystemExit(f"无法安全修改：{label}（匹配次数={count}，未输出文件）")


def replace_once(old: str, new: str, label: str) -> None:
    global text
    count = text.count(old)
    if count != 1:
        raise SystemExit(f"无法安全修改：{label}（匹配次数={count}，未输出文件）")
    text = text.replace(old, new, 1)


# 1) Remove the VLESS/Reality share-link section, leaving the HY2 output intact.
replace_once(
    '  public_key=$(grep -o "PUBLIC_KEY=\'[^\']*\'" /root/sbox/config | awk -F"\'" \'{print $2}\')\n',
    '',
    '客户端配置中的 Reality 公钥读取行',
)
sub_once(
    r'(?ms)^  reality_port=.*?^  # hy2\n',
    '  # hy2\n',
    '客户端配置中的 Reality 分享信息',
)

# 2) Remove the Reality proxy and its entries from the Clash Meta profile.
sub_once(
    r'(?ms)^  - name: Reality\n.*?(?=^  - name: Hysteria2\n)',
    '',
    'Clash Meta Reality 节点',
)
text, removed = re.subn(r'(?m)^\s*- Reality\n', '', text)
if removed < 2:
    raise SystemExit(f"无法安全修改：Clash Meta 的 Reality 节点引用（仅找到 {removed} 处）")

# 3) Remove the VLESS outbound and its references from the sing-box client profile.
text, removed = re.subn(r'(?m)^\s*"sing-box-reality",\n', '', text)
if removed < 4:
    raise SystemExit(f"无法安全修改：sing-box 客户端 Reality 出站引用（仅找到 {removed} 处）")
sub_once(
    r'(?ms)^    \{\n      "type": "vless",\n      "tag": "sing-box-reality",.*?^    \},\n',
    '',
    'sing-box 客户端 VLESS/Reality 出站对象',
)

# 4) Keep the existing HY2 port/certificate editor; remove only Reality editing.
new_modify = r'''modify_singbox(){
    echo ""
    warning "开始修改hysteria2端口号"
    echo ""
    hy_current_port=$(jq -r '.inbounds[] | select(.tag == "hy2-in") | .listen_port' /root/sbox/sbconfig_server.json)
    hy_port=$(modify_port "$hy_current_port" "HYSTERIA2")
    info "生成的端口号为: $hy_port"
    info "修改hysteria2应用证书路径"
    hy_current_cert=$(jq -r '.inbounds[] | select(.tag == "hy2-in") | .tls.certificate_path' /root/sbox/sbconfig_server.json)
    hy_current_key=$(jq -r '.inbounds[] | select(.tag == "hy2-in") | .tls.key_path' /root/sbox/sbconfig_server.json)
    hy_current_domain=$(grep -o "HY_SERVER_NAME='[^']*'" /root/sbox/config | awk -F"'" '{print $2}')
    read -p "请输入证书域名 (默认: $hy_current_domain): " hy_domain
    hy_domain=${hy_domain:-$hy_current_domain}
    read -p "请输入证书cert路径 (默认: $hy_current_cert): " hy_cert
    hy_cert=${hy_cert:-$hy_current_cert}
