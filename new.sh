# 3) sing-box 客户端模板：删掉 VLESS outbound，并移除所有指向它的选择项。
sub_once(
    r'^    \{\n      "type": "vless",\n      "tag": "sing-box-reality",.*?^    \},\n(?=    \{\n\s+"type": "hysteria2")',
    "",
    "sing-box 客户端 VLESS outbound",
)
remove_exact('        "sing-box-reality",\n', "sing-box 客户端选择组中的 Reality 引用", expected=5)

# 4) 修改配置函数：保留原 HY2 端口、证书域名和证书路径修改逻辑，去掉 Reality 部分。
new_modify_function = '''modify_singbox() {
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
    read -p "请输入证书key路径 (默认: $hy_current_key): " hy_key
    hy_key=${hy_key:-$hy_current_key}
    jq --arg hy_port "$hy_port" \\
    --arg hy_cert "$hy_cert" \\
    --arg hy_key "$hy_key" \\
    '
    (.inbounds[] | select(.tag == "hy2-in") | .listen_port) |= ($hy_port | tonumber) |
    (.inbounds[] | select(.tag == "hy2-in") | .tls.certificate_path) |= $hy_cert |
    (.inbounds[] | select(.tag == "hy2-in") | .tls.key_path) |= $hy_key
    ' /root/sbox/sbconfig_server.json > /root/sbox/sbconfig_server.temp && mv /root/sbox/sbconfig_server.temp /root/sbox/sbconfig_server.json

    sed -i "s/HY_SERVER_NAME='.*'/HY_SERVER_NAME='$hy_domain'/" /root/sbox/config
    reload_singbox
}
'''
sub_once(
    r"^modify_singbox\(\) \{\n.*?^\}\n",
    new_modify_function,
    "modify_singbox 函数",
)

# 5) 首次安装：删除 Reality 密钥、UUID、端口和伪装域名提示，只保留 HY2 初始化。
sub_once(
    r'^warning "开始配置VISION_REALITY\.\.\."\n.*?^# hysteria2\n',
    "# hysteria2\n",
    "首次安装的 VLESS/Reality 初始化步骤",
)
remove_exact(
    "# Reality\nPUBLIC_KEY='$public_key'\n",
    "配置文件中的 Reality 公钥字段",
)

# 6) 服务端配置 JSON：删除 VLESS inbound，保留原 HY2 inbound 和其他配置。
sub_once(
    r'^    \{\n      "sniff": true,\n      "sniff_override_destination": true,\n      "type": "vless",.*?^    \},\n(?=    \{\n        "sniff": true,\n        "sniff_override_destination": true,\n        "type": "hysteria2")',
    "",
    "服务端 JSON 中的 VLESS inbound",
)

# 7) 保留原 mianyang 菜单快捷入口，但让它重新打开这份删减后的本地脚本，
#    避免快捷入口又下载未修改的多协议版本。
old_shortcut = r"bash <(curl -fsSL https://github.com/vveg26/sing-box-reality-hysteria2/raw/main/install.sh) \$1"
new_shortcut = r"bash /root/install-hy2.sh \$1"
if text.count(old_shortcut) != 1:
    raise SystemExit("修改中止：原 mianyang 快捷入口调用未唯一匹配；原文件未覆盖。")
text = text.replace(old_shortcut, new_shortcut, 1)

# 最终检查：不能留下 VLESS 类型、节点链接或标签引用。
for forbidden in ("vless://", '"type": "vless"', '"tag": "vless-in"', "vless-in", "sing-box-reality", "reality_port", "reality_uuid", "reality_server_name", "PUBLIC_KEY="):
    if forbidden in text:
        raise SystemExit(f"修改中止：仍发现 VLESS/Reality 残留标记 {forbidden!r}；原文件未覆盖。")

if text == original:
    raise SystemExit("修改中止：源文件没有发生任何变化。")

out.write_text(text, encoding="utf-8")

# 输出差异文件，便于核对：原脚本其余部分保持原样。
diff_path = out.with_suffix(out.suffix + ".diff")
diff_path.write_text(
    "".join(difflib.unified_diff(
        original.splitlines(keepends=True),
        text.splitlines(keepends=True),
        fromfile="install.sh.original",
        tofile=str(out),
    )),
    encoding="utf-8",
)

print(f"已生成：{out}")
print(f"差异记录：{diff_path}")
print(f"原文件行数：{len(original.splitlines())}；修改后行数：{len(text.splitlines())}")
PY

python3 "$PATCHER" "$ORIGINAL" "$OUTPUT"
chmod 700 "$OUTPUT"

if ! bash -n "$OUTPUT"; then
  echo 'Bash 语法检查失败，输出文件请勿运行。' >&2
  exit 1
fi

if grep -Eiq 'vless://|"type"[[:space:]]*:[[:space:]]*"vless"|vless-in|sing-box-reality|reality_port|reality_uuid|reality_server_name|PUBLIC_KEY=' "$OUTPUT"; then
  echo '检查失败：输出脚本仍含 VLESS/Reality 专属引用，请查看脚本，不要运行。' >&2
  exit 1
fi

echo
echo '完成：已保留原脚本其他功能，仅移除 VLESS/Reality 专属配置。'
echo "运行命令：bash $OUTPUT"
echo '快捷菜单仍使用 mianyang，并会重新调用这份本地修改版。'
echo "原版备份：$ORIGINAL"
echo "差异文件：$OUTPUT.diff"
