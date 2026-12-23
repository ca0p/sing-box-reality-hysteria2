#!/bin/ba
# Hysteria2 一键脚本（适配 sing-box 最新正式版，2026-12-23 核对：正式版 v1.14.10 / 测试版 v1.15.0-beta.4）
# 安装/更新时自动取 GitHub 最新正式版（可选测试版），API 失败时回退到下面写死的已知正式版，不会卡死。
# 旧配置（1.12 及以前）会在更新/重载时自动迁移到 1.13/1.14 格式，迁移前备份为 sbconfig_server.json.bak-pre114。
# 客户端：Windows / 安卓各一份 sing-box JSON + Clash YAML。安卓官方 sing-box (SFA) 不支持 hysteria2:// 节点链接，
# 只认完整 JSON 的远程配置链接，所以脚本在 VPS 上自带一个带随机 token 的短链服务（systemd），生成 SFA 可直接导入的短链
# 和 sing-box://import-remote-profile 一键导入链接/二维码；hysteria2:// 链接给 NekoBox/v2rayNG 用。不上传第三方服务。


red="\033[31m\033[01m"
green="\033[32m\033[01m"
yellow="\033[33m\033[01m"
reset="\033[0m"
bold="\e[1m"

warning() { echo -e "${red}$*${reset}"; }
error() { warning "$*" && exit 1; }
info() { echo -e "${green}$*${reset}"; }
hint() { echo -e "${yellow}$*${reset}"; }

show_notice() {
    local message="$1"
    local terminal_width=$(tput cols 2>/dev/null || echo 80)
    local line=$(printf "%*s" "$terminal_width" | tr ' ' '*')
    local padding=$(( (terminal_width - ${#message}) / 2 ))
    local padded_message="$(printf "%*s%s" $padding '' "$message")"
    warning "${bold}${line}${reset}"
    echo ""
    warning "${bold}${padded_message}${reset}"
    echo ""
    warning "${bold}${line}${reset}"
}

print_with_delay() {
    text="$1"
    delay="$2"
    for ((i = 0; i < ${#text}; i++)); do
        printf "%s" "${text:$i:1}"
        sleep "$delay"
    done
    echo
}


show_status(){
    singbox_pid=$(pgrep sing-box)
    singbox_status=$(systemctl is-active sing-box)
    if [ "$singbox_status" == "active" ]; then
        cpu_usage=$(ps -p $singbox_pid -o %cpu | tail -n 1)
        memory_usage_mb=$(( $(ps -p "$singbox_pid" -o rss | tail -n 1) / 1024 ))

        p_latest_version_tag=$(latest_singbox_tag true)
        latest_version_tag=$(latest_singbox_tag false)

        latest_version=${latest_version_tag#v}  # Remove 'v' prefix from version number
        p_latest_version=${p_latest_version_tag#v}  # Remove 'v' prefix from version number

        iswarp=$(grep '^WARP_ENABLE=' /root/sbox/config | cut -d'=' -f2)
        hyhop=$(grep '^HY_HOPPING=' /root/sbox/config | cut -d'=' -f2)

        warning "SING-BOX服务状态信息:"
        hint "========================="
        info "状态: 运行中"
        info "CPU 占用: $cpu_usage%"
        info "内存 占用: ${memory_usage_mb}MB"
        info "singbox测试版最新版本: $p_latest_version"
        info "singbox正式版最新版本: $latest_version"
        info "singbox当前版本(输入4管理切换): $(/root/sbox/sing-box version 2>/dev/null | awk '/version/{print $NF}')"
        info "warp流媒体解锁(输入6管理): $(if [ "$iswarp" == "TRUE" ]; then echo "开启"; else echo "关闭"; fi)"
        info "hy2端口跳跃(输入7管理): $(if [ "$hyhop" == "TRUE" ]; then echo "开启"; else echo "关闭"; fi)"
        hint "========================="
    else
        warning "SING-BOX 未运行！"
    fi

}

install_pkgs() {
  # Install qrencode, jq, and iptables if not already installed
  local pkgs=("qrencode" "jq" "iptables" "curl" "openssl" "python3")
  for pkg in "${pkgs[@]}"; do
    if command -v "$pkg" &> /dev/null; then
      hint "$pkg 已经安装"
    else
      hint "开始安装 $pkg..."
      if command -v apt &> /dev/null; then
        sudo apt update > /dev/null 2>&1 && sudo apt install -y "$pkg" > /dev/null 2>&1
      elif command -v yum &> /dev/null; then
        sudo yum install -y "$pkg"
      elif command -v dnf &> /dev/null; then
        sudo dnf install -y "$pkg"
      else
        error "Unable to install $pkg. Please install it manually and rerun the script."
      fi
      hint "$pkg 安装成功"
    fi
  done
}

# sing-box 最新版适配（1.14+）
SINGBOX_FALLBACK_TAG="v1.14.10"
SINGBOX_FALLBACK_PRERELEASE_TAG="v1.15.0-beta.4"
SCRIPT_URL="https://github.com/ca0p/sing-box-reality-hysteria2/raw/main/oi.sh"
SBOX_DIR="/root/sbox"
SBOX_CONFIG="/root/sbox/sbconfig_server.json"

# 取最新版本 tag：$1=false 正式版 / true 测试版；API 失败或格式不对时回退到已知版本
latest_singbox_tag() {
    local prerelease="${1:-false}" tag=""
    tag=$(curl -fsSL --max-time 15 "https://api.github.com/repos/SagerNet/sing-box/releases?per_page=30" 2>/dev/null \
        | jq -r --argjson pre "$prerelease" '[.[] | select(.prerelease == $pre)][0].tag_name // empty' 2>/dev/null)
    if [[ "$tag" =~ ^v[0-9]+\.[0-9]+\.[0-9]+([-.][0-9A-Za-z.-]+)?$ ]]; then
        echo "$tag"
    elif [ "$prerelease" = "true" ]; then
        echo "$SINGBOX_FALLBACK_PRERELEASE_TAG"
    else
        echo "$SINGBOX_FALLBACK_TAG"
    fi
}

# WARP reserved：旧格式是 base64 字符串（如 XiBe），1.13+ endpoint 里必须是字节数组（如 [92,33,30]）
reserved_to_json() {
    local out
    out=$(printf '%s' "$1" | base64 -d 2>/dev/null | od -An -tu1 | awk '{printf "["; for (i=1;i<=NF;i++) printf "%s%s", (i>1?",":""), $i; printf "]"}')
    [ -n "$out" ] && [ "$out" != "[]" ] && echo "$out" || echo "[0,0,0]"
}

# 把旧版服务端配置迁移到 sing-box 1.13/1.14 格式（幂等，新格式再跑不变）
# 迁移内容：inbound sniff 字段删除改 route sniff 动作；block/dns 特殊出站删除改 reject/hijack-dns；
# wireguard 出站改 endpoints；direct 的 domain_strategy 改 domain_resolver、override_* 改路由规则 route-options；
# rule-set 的 download_detour 改 http_clients + default_http_client；dns independent_cache 删除。
migrate_server_config() {
    [ -f "$SBOX_CONFIG" ] || return 0
    command -v jq >/dev/null 2>&1 || return 0
    local doko_address doko_port wg_reserved_str wg_reserved_json tmp
    doko_address=$(jq -r '.outbounds[]? | select(.tag=="doko") | .override_address // empty' "$SBOX_CONFIG" 2>/dev/null)
    doko_port=$(jq -r '.outbounds[]? | select(.tag=="doko") | .override_port // empty' "$SBOX_CONFIG" 2>/dev/null)
    if [ -n "$doko_address" ] && [ -n "$doko_port" ]; then
        printf '%s %s\n' "$doko_address" "$doko_port" > "$SBOX_DIR/doko_target"
        chmod 600 "$SBOX_DIR/doko_target" 2>/dev/null || true
    elif [ -f "$SBOX_DIR/doko_target" ]; then
        read -r doko_address doko_port < "$SBOX_DIR/doko_target" || true
    fi
    wg_reserved_str=$(jq -r '.outbounds[]? | select(.type=="wireguard") | .reserved // empty' "$SBOX_CONFIG" 2>/dev/null)
    if [ -n "$wg_reserved_str" ]; then
        wg_reserved_json=$(reserved_to_json "$wg_reserved_str")
    else
        wg_reserved_json="[0,0,0]"
    fi
    tmp=$(mktemp)
    if jq --arg doko_address "${doko_address:-}" --argjson doko_port "${doko_port:-0}" \
          --argjson wg_reserved "$wg_reserved_json" '
        (.inbounds //= []) | (.outbounds //= [])
        | .inbounds |= map(del(.sniff, .sniff_override_destination, .domain_strategy))
        | (first(.outbounds[] | select(.type=="wireguard")) // null) as $wg
        | if $wg != null and ((.endpoints // []) | any(.tag == $wg.tag) | not) then
              .endpoints = ((.endpoints // []) + [{
                  type: "wireguard", tag: $wg.tag,
                  address: ($wg.local_address // $wg.address // []),
                  private_key: $wg.private_key,
                  mtu: ($wg.mtu // 1280),
                  peers: [{
                      address: $wg.server, port: $wg.server_port,
                      public_key: $wg.peer_public_key,
                      allowed_ips: ["0.0.0.0/0", "::/0"],
                      reserved: $wg_reserved
                  }]
              }])
          else . end
        | .outbounds |= map(select(.type != "block" and .type != "dns" and .type != "wireguard"))
        | (first(.route.rules[]? | .outbound // empty | select(startswith("warp-"))) // "warp-IPv6-prefer-out") as $active_warp
        | (first(.outbounds[] | select(.tag == $active_warp) | .domain_strategy) // "prefer_ipv6") as $warp_strategy
        | .outbounds |= map(select((.tag // "") | startswith("warp-") | not))
        | if ((.endpoints // []) | any(.tag == "wireguard-out")) then
              .dns = ((.dns // {}) + {strategy: $warp_strategy, final: "local-dns"})
          else . end
        | .outbounds |= map(
              if .domain_strategy then
                  .domain_resolver = {server: "local-dns", strategy: .domain_strategy} | del(.domain_strategy)
              else . end
              | if .tag == "doko" then del(.override_address, .override_port, .proxy_protocol) else . end)
        | .route = (.route // {})
        | .route.rules = ([{action: "sniff"}] + ((.route.rules // [])
              | map(select(.action != "sniff"))
              | map(
                  if (.outbound // "") | startswith("warp-") then .outbound = "wireguard-out"
                  elif .outbound == "block" then del(.outbound) + {action: "reject"}
                  elif .outbound == "dns-out" or .outbound == "dns" then del(.outbound) + {action: "hijack-dns"}
                  else . end
                  | if .outbound == "doko" and $doko_address != "" then
                        .override_address = $doko_address | .override_port = $doko_port
                    elif .outbound then del(.override_address, .override_port)
                    else . end)))
        | .outbounds |= map(if .tag == "direct" and (.domain_resolver | not)
                            then .domain_resolver = {server: "local-dns"} else . end)
        | .route.final = (if ((.route.final // "direct") | startswith("warp-")) then "wireguard-out"
                          else (.route.final // "direct") end)
        | if ((.route.rule_set // []) | length) > 0 then
              .http_clients = (if ((.http_clients // []) | any(.tag == "direct-http")) then .http_clients
                               else ((.http_clients // []) + [{tag: "direct-http", detour: "direct"}]) end)
              | .route.default_http_client = (.route.default_http_client // "direct-http")
              | .route.rule_set |= map(del(.download_detour) | .http_client = (.http_client // "direct-http"))
          else . end
        | if (.outbounds | any(.domain_resolver)) or ((.endpoints // []) | length) > 0
             or ((.route.rule_set // []) | length) > 0 then
              .dns = (.dns // {})
              | .dns.servers = (if ((.dns.servers // []) | any(.tag == "local-dns")) then .dns.servers
                                else ((.dns.servers // []) + [{type: "local", tag: "local-dns"}]) end)
              | .route.default_domain_resolver = (.route.default_domain_resolver // "local-dns")
          else . end
        | if .dns then del(.dns.independent_cache) else . end
        | if .experimental.cache_file.store_rdrc then
              .experimental.cache_file.store_dns = .experimental.cache_file.store_rdrc
              | del(.experimental.cache_file.store_rdrc)
          else . end
    ' "$SBOX_CONFIG" > "$tmp" 2>/dev/null && [ -s "$tmp" ]; then
        if ! cmp -s "$tmp" "$SBOX_CONFIG"; then
            [ -f "$SBOX_CONFIG.bak-pre114" ] || cp -a "$SBOX_CONFIG" "$SBOX_CONFIG.bak-pre114"
            cat "$tmp" > "$SBOX_CONFIG"
            chmod 600 "$SBOX_CONFIG" 2>/dev/null || true
            hint "服务端配置已迁移到 sing-box 1.14 格式（原配置备份：$SBOX_CONFIG.bak-pre114）"
        fi
    else
        warning "配置迁移失败，保留原配置不动：$SBOX_CONFIG"
    fi
    rm -f "$tmp"
}

# 下载并安装指定版本 sing-box：先用新内核 check 现有配置，通过才替换；失败保留旧内核
download_singbox() {
    local tag="$1" arch package_name url tmpdir
    case "$(uname -m)" in
        x86_64) arch="amd64" ;;
        aarch64|arm64) arch="arm64" ;;
        armv7l) arch="armv7" ;;
        *) warning "不支持的架构: $(uname -m)"; return 1 ;;
    esac
    package_name="sing-box-${tag#v}-linux-${arch}"
    url="https://github.com/SagerNet/sing-box/releases/download/${tag}/${package_name}.tar.gz"
    tmpdir=$(mktemp -d)
    info "下载 sing-box $tag ($arch)..."
    if ! curl -fL --retry 3 --max-time 300 -o "$tmpdir/pkg.tar.gz" "$url"; then
        warning "下载失败: $url"; rm -rf "$tmpdir"; return 1
    fi
    if ! tar -xzf "$tmpdir/pkg.tar.gz" -C "$tmpdir" || [ ! -x "$tmpdir/$package_name/sing-box" ]; then
        warning "解压失败或包内没有 sing-box 二进制"; rm -rf "$tmpdir"; return 1
    fi
    chmod +x "$tmpdir/$package_name/sing-box"
    "$tmpdir/$package_name/sing-box" version | head -1
    migrate_server_config
    if [ -f "$SBOX_CONFIG" ]; then
        if ! "$tmpdir/$package_name/sing-box" check -c "$SBOX_CONFIG"; then
            warning "新内核 $tag 检查现有配置不通过，已保留旧内核，未替换。请看上面的报错。"
            rm -rf "$tmpdir"; return 1
        fi
        info "新内核检查现有配置通过"
    fi
    mkdir -p "$SBOX_DIR"
    [ -f "$SBOX_DIR/sing-box" ] && cp -a "$SBOX_DIR/sing-box" "$SBOX_DIR/sing-box.bak"
    install -m 755 "$tmpdir/$package_name/sing-box" "$SBOX_DIR/sing-box"
    rm -rf "$tmpdir"
    info "sing-box $tag 安装完成（旧内核备份：$SBOX_DIR/sing-box.bak）"
}

# 更新/切换后重启服务；起不来就回滚旧内核再重启
restart_singbox_with_rollback() {
    systemctl daemon-reload 2>/dev/null || true
    if systemctl restart sing-box && systemctl is-active --quiet sing-box; then
        info "sing-box 服务已重启并运行中"
        return 0
    fi
    warning "新内核启动失败，尝试回滚旧内核..."
    if [ -f "$SBOX_DIR/sing-box.bak" ]; then
        install -m 755 "$SBOX_DIR/sing-box.bak" "$SBOX_DIR/sing-box"
        systemctl restart sing-box || true
        warning "已回滚到旧内核，当前状态: $(systemctl is-active sing-box 2>/dev/null)"
    fi
    return 1
}


install_shortcut() {
  cat > /root/sbox/mianyang.sh << EOF
#!/usr/bin/env bash
bash <(curl -fsSL https://github.com/ca0p/sing-box-reality-hysteria2/raw/main/oi.sh) \$1
EOF
  chmod +x /root/sbox/mianyang.sh
  ln -sf /root/sbox/mianyang.sh /usr/bin/mianyang
}

reload_singbox() {
    migrate_server_config
    if /root/sbox/sing-box check -c /root/sbox/sbconfig_server.json; then
        echo "检查配置文件成功，开始重启服务..."
        if systemctl reload sing-box; then
            echo "服务重启成功."
        else
            error "服务重启失败，请检查错误日志"
        fi
    else
        error "配置文件检查错误，请检查配置文件"
    fi
}


install_singbox(){
    local version_choice tag
    echo "请选择需要安装的 SING-BOX 版本:"
    echo "1. 最新正式版（默认，当前已知 $SINGBOX_FALLBACK_TAG）"
    echo "2. 最新测试版（当前已知 $SINGBOX_FALLBACK_PRERELEASE_TAG）"
    read -p "输入你的选项 (1-2, 默认: 1): " version_choice
    version_choice=${version_choice:-1}
    if [ "$version_choice" = "2" ]; then
        tag=$(latest_singbox_tag true)
    else
        tag=$(latest_singbox_tag false)
    fi
    echo "将安装 sing-box $tag"
    download_singbox "$tag" || error "sing-box $tag 安装失败（旧内核未动）"
}

change_singbox(){
    local choice tag
    echo "切换/更新 SING-BOX 内核（当前: $(/root/sbox/sing-box version 2>/dev/null | awk '/version/{print $NF}')）"
    echo "1. 更新到最新正式版（默认）"
    echo "2. 切换到最新测试版"
    echo "0. 取消"
    read -p "请输入对应数字（0-2，默认 1）: " choice
    choice=${choice:-1}
    case "$choice" in
        1) tag=$(latest_singbox_tag false) ;;
        2) tag=$(latest_singbox_tag true) ;;
        *) echo "已取消"; return 0 ;;
    esac
    echo "目标版本: $tag（先用新内核检查现有配置，通过才替换，失败保留旧内核）"
    download_singbox "$tag" || { warning "更新失败，旧内核和服务未动"; return 1; }
    restart_singbox_with_rollback
}

generate_port() {
   local protocol="$1"
    while :; do
        port=$((RANDOM % 10001 + 10000))
        read -p "请为 ${protocol} 输入监听端口(默认为随机生成): " user_input
        port=${user_input:-$port}
        ss -tuln | grep -q ":$port\b" || { echo "$port"; return 0; }
        echo "端口 $port 被占用，请输入其他端口"
    done
}

modify_port() {
    local current_port="$1"
    local protocol="$2"
    while :; do
        read -p "请输入需要修改的 ${protocol} 端口，回车不修改 (当前 ${protocol} 端口为: $current_port): " modified_port
        modified_port=${modified_port:-$current_port}
        if [ "$modified_port" -eq "$current_port" ] || ! ss -tuln | grep -q ":$modified_port\b"; then
            break
        else
            echo "端口 $modified_port 被占用，请输入其他端口"
        fi
    done
    echo "$modified_port"
}

# 分享链接（参照 NatividadGold/singbox-server-deploy 的 save_share/print_share，HY2-only 改编）
# 安全：VPS 上不托管任何订阅/配置 URL、不跑 Web 服务；分享链接和客户端配置落地到私密目录 /root/sbox/shares（chmod 700）。
# 终端只打印：① Hysteria2 标准 URI + 二维码 ② 合并的 Base64 导入串；长配置不打印，只保存到文件，scp 下载。
# 只用 base64 / qrencode / cat / grep，不依赖任何外部短链或上传服务，所以不会失败。
SHARE_DIR="/root/sbox/shares"

save_share() {
    # 用法：save_share <key> <名称> <协议/端口> <链接>
    # 写到 ${SHARE_DIR}/${key}.txt，第一行 "# 名称 (协议/端口)"，第二行链接
    mkdir -p "$SHARE_DIR"
    chmod 700 "$SHARE_DIR" 2>/dev/null || true
    { echo "# ${2}  (${3})"; echo "$4"; } > "${SHARE_DIR}/${1}.txt"
    chmod 600 "${SHARE_DIR}/${1}.txt" 2>/dev/null || true
}

print_share() {
    # 用法：print_share <key>；打印分享文件内容 + 该链接的二维码（本地操作，无网络，不会失败）
    local f="${SHARE_DIR}/${1}.txt" link
    [ -f "$f" ] || return
    link="$(grep -E '^hysteria2://' "$f" | head -1)"
    echo
    echo "$link"
    echo
    command -v qrencode >/dev/null 2>&1 && [ -n "$link" ] && qrencode -m 2 -t ANSIUTF8 "$link"
}



# 安卓官方 sing-box (SFA) 短链服务：
# SFA 不支持 hysteria2:// 节点链接 / Base64 订阅，只认完整 sing-box JSON 的远程配置 URL，
# 所以在 VPS 上跑一个极小的 HTTP 服务，只凭 24 位随机 token 路径返回客户端配置。
# 链接本身就是凭证（里面有节点密码），不要外发；泄露后用菜单 11 重新生成 token，旧链接立即失效。
# 明文 HTTP：token 足够长防猜测，但链路可被窃听，只在自己网络导入、导入后可关自动更新。
SHARE_TOKEN_FILE="/root/sbox/share_token"
SHARE_PORT_FILE="/root/sbox/share_port"

url_host() {
    case "$1" in
        *:*) echo "[$1]" ;;
        *) echo "$1" ;;
    esac
}

write_share_server() {
    cat > /root/sbox/share_server.py <<'PYEOF'
import hmac
import os
import sys
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

PORT = int(sys.argv[1])
TOKEN_FILE = sys.argv[2]
CLIENT_DIR = sys.argv[3]
BIND = sys.argv[4] if len(sys.argv) > 4 else "0.0.0.0"
FILES = {
    "": ("android-sing-box.json", "application/json"),
    "a.json": ("android-sing-box.json", "application/json"),
    "android.json": ("android-sing-box.json", "application/json"),
    "w.json": ("windows-sing-box.json", "application/json"),
    "windows.json": ("windows-sing-box.json", "application/json"),
    "i.json": ("ios-sing-box.json", "application/json"),
    "ios.json": ("ios-sing-box.json", "application/json"),
    "a.yaml": ("android-clash.yaml", "text/yaml"),
    "i.yaml": ("ios-clash.yaml", "text/yaml"),
    "qr.png": ("sfa-qr.png", "image/png"),
    "iqr.png": ("ios-qr.png", "image/png"),
    "w.yaml": ("windows-clash.yaml", "text/yaml"),
}


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass  # 路径里有 token，不能写进日志

    def do_GET(self):
        self.handle_req(head=False)

    def do_HEAD(self):
        self.handle_req(head=True)

    def handle_req(self, head):
        try:
            with open(TOKEN_FILE) as f:
                token = f.read().strip()
        except OSError:
            token = ""
        path = self.path.split("?", 1)[0].strip("/")
        parts = path.split("/", 1)
        name = parts[1] if len(parts) > 1 else ""
        if not token or not hmac.compare_digest(parts[0], token) or name not in FILES:
            self.send_response(404)
            self.send_header("Content-Length", "0")
            self.end_headers()
            return
        filename, ctype = FILES[name]
        try:
            with open(os.path.join(CLIENT_DIR, filename), "rb") as f:
                data = f.read()
        except OSError:
            self.send_response(404)
            self.send_header("Content-Length", "0")
            self.end_headers()
            return
        self.send_response(200)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(data)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        if not head:
            self.wfile.write(data)


if ":" in BIND:
    import socket

    class Server(ThreadingHTTPServer):
        address_family = socket.AF_INET6

    Server((BIND, PORT), Handler).serve_forever()
else:
    ThreadingHTTPServer((BIND, PORT), Handler).serve_forever()
PYEOF
    chmod 600 /root/sbox/share_server.py
}

# 启动/确认短链服务，成功后设置全局 SFA_LINK / SFA_IMPORT_LINK 并返回 0
ensure_share_server() {
    local server_ip="$1" client_dir="$2" token="" port="" bind="0.0.0.0" try
    command -v python3 >/dev/null 2>&1 || { warning "未安装 python3，无法启动安卓短链服务"; return 1; }
    mkdir -p /root/sbox "$client_dir"
    if [ ! -s "$SHARE_TOKEN_FILE" ]; then
        openssl rand -hex 12 > "$SHARE_TOKEN_FILE"
    fi
    chmod 600 "$SHARE_TOKEN_FILE"
    token=$(cat "$SHARE_TOKEN_FILE")
    case "$server_ip" in *:*) bind="::" ;; esac
    write_share_server
    for try in 1 2; do
        if [ -s "$SHARE_PORT_FILE" ]; then
            port=$(cat "$SHARE_PORT_FILE")
        else
            port=$((RANDOM % 40000 + 20000))
            echo "$port" > "$SHARE_PORT_FILE"; chmod 600 "$SHARE_PORT_FILE"
        fi
        if [ -d /run/systemd/system ] && command -v systemctl >/dev/null 2>&1; then
            cat > /etc/systemd/system/sing-box-share.service <<EOF
[Unit]
After=network.target
[Service]
User=root
ExecStart=$(command -v python3) /root/sbox/share_server.py $port $SHARE_TOKEN_FILE $client_dir $bind
Restart=on-failure
RestartSec=3
[Install]
WantedBy=multi-user.target
EOF
            systemctl daemon-reload >/dev/null 2>&1
            systemctl enable sing-box-share >/dev/null 2>&1
            systemctl restart sing-box-share >/dev/null 2>&1
        else
            [ -f /root/sbox/share_server.pid ] && kill "$(cat /root/sbox/share_server.pid)" 2>/dev/null
            nohup python3 /root/sbox/share_server.py "$port" "$SHARE_TOKEN_FILE" "$client_dir" "$bind" \
                >/dev/null 2>&1 &
            echo $! > /root/sbox/share_server.pid
        fi
        local i
        for i in 1 2 3 4 5; do
            if curl -fsS --max-time 3 "http://127.0.0.1:$port/$token/a.json" -o /dev/null 2>/dev/null; then
                SFA_LINK="http://$(url_host "$server_ip"):$port/$token/a.json"
                SFA_IMPORT_LINK="sing-box://import-remote-profile?url=$(jq -rn --arg v "$SFA_LINK" '$v|@uri')#HY2"
                IOS_LINK="http://$(url_host "$server_ip"):$port/$token/i.json"
                WIN_LINK="http://$(url_host "$server_ip"):$port/$token/w.json"
                ACLASH_LINK="http://$(url_host "$server_ip"):$port/$token/a.yaml"
                ICLASH_LINK="http://$(url_host "$server_ip"):$port/$token/i.yaml"
                WCLASH_LINK="http://$(url_host "$server_ip"):$port/$token/w.yaml"
                IOS_IMPORT_LINK="sing-box://import-remote-profile?url=$(jq -rn --arg v "$IOS_LINK" '$v|@uri')#HY2"
                printf '%s\n' "$SFA_LINK" > "$SHARE_DIR/sfa.txt"
                printf '%s\n' "$SFA_IMPORT_LINK" > "$SHARE_DIR/sfa-import.txt"
                printf '%s\n' "$IOS_LINK" > "$SHARE_DIR/ios.txt"
                printf '%s\n' "$IOS_IMPORT_LINK" > "$SHARE_DIR/ios-import.txt"
                chmod 600 "$SHARE_DIR/sfa.txt" "$SHARE_DIR/sfa-import.txt" "$SHARE_DIR/ios.txt" "$SHARE_DIR/ios-import.txt" 2>/dev/null || true
                # 图片版二维码：终端字符二维码易变形扫不准，PNG 放大打开再扫最稳
                SFA_QR_LINK="http://$(url_host "$server_ip"):$port/$token/qr.png"
                IOS_QR_LINK="http://$(url_host "$server_ip"):$port/$token/iqr.png"
                if command -v qrencode >/dev/null 2>&1; then
                    qrencode -l M -m 4 -s 16 -o "$client_dir/sfa-qr.png" "$SFA_IMPORT_LINK" 2>/dev/null
                    qrencode -l M -m 4 -s 16 -o "$client_dir/ios-qr.png" "$IOS_LINK" 2>/dev/null
                    chmod 600 "$client_dir/sfa-qr.png" "$client_dir/ios-qr.png" 2>/dev/null || true
                fi
                return 0
            fi
            sleep 1
        done
        # 端口被占等原因：换一个端口再试一次
        rm -f "$SHARE_PORT_FILE"
    done
    warning "安卓短链服务启动失败（本机自检不通过）"
    return 1
}

# HY2 的 Brutal 拥塞控制按客户端声明的带宽发包：写太高丢包重传反而慢，写太低直接封顶。
# 应填 min(家里宽带, VPS 带宽) 的实际值。
set_client_bandwidth() {
    local cur_up cur_down new_down new_up
    cur_up=$(grep '^HY_UP_MBPS=' /root/sbox/config 2>/dev/null | cut -d'=' -f2); cur_up=${cur_up:-0}
    cur_down=$(grep '^HY_DOWN_MBPS=' /root/sbox/config 2>/dev/null | cut -d'=' -f2); cur_down=${cur_down:-0}
    info "当前客户端带宽: 下行 ${cur_down} Mbps / 上行 ${cur_up} Mbps（0 = 不限速，BBR 自适应）"
    info "填 0 = 不限速（默认，BBR 自适应）；填数字 = Brutal 按声明带宽发包。"
    info "但长期虚报太多会丢包卡顿；日常用填实际值。先用菜单 13 测服务器真实带宽。"
    read -p "下行 Mbps (回车保持 ${cur_down}): " new_down
    read -p "上行 Mbps (回车保持 ${cur_up}): " new_up
    new_down=${new_down:-$cur_down}; new_up=${new_up:-$cur_up}
    case "$new_down" in ''|*[!0-9]*) error "下行必须是数字" ;; esac
    case "$new_up" in ''|*[!0-9]*) error "上行必须是数字" ;; esac
    if grep -q '^HY_UP_MBPS=' /root/sbox/config; then
        sed -i "s/^HY_UP_MBPS=.*/HY_UP_MBPS=$new_up/" /root/sbox/config
    else
        echo "HY_UP_MBPS=$new_up" >> /root/sbox/config
    fi
    if grep -q '^HY_DOWN_MBPS=' /root/sbox/config; then
        sed -i "s/^HY_DOWN_MBPS=.*/HY_DOWN_MBPS=$new_down/" /root/sbox/config
    else
        echo "HY_DOWN_MBPS=$new_down" >> /root/sbox/config
    fi
    info "已设置下行 ${new_down} / 上行 ${new_up} Mbps，重新生成客户端配置（SFA 里刷新一下远程配置）:"
    show_client_configuration
}

# 服务器带宽测速：先确认 VPS 本身能跑多少，客户端再怎么调也超不过这个数
server_speedtest() {
    info "CPU: $(grep -m1 'model name' /proc/cpuinfo 2>/dev/null | cut -d: -f2 | sed 's/^ //') / $(nproc) 核"
    info "内存: $(free -h 2>/dev/null | awk '/Mem:/{print $2}')  拥塞控制: $(sysctl -n net.ipv4.tcp_congestion_control 2>/dev/null)"
    info "正在测服务器下载带宽（约 20 秒）..."
    local url speed
    for url in "https://speed.hetzner.de/100MB.bin" "http://cachefly.cachefly.net/100mb.test"; do
        speed=$(curl -o /dev/null -s --max-time 25 -w '%{speed_download}' "$url" 2>/dev/null)
        if [ -n "$speed" ] && [ "${speed%.*}" -gt 0 ] 2>/dev/null; then
            awk -v s="$speed" -v u="$url" 'BEGIN{printf "  %s : %.0f Mbps (%.1f MB/s)\n", u, s*8/1000000, s/1000000}'
        else
            warning "  $url 测速失败（网络不通或超时）"
        fi
    done
    info "判断瓶颈: 客户端测速上限 = min(服务器带宽, 家里宽带, 线路质量)。"
    info "服务器测速本身就低 -> VPS 带宽/线路问题，调参无解，换机型或线路。"
    info "服务器测速高、客户端低 -> 菜单 12 带宽填实际值(测速冲刺填120%)、菜单 7 开端口跳跃绕 UDP 限速、避开晚高峰对比。"
    info "测速时在服务器另开窗口跑 top，sing-box 单核占满 100% 说明 CPU 是瓶颈。"
}

rotate_share_token() {
    openssl rand -hex 12 > "$SHARE_TOKEN_FILE"
    chmod 600 "$SHARE_TOKEN_FILE"
    info "短链 token 已重新生成，旧链接立即失效，下面是新链接："
    show_client_configuration
}

# client configuration
# 生成 Windows / 安卓两套客户端配置（sing-box 1.14 格式 + Clash YAML），
# 并打印可直接复制的短导入链：hysteria2:// 链接、Base64 订阅串、二维码、scp 下载命令。
# 不上传第三方短链/文件服务，所以不会出现以前的“短链生成失败”，节点密码也不会交给第三方。
show_client_configuration() {
  local server_ip="" hy_port="" hy_server_name="" hy_password="" ishopping="" hopping_range="" formatted_range=""
  local hy2_link="" clash_hopping_line="" client_dir="/root/sbox/clients"
  server_ip=$(grep -o "SERVER_IP='[^']*'" /root/sbox/config | awk -F"'" '{print $2}')
  hy_port=$(jq -r '.inbounds[] | select(.tag == "hy2-in") | .listen_port' /root/sbox/sbconfig_server.json)
  hy_server_name=$(grep -o "HY_SERVER_NAME='[^']*'" /root/sbox/config | awk -F"'" '{print $2}')
  hy_password=$(jq -r '.inbounds[] | select(.tag == "hy2-in") | .users[0].password' /root/sbox/sbconfig_server.json)
  ishopping=$(grep '^HY_HOPPING=' /root/sbox/config | cut -d'=' -f2)
  local hy_up_mbps hy_down_mbps
  hy_up_mbps=$(grep '^HY_UP_MBPS=' /root/sbox/config 2>/dev/null | cut -d'=' -f2)
  hy_down_mbps=$(grep '^HY_DOWN_MBPS=' /root/sbox/config 2>/dev/null | cut -d'=' -f2)
  case "$hy_up_mbps" in ''|*[!0-9]*) hy_up_mbps=0 ;; esac
  case "$hy_down_mbps" in ''|*[!0-9]*) hy_down_mbps=0 ;; esac
  if [ "$ishopping" = "TRUE" ]; then
      hopping_range=$(iptables -t nat -L -n -v 2>/dev/null | grep "udp" | grep -oP 'dpts:\K\d+:\d+' | head -1)
      [ -z "$hopping_range" ] && hopping_range=$(ip6tables -t nat -L -n -v 2>/dev/null | grep "udp" | grep -oP 'dpts:\K\d+:\d+' | head -1)
      if [ -n "$hopping_range" ]; then
          formatted_range=$(echo "$hopping_range" | sed 's/:/-/')
          clash_hopping_line="    ports: \"${formatted_range}\"
    hop-interval: 30"
      else
          warning "端口跳跃已开启却未找到端口范围，客户端配置只写主端口。"
      fi
  fi
  local enc_password enc_sni
  enc_password=$(jq -rn --arg v "$hy_password" '$v|@uri')
  enc_sni=$(jq -rn --arg v "$hy_server_name" '$v|@uri')
  local bw_params="" clash_bw_lines="" json_bw_lines=""
  if [ "$hy_up_mbps" -gt 0 ] && [ "$hy_down_mbps" -gt 0 ]; then
      bw_params="&upmbps=${hy_up_mbps}&downmbps=${hy_down_mbps}"
      clash_bw_lines="    up: \"$hy_up_mbps Mbps\"
    down: \"$hy_down_mbps Mbps\""
      json_bw_lines="      \"up_mbps\": $hy_up_mbps,
      \"down_mbps\": $hy_down_mbps,"
  fi
  if [ -n "$formatted_range" ]; then
      hy2_link="hysteria2://$enc_password@$(url_host "$server_ip"):$hy_port?insecure=1&sni=$enc_sni&mport=${hy_port},${formatted_range}${bw_params}#SING-BOX-HYSTERIA2"
  else
      hy2_link="hysteria2://$enc_password@$(url_host "$server_ip"):$hy_port?insecure=1&sni=$enc_sni${bw_params}#SING-BOX-HYSTERIA2"
  fi

  mkdir -p "$client_dir" "$SHARE_DIR"
  chmod 700 "$client_dir" "$SHARE_DIR" 2>/dev/null || true
  save_share hy2 "Hysteria2" "UDP/$hy_port" "$hy2_link"
  printf '%s\n' "$hy2_link" > /root/sbox/subscription.txt
  printf '%s\n' "$hy2_link" | base64 -w 0 > /root/sbox/subscription-base64.txt; echo >> /root/sbox/subscription-base64.txt


  # ---- Clash / Mihomo 配置（Windows: Clash Verge；安卓: Clash Meta for Android / FlClash）----
cat > "$client_dir/windows-clash.yaml" << EOF
port: 7890
socks-port: 7891
allow-lan: true
mode: rule
log-level: info
unified-delay: true
global-client-fingerprint: chrome
ipv6: true
dns:
  enable: true
  listen: :53
  ipv6: true
  enhanced-mode: fake-ip
  fake-ip-range: 198.18.0.1/16
  default-nameserver:
    - 223.5.5.5
    - 8.8.8.8
  nameserver:
    - https://dns.alidns.com/dns-query
    - https://doh.pub/dns-query
  fallback:
    - https://1.0.0.1/dns-query
    - tls://dns.google
  fallback-filter:
    geoip: true
    geoip-code: CN
    ipcidr:
      - 240.0.0.0/4
proxies:
  - name: Hysteria2
    type: hysteria2
    server: $server_ip
    port: $hy_port
$clash_hopping_line
    password: "$hy_password"
    sni: $hy_server_name
$clash_bw_lines
    skip-cert-verify: true
    alpn:
      - h3
proxy-groups:
  - name: 节点选择
    type: select
    proxies:
      - 自动选择
      - Hysteria2
      - DIRECT
  - name: 自动选择
    type: url-test
    proxies:
      - Hysteria2
    url: "http://www.gstatic.com/generate_204"
    interval: 300
    tolerance: 50
rules:
    - GEOIP,LAN,DIRECT
    - GEOIP,CN,DIRECT
    - MATCH,节点选择
EOF
  cp -f "$client_dir/windows-clash.yaml" "$client_dir/android-clash.yaml"
  cp -f "$client_dir/windows-clash.yaml" "$client_dir/ios-clash.yaml"
  cp -f "$client_dir/windows-clash.yaml" /root/sbox/clash-meta.yaml

  # ---- sing-box 客户端配置（1.14 格式；Windows 版为基准，安卓版由 jq 派生）----
cat > "$client_dir/windows-sing-box.json" << EOF
{
  "log": { "level": "warn", "timestamp": true },
  "http_clients": [
    { "tag": "direct-http", "detour": "direct" }
  ],
  "dns": {
    "servers": [
      { "tag": "proxyDns", "type": "https", "server": "8.8.8.8", "path": "/dns-query", "detour": "proxy" },
      { "tag": "localDns", "type": "https", "server": "223.5.5.5", "path": "/dns-query", "detour": "direct" },
      { "tag": "remote", "type": "fakeip", "inet4_range": "198.18.0.0/15", "inet6_range": "fc00::/18" }
    ],
    "rules": [
      { "domain": ["ghproxy.com", "cdn.jsdelivr.net", "testingcf.jsdelivr.net"], "server": "localDns" },
      { "rule_set": "geosite-category-ads-all", "action": "predefined", "rcode": "NOERROR" },
      { "rule_set": "geosite-cn", "server": "localDns" },
      { "clash_mode": "direct", "server": "localDns" },
      { "clash_mode": "global", "server": "proxyDns" },
      { "rule_set": "geosite-geolocation-!cn", "server": "proxyDns" },
      { "query_type": ["A", "AAAA"], "server": "remote" }
    ],
    "final": "localDns",
    "strategy": "ipv4_only"
  },
  "inbounds": [
    {
      "type": "tun",
      "tag": "tun-in",
      "address": ["172.19.0.1/30"],
      "mtu": 9000,
      "auto_route": true,
      "strict_route": true,
      "stack": "system",
      "platform": {
        "http_proxy": { "enabled": true, "server": "127.0.0.1", "server_port": 2080 }
      }
    },
    {
      "type": "mixed",
      "tag": "mixed-in",
      "listen": "127.0.0.1",
      "listen_port": 2080
    }
  ],
  "outbounds": [
    {
      "tag": "proxy",
      "type": "selector",
      "outbounds": ["auto", "direct", "sing-box-hysteria2"],
      "default": "sing-box-hysteria2"
    },
    {
      "type": "hysteria2",
      "tag": "sing-box-hysteria2",
      "server": "$server_ip",
      "server_port": $hy_port,
$json_bw_lines
      "password": "$hy_password",
      "tls": {
        "enabled": true,
        "server_name": "$hy_server_name",
        "insecure": true,
        "alpn": ["h3"]
      }
    },
    { "tag": "direct", "type": "direct", "domain_resolver": { "server": "localDns" } },
    {
      "tag": "auto",
      "type": "urltest",
      "outbounds": ["sing-box-hysteria2"],
      "url": "http://www.gstatic.com/generate_204",
      "interval": "1m",
      "tolerance": 50
    },
    { "tag": "WeChat", "type": "selector", "outbounds": ["direct", "sing-box-hysteria2"] },
    { "tag": "Apple", "type": "selector", "outbounds": ["direct", "sing-box-hysteria2"] },
    { "tag": "Microsoft", "type": "selector", "outbounds": ["direct", "sing-box-hysteria2"] }
  ],
  "route": {
    "auto_detect_interface": true,
    "final": "proxy",
    "default_domain_resolver": "localDns",
    "default_http_client": "direct-http",
    "rules": [
      { "action": "sniff" },
      { "protocol": "dns", "action": "hijack-dns" },
      { "network": "udp", "port": 443, "action": "reject" },
      { "rule_set": "geosite-category-ads-all", "action": "reject" },
      { "clash_mode": "direct", "outbound": "direct" },
      { "clash_mode": "global", "outbound": "proxy" },
      { "domain": ["clash.razord.top", "yacd.metacubex.one", "yacd.haishan.me", "d.metacubex.one"], "outbound": "direct" },
      { "rule_set": "geosite-wechat", "outbound": "WeChat" },
      { "rule_set": "geosite-geolocation-!cn", "outbound": "proxy" },
      { "ip_is_private": true, "outbound": "direct" },
      { "rule_set": "geoip-cn", "outbound": "direct" },
      { "rule_set": "geosite-cn", "outbound": "direct" },
      { "rule_set": "geosite-apple", "outbound": "Apple" },
      { "rule_set": "geosite-microsoft", "outbound": "Microsoft" }
    ],
    "rule_set": [
      { "tag": "geoip-cn", "type": "remote", "format": "binary", "url": "https://testingcf.jsdelivr.net/gh/MetaCubeX/meta-rules-dat@sing/geo/geoip/cn.srs", "http_client": "direct-http" },
      { "tag": "geosite-cn", "type": "remote", "format": "binary", "url": "https://testingcf.jsdelivr.net/gh/MetaCubeX/meta-rules-dat@sing/geo/geosite/cn.srs", "http_client": "direct-http" },
      { "tag": "geosite-geolocation-!cn", "type": "remote", "format": "binary", "url": "https://testingcf.jsdelivr.net/gh/MetaCubeX/meta-rules-dat@sing/geo/geosite/geolocation-!cn.srs", "http_client": "direct-http" },
      { "tag": "geosite-category-ads-all", "type": "remote", "format": "binary", "url": "https://testingcf.jsdelivr.net/gh/MetaCubeX/meta-rules-dat@sing/geo/geosite/category-ads-all.srs", "http_client": "direct-http" },
      { "tag": "geosite-wechat", "type": "remote", "format": "source", "url": "https://testingcf.jsdelivr.net/gh/Toperlock/sing-box-geosite@main/wechat.json", "http_client": "direct-http" },
      { "tag": "geosite-apple", "type": "remote", "format": "binary", "url": "https://testingcf.jsdelivr.net/gh/MetaCubeX/meta-rules-dat@sing/geo/geosite/apple.srs", "http_client": "direct-http" },
      { "tag": "geosite-microsoft", "type": "remote", "format": "binary", "url": "https://testingcf.jsdelivr.net/gh/MetaCubeX/meta-rules-dat@sing/geo/geosite/microsoft.srs", "http_client": "direct-http" }
    ]
  },
  "experimental": {
    "cache_file": { "enabled": true, "store_fakeip": true },
    "clash_api": {
      "external_controller": "127.0.0.1:9090",
      "secret": "",
      "default_mode": "rule"
    }
  }
}
EOF
  # 安卓版（SFA）：TUN mtu 1500、gvisor 栈、去掉 Windows 的 platform http_proxy
  jq '(.inbounds[] | select(.type=="tun")) |= (.mtu = 1500 | .stack = "gvisor" | del(.platform))' \
      "$client_dir/windows-sing-box.json" > "$client_dir/android-sing-box.json"
  # iOS 版（SFI）：TUN mtu 1500、system 栈、去掉 Windows 的 platform http_proxy
  jq '(.inbounds[] | select(.type=="tun")) |= (.mtu = 1500 | .stack = "system" | del(.platform))' \
      "$client_dir/windows-sing-box.json" > "$client_dir/ios-sing-box.json"
  # 端口跳跃：sing-box 出站改 server_ports 范围（与 server_port 冲突，必须删掉后者）
  if [ -n "$hopping_range" ]; then
      local f
      for f in "$client_dir/windows-sing-box.json" "$client_dir/android-sing-box.json" "$client_dir/ios-sing-box.json"; do
          jq --arg range "$hopping_range" \
             '(.outbounds[] | select(.tag=="sing-box-hysteria2")) |= (del(.server_port) | .server_ports = [$range] | .hop_interval = "30s")' \
             "$f" > "$f.tmp" && mv "$f.tmp" "$f"
      done
  fi
  cp -f "$client_dir/windows-sing-box.json" /root/sbox/sing-box-client.json
  chmod 600 "$client_dir"/* /root/sbox/clash-meta.yaml /root/sbox/sing-box-client.json \
            /root/sbox/subscription.txt /root/sbox/subscription-base64.txt "$SHARE_DIR/hy2.txt" 2>/dev/null || true

  echo ""; echo ""
  show_notice "① 安卓 / iOS sing-box (SFA / SFI) 专用短链"
  echo ""
  if ensure_share_server "$server_ip" "$client_dir"; then
      info "安卓 SFA 远程配置短链（复制这一行）:"
      echo "$SFA_LINK"
      echo ""
      info "iOS SFI 远程配置短链（复制这一行）:"
      echo "$IOS_LINK"
      echo ""
      info "导入方法: 打开 SFA/SFI → Profiles → 右上角 + → Type 选 Remote → URL 粘贴对应链接 → Create"
      # 安卓/iOS 共用一个二维码，内容是一键导入链接（纯 http 短链扫码会被 SFA 判无效，短链只用于手动粘贴）；-l L 让格子更稀。
      info "安卓 sing-box (SFA) 二维码（iOS SFI 也扫这一个）:"
      if command -v qrencode >/dev/null 2>&1; then
          qrencode -l L -m 2 -t ANSIUTF8 "$SFA_IMPORT_LINK"
      else
          warning "未安装 qrencode，二维码无法显示，请先安装: apt install -y qrencode"
      fi
      info "一键导入链接（点开用，不用扫码）: $SFA_IMPORT_LINK"
      echo ""
      info "图片二维码（推荐，扫不准终端码就用这个）:"
      info "安卓/iOS共用: 在电脑浏览器打开 $SFA_QR_LINK 放大后用 SFA/SFI 扫"
      echo ""
      info "全部配置二维码（按需扫）:"
      info "iOS SFI 专用二维码:"
      command -v qrencode >/dev/null 2>&1 && qrencode -l L -m 2 -t ANSIUTF8 "$IOS_IMPORT_LINK"
      info "Windows sing-box 配置二维码（$WIN_LINK）:"
      command -v qrencode >/dev/null 2>&1 && qrencode -l L -m 2 -t ANSIUTF8 "$WIN_LINK"
      info "安卓 Clash 配置二维码（$ACLASH_LINK）:"
      command -v qrencode >/dev/null 2>&1 && qrencode -l L -m 2 -t ANSIUTF8 "$ACLASH_LINK"
      info "iOS Clash/Stash 配置二维码（$ICLASH_LINK）:"
      command -v qrencode >/dev/null 2>&1 && qrencode -l L -m 2 -t ANSIUTF8 "$ICLASH_LINK"
      info "Windows Clash 配置二维码（$WCLASH_LINK）:"
      command -v qrencode >/dev/null 2>&1 && qrencode -l L -m 2 -t ANSIUTF8 "$WCLASH_LINK"
      warning "注意: 云服务器安全组/防火墙要放行 TCP $(cat "$SHARE_PORT_FILE") 端口，否则手机拉不到配置。"
      warning "这条链接等于节点凭证，不要外发；泄露后运行 mianyang 选 11 重新生成，旧链接立即失效。"
  else
      warning "短链服务没起来（原因看上面），二维码照常显示，服务恢复后即可扫码导入。"
      local fb_token fb_port fb_link fb_import
      fb_token=$(cat "$SHARE_TOKEN_FILE" 2>/dev/null); fb_port=$(cat "$SHARE_PORT_FILE" 2>/dev/null)
      if [ -n "$fb_token" ] && [ -n "$fb_port" ]; then
          fb_link="http://$(url_host "$server_ip"):$fb_port/$fb_token/a.json"
          fb_import="sing-box://import-remote-profile?url=$(jq -rn --arg v "$fb_link" '$v|@uri')#HY2"
          info "安卓 sing-box (SFA) 二维码（iOS SFI 也扫这一个）:"
          command -v qrencode >/dev/null 2>&1 && qrencode -l L -m 2 -t ANSIUTF8 "$fb_import"
          info "安卓短链: $fb_link"
      fi
      warning "也可改用本地文件导入: 把 $client_dir/android-sing-box.json 传到手机，SFA → Profiles → + → Type 选 Local → 导入该文件。"
      warning "排查短链服务: systemctl status sing-box-share --no-pager; journalctl -u sing-box-share -n 20 --no-pager"
  fi
  echo ""; echo ""
  show_notice "② 通用节点短链（NekoBox / v2rayNG 扫这个码，SFA/SFI 不要扫）"
  print_share hy2
  info "Base64 订阅串（v2rayN / NekoBox / Shadowrocket，同样不要贴进 SFA）:"
  cat /root/sbox/subscription-base64.txt
  echo ""
  info "客户端通用参数: 服务器 $server_ip  端口 $hy_port  SNI $hy_server_name  跳过证书验证 True${formatted_range:+  端口跳跃 $formatted_range}"
  echo ""; echo ""
  show_notice "③ Windows / 安卓 / iOS 配置文件（已生成，可复制命令下载）"
  echo ""
  if [ -x /root/sbox/sing-box ]; then
      local f
      for f in windows-sing-box.json android-sing-box.json ios-sing-box.json; do
          if /root/sbox/sing-box check -c "$client_dir/$f" >/dev/null 2>&1; then
              info "$f 已用本机 sing-box $(/root/sbox/sing-box version 2>/dev/null | awk '/version/{print $NF}') 检查通过"
          else
              warning "$f 检查不通过，请运行: /root/sbox/sing-box check -c $client_dir/$f"
          fi
      done
      echo ""
  fi
  info "Windows（sing-box for Desktop / v2rayN 贴上面链接；Clash Verge 导入 YAML）:"
  echo "scp root@$(url_host "$server_ip"):$client_dir/windows-sing-box.json ."
  echo "scp root@$(url_host "$server_ip"):$client_dir/windows-clash.yaml ."
  echo ""
  info "安卓（SFA 导入 JSON；NekoBox 贴链接/扫码；Clash Meta for Android / FlClash 导入 YAML）:"
  echo "scp root@$(url_host "$server_ip"):$client_dir/android-sing-box.json ."
  echo "scp root@$(url_host "$server_ip"):$client_dir/android-clash.yaml ."
  echo ""
  info "iOS（SFI 导入 JSON；Stash 等 Clash 系导入 YAML）:"
  echo "scp root@$(url_host "$server_ip"):$client_dir/ios-sing-box.json ."
  echo "scp root@$(url_host "$server_ip"):$client_dir/ios-clash.yaml ."
  echo ""
  info "全部文件在 VPS: $client_dir/（另有旧路径 /root/sbox/clash-meta.yaml、/root/sbox/sing-box-client.json）"
}

# 网络调优 + BBR（内置实现，不再拉第三方 bbr.sh；那个脚本会换内核/重启，风险大且已过时）
# 说清作用边界：BBR 只加速 TCP（网页、下载、规则集拉取等），HY2 是 UDP/QUIC，不直接受益；
# 对 HY2 真正有用的是下面放大的 UDP 收发缓冲（默认太小会丢包限速）+ 客户端带宽声明（菜单 12）。
enable_bbr() {
    local conf="/etc/sysctl.d/99-sing-box-tuning.conf"
    info "当前拥塞控制: $(sysctl -n net.ipv4.tcp_congestion_control 2>/dev/null) / 队列: $(sysctl -n net.core.default_qdisc 2>/dev/null)"
    modprobe tcp_bbr 2>/dev/null || true
    if ! sysctl -n net.ipv4.tcp_available_congestion_control 2>/dev/null | grep -qw bbr; then
        warning "当前内核不支持 BBR（需要内核 >= 4.9 且带 tcp_bbr 模块），跳过 BBR，只写其余调优。"
    fi
    # 缓冲上限按内存封顶：小内存 VPS 开太大反而 OOM（参考 MoaV 的做法）
    local mem_kb buf=33554432 rmem_def=1048576
    mem_kb=$(awk '/MemTotal/{print $2}' /proc/meminfo 2>/dev/null)
    if [ -n "$mem_kb" ] && [ "$mem_kb" -lt 1048576 ]; then
        buf=16777216; rmem_def=262144   # 512M-1G 小内存：16MB 上限（2026 共识档位，覆盖 200Mbps/500ms BDP，不预分配不挤内存）
    elif [ -n "$mem_kb" ] && [ "$mem_kb" -lt 2097152 ]; then
        buf=16777216
    fi
    mkdir -p /etc/sysctl.d
    cat > "$conf" <<EOF
# sing-box / Hysteria2 网络调优（mianyang 菜单 5 生成，删除本文件并重启可还原）
net.core.default_qdisc = fq
net.ipv4.tcp_congestion_control = bbr
# UDP 缓冲：HY2/QUIC 高带宽长距离必需（quic-go 至少需要约 7.5MiB），默认太小会丢包限速
net.core.rmem_max = $buf
net.core.wmem_max = $buf
net.core.rmem_default = $rmem_def
net.core.wmem_default = $rmem_def
net.ipv4.udp_rmem_min = 8192
net.ipv4.udp_wmem_min = 8192
net.core.netdev_max_backlog = 16384
net.core.somaxconn = 8192
net.ipv4.tcp_max_syn_backlog = 8192
net.ipv4.tcp_syncookies = 1
net.ipv4.tcp_window_scaling = 1
# TCP 缓冲自动调优范围（亚太长链路常用值，参考 byJoey/Actions-bbr-v3）
net.ipv4.tcp_rmem = 4096 87380 $buf
net.ipv4.tcp_wmem = 4096 65536 $buf
net.ipv4.tcp_limit_output_bytes = 4194304
# TCP Fast Open 在部分国内运营商路径会被丢 SYN+data 包反而加延迟，明确关闭
net.ipv4.tcp_fastopen = 0
net.ipv4.tcp_mtu_probing = 1
net.ipv4.tcp_slow_start_after_idle = 0
net.ipv4.tcp_notsent_lowat = 131072
net.ipv4.tcp_fin_timeout = 15
net.ipv4.tcp_tw_reuse = 1
net.ipv4.ip_local_port_range = 1024 65535
net.ipv4.tcp_keepalive_time = 600
net.ipv4.tcp_keepalive_intvl = 30
net.ipv4.tcp_keepalive_probes = 5
fs.file-max = 1048576
vm.swappiness = 10
EOF
    if sysctl -p "$conf" >/dev/null 2>&1; then
        info "调优已生效并持久化到 $conf（重启不丢）"
    else
        # 个别参数在容器/LXC 里只读，逐条应用能写的
        warning "部分参数无法写入（容器/LXC 常见），逐条应用其余参数:"
        grep -v '^#' "$conf" | grep '=' | while IFS='=' read -r k v; do
            k=$(echo "$k" | tr -d ' '); v=$(echo "$v" | sed 's/^ *//')
            sysctl -w "$k=$v" >/dev/null 2>&1 || echo "  跳过只读参数: $k"
        done
    fi
    local dev
    dev=$(ip route show default 2>/dev/null | awk '/default/{print $5; exit}')
    if [ -n "$dev" ] && command -v tc >/dev/null 2>&1; then
        tc qdisc replace dev "$dev" root fq 2>/dev/null \
            && info "出口网卡 $dev 队列已立即切换为 fq" \
            || warning "出口网卡 $dev 队列切换失败，重启后由 sysctl 生效"
    fi
    echo ""
    info "调优后: 拥塞控制=$(sysctl -n net.ipv4.tcp_congestion_control 2>/dev/null) 队列=$(sysctl -n net.core.default_qdisc 2>/dev/null) rmem_max=$(sysctl -n net.core.rmem_max 2>/dev/null) wmem_max=$(sysctl -n net.core.wmem_max 2>/dev/null)"
    # 小内存机器：给 sing-box 服务加 Go 内存上限防 OOM（已装机器也补上）
    if [ -f /etc/systemd/system/sing-box.service ] && ! grep -q GOMEMLIMIT /etc/systemd/system/sing-box.service; then
        sed -i '/^\[Service\]/a Environment=GOMEMLIMIT=384MiB\nEnvironment=GOGC=50' /etc/systemd/system/sing-box.service
        systemctl daemon-reload 2>/dev/null
        systemctl restart sing-box 2>/dev/null && info "已给 sing-box 加内存上限并重启服务（0.5G 机器防 OOM）"
    fi
    info "提醒: BBR 加速 TCP；HY2 测速慢优先调菜单 12 的客户端带宽，其次开菜单 7 端口跳跃。"
}

# 最新 BBR 是 BBRv3，至今未合入 Linux 主线，必须换打过补丁的内核（换核+重启）。
# 用 GitHub 上持续维护的 byJoey/Actions-bbr-v3（Debian/Ubuntu，x86_64/arm64）。
install_bbrv3() {
    local virt distro confirm
    virt=$(systemd-detect-virt 2>/dev/null || echo unknown)
    case "$virt" in
        lxc|openvz|docker|podman)
            error "当前是 $virt 容器型 VPS，共享宿主机内核，无法换内核装 BBRv3。用菜单 5 的内置调优即可。"
            ;;
    esac
    distro=$(grep -oP '^ID=\K.*' /etc/os-release 2>/dev/null | tr -d '"')
    case "$distro" in
        debian|ubuntu) ;;
        *) error "BBRv3 一键内核只支持 Debian/Ubuntu，当前系统: ${distro:-未知}。其他系统可用 CloudPassenger/Cloud-Kernel-BBRv3 自行安装。" ;;
    esac
    warning "换内核有风险：装完必须重启，极少数机器可能起不来。强烈建议先在云厂商后台打快照。"
    warning "BBRv3 加速的是 TCP；HY2 是 UDP，不会因为换核直接变快。"
    read -p "确认已打快照并继续安装 BBRv3 内核？输入 yes 继续: " confirm
    [ "$confirm" = "yes" ] || { info "已取消"; return; }
    bash <(curl -fsSL https://raw.githubusercontent.com/byJoey/Actions-bbr-v3/main/install.sh)
    info "安装流程结束。若已换核，请重启 VPS 后运行 mianyang 菜单 5 查看状态确认 BBR 生效。"
}

net_tuning_menu() {
    echo ""
    info "1. 内置调优+BBR（当前内核，立即生效，不重启）"
    info "2. 安装 BBRv3 内核（最新 BBR，需换核+重启，Debian/Ubuntu）"
    info "3. 查看当前网络状态"
    info "0. 返回"
    local c
    read -p "请输入对应数字 (0-3): " c
    case "$c" in
        1) enable_bbr ;;
        2) install_bbrv3 ;;
        3)
            info "内核: $(uname -r)"
            info "拥塞控制: $(sysctl -n net.ipv4.tcp_congestion_control 2>/dev/null)（可用: $(sysctl -n net.ipv4.tcp_available_congestion_control 2>/dev/null)）"
            info "默认队列: $(sysctl -n net.core.default_qdisc 2>/dev/null)"
            local dev; dev=$(ip route show default 2>/dev/null | awk '/default/{print $5; exit}')
            [ -n "$dev" ] && info "出口网卡 $dev 队列: $(tc qdisc show dev "$dev" 2>/dev/null | head -1)"
            info "UDP 缓冲上限: rmem_max=$(sysctl -n net.core.rmem_max 2>/dev/null) wmem_max=$(sysctl -n net.core.wmem_max 2>/dev/null)"
            ;;
        *) info "已取消" ;;
    esac
}

modify_singbox() {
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
    jq --arg hy_port "$hy_port" \
    --arg hy_cert "$hy_cert" \
    --arg hy_key "$hy_key" \
    '
    (.inbounds[] | select(.tag == "hy2-in") | .listen_port) |= ($hy_port | tonumber) |
    (.inbounds[] | select(.tag == "hy2-in") | .tls.certificate_path) |= $hy_cert |
    (.inbounds[] | select(.tag == "hy2-in") | .tls.key_path) |= $hy_key
    ' /root/sbox/sbconfig_server.json > /root/sbox/sbconfig_server.temp && mv /root/sbox/sbconfig_server.temp /root/sbox/sbconfig_server.json
    
    sed -i "s/HY_SERVER_NAME='.*'/HY_SERVER_NAME='$hy_domain'/" /root/sbox/config

    reload_singbox
}

uninstall_singbox() {
    warning "开始卸载..."
    disable_hy2hopping
    systemctl disable --now sing-box > /dev/null 2>&1
    systemctl disable --now sing-box-share > /dev/null 2>&1
    rm -f /etc/systemd/system/sing-box.service /etc/systemd/system/sing-box-share.service
    rm -f /root/sbox/sbconfig_server.json /root/sbox/sing-box /root/sbox/mianyang.sh
    rm -f /usr/bin/mianyang /root/sbox/self-cert/private.key /root/sbox/self-cert/cert.pem /root/sbox/config
    rm -rf /root/sbox/self-cert/ /root/sbox/
    warning "卸载完成"
}

process_warp(){
    while :; do
        iswarp=$(grep '^WARP_ENABLE=' /root/sbox/config | cut -d'=' -f2)
        if [ "$iswarp" = "FALSE" ]; then
          warning "分流解锁功能未开启，是否开启（一路回车默认为: warp v6解锁openai和奈飞）"
          read -p "是否开启? (y/n 默认为y): " confirm
          confirm=${confirm:-"y"}
          if [ "$confirm" = "y" ] || [ "$confirm" = "Y" ]; then
            enable_warp
          else
            break
          fi
        else
            warp_option=$(awk -F= '/^WARP_OPTION/{gsub(/^[ \t]+|[ \t]+$/, "", $2); print $2}' /root/sbox/config)
            case $warp_option in
                0)
                    current_option="手动分流(使用geosite和domain分流)"
                    ;;
                1)
                    current_option="全局分流(接管所有流量)"
                    ;;
                *)
                    current_option="unknow!"
                    ;;
            esac
            warp_mode=$(awk -F= '/^WARP_MODE/{gsub(/^[ \t]+|[ \t]+$/, "", $2); print $2}' /root/sbox/config)
            case $warp_mode in
                0)
                    current_mode="Ipv6优先"
                    current_mode1="wireguard-out"
                    ;;
                1)
                    current_mode="Ipv4优先"
                    current_mode1="wireguard-out"
                    ;;
                2)
                    current_mode="Ipv6仅允许"
                    current_mode1="wireguard-out"
                    ;;
                3)
                    current_mode="Ipv4仅允许"
                    current_mode1="wireguard-out"
                    ;;
                4)
                    current_mode="任意门解锁"
                    current_mode1="doko"
                    ;;
                5)
                    current_mode="ss解锁"
                    current_mode1="ss-out"
                    ;;
                *)
                    current_option="unknow!"
                    ;;
            esac
            echo ""
            warning "warp分流已经开启"
            echo ""
            hint "当前模式为: $current_mode"
            hint "当前状态为: $current_option"
            echo ""
            info "请选择选项："
            echo ""
            info "1. 切换为手动分流(geosite和domain分流)"
            info "2. 切换为全局分流(接管所有流量)" 
            info "3. 设置手动分流规则(geosite和domain分流)"  
            info "4. 切换为分流策略"
            info "5. 删除解锁"
            info "0. 退出"
            echo ""
            read -p "请输入对应数字（0-5）: " warp_input
        case $warp_input in
          1)
            jq '.route.final = "direct"' /root/sbox/sbconfig_server.json > /root/sbox/sbconfig_server.temp && mv /root/sbox/sbconfig_server.temp /root/sbox/sbconfig_server.json
            sed -i "s/WARP_OPTION=.*/WARP_OPTION=0/" /root/sbox/config
            reload_singbox
          ;;
          2)
          if [ "$current_mode1" != "doko" ]; then
            jq --arg current_mode1 "$current_mode1" '.route.final = $current_mode1' /root/sbox/sbconfig_server.json > /root/sbox/sbconfig_server.temp && mv /root/sbox/sbconfig_server.temp /root/sbox/sbconfig_server.json
            sed -i "s/WARP_OPTION=.*/WARP_OPTION=1/" /root/sbox/config
            reload_singbox
          else
            warning "任意门解锁无法使用全局接管，请使用ss解锁策略"
          fi
            ;;
          4)
          while :; do
              warning "请选择需要切换的分流策略"
              echo ""
              hint "当前状态为: $current_option"
              echo ""
              info "请选择切换的选项："
              echo ""
              info "1. Ipv6优先(默认)"
              info "2. Ipv4优先"
              info "3. 仅允许Ipv6"
              info "4. 仅允许Ipv4"
              info "5. 任意门链式解锁"
              info "6. ss链式解锁"
              info "0. 退出"
              echo ""

              read -p "请输入对应数字（0-5）: " user_input
              user_input=${user_input:-1}
              case $user_input in
                  1)
                      warp_out="warp-IPv6-prefer-out"
                      sed -i "s/WARP_MODE=.*/WARP_MODE=0/" /root/sbox/config
                      break
                      ;;
                  2)
                      warp_out="warp-IPv4-prefer-out"
                      sed -i "s/WARP_MODE=.*/WARP_MODE=1/" /root/sbox/config
                      break
                      ;;
                  3)
                      warp_out="warp-IPv6-out"
                      sed -i "s/WARP_MODE=.*/WARP_MODE=2/" /root/sbox/config
                      break
                      ;;
                  4)
                      warp_out="warp-IPv4-out"
                      sed -i "s/WARP_MODE=.*/WARP_MODE=3/" /root/sbox/config
                      break
                      ;;
                  5)
                      read -p "请输入落地机vps ip: " ipaddress
                      read -p "请输入落地机vps 端口: " tport
                      printf '%s %s\n' "$ipaddress" "$tport" > /root/sbox/doko_target; chmod 600 /root/sbox/doko_target
                      warp_out="doko"
                      sed -i "s/WARP_MODE=.*/WARP_MODE=4/" /root/sbox/config
                      break
                      ;;
                  6)
                      read -p "请输入落地机vps ip: " ssipaddress
                      read -p "请输入落地机vps 端口: " sstport
                      read -p "请输入落地机vps ss密码: " sspwd
                      jq --arg new_address "$ssipaddress" --arg sspwd "$sspwd" --argjson new_port "$sstport" '.outbounds |= map(if .tag == "ss-out" then .server = $new_address | .password = $sspwd | .server_port = ($new_port | tonumber) else . end)' /root/sbox/sbconfig_server.json > /root/sbox/sbconfig_server.temp && mv /root/sbox/sbconfig_server.temp /root/sbox/sbconfig_server.json
                      warp_out="ss-out"
                      sed -i "s/WARP_MODE=.*/WARP_MODE=5/" /root/sbox/config
                      break
                      ;;
                  0)
                      # Exit the loop if option 0 is selected
                      echo "退出warp"
                      exit 0
                      ;;
                  *)
                      # Handle invalid input
                      echo "无效的输入，请重新输入"
                      ;;
              esac
          done
            doko_address="1.0.0.1"; doko_port=53
            [ -f /root/sbox/doko_target ] && read -r doko_address doko_port < /root/sbox/doko_target
            jq --arg warp_out "$warp_out" --arg doko_address "$doko_address" --argjson doko_port "${doko_port:-53}" \
              '(if ($warp_out | startswith("warp-")) then "wireguard-out" else $warp_out end) as $effective
               | (if $warp_out == "warp-IPv4-out" then "ipv4_only"
                  elif $warp_out == "warp-IPv6-out" then "ipv6_only"
                  elif $warp_out == "warp-IPv4-prefer-out" then "prefer_ipv4"
                  else "prefer_ipv6" end) as $strategy
               | .dns = ((.dns // {}) + {strategy: $strategy, final: "local-dns"})
               | .route.rules |= map(if .outbound then .outbound = $effective
                                       | if $warp_out == "doko" then .override_address = $doko_address | .override_port = $doko_port
                                         else del(.override_address, .override_port) end
                                     else . end)' \
              /root/sbox/sbconfig_server.json > /root/sbox/sbconfig_server.temp && mv /root/sbox/sbconfig_server.temp /root/sbox/sbconfig_server.json
            if [ "$warp_option" -ne 0 ]; then
              jq --arg warp_out "$warp_out" '.route.final = $warp_out' /root/sbox/sbconfig_server.json > /root/sbox/sbconfig_server.temp && mv /root/sbox/sbconfig_server.temp /root/sbox/sbconfig_server.json
            fi
            reload_singbox
            ;;
          3)
            info "请选择："
            echo ""
            info "1. 手动添加geosite分流（适配 sing-box 1.14)"
            info "2. 手动添加域名关键字匹配分流"
            info "0. 退出"
            echo ""

            read -p "请输入对应数字（0-2）: " user_input
            case $user_input in
                1)
                    while :; do
                      echo ""
                      warning "geosite分流为: "
                      #域名关键字为
                      jq '.route.rules[] | select(.rule_set) | .rule_set' /root/sbox/sbconfig_server.json
                      info "请选择操作："
                      echo "1. 添加geosite"
                      echo "2. 删除geosite"
                      echo "0. 退出"
                      echo ""

                      read -p "请输入对应数字（0-2）: " user_input

                      case $user_input in
                          1)
                            #add domain
                            read -p "请输入要添加的域名关键字（若要添加geosite-openai，输入openai）: " new_keyword
                            url="https://testingcf.jsdelivr.net/gh/MetaCubeX/meta-rules-dat@sing/geo/geosite/$new_keyword.srs"
                            formatted_keyword="geosite-$new_keyword"
                            # 检查是否存在相同的 geosite 关键字
                            if jq --arg formatted_keyword "$formatted_keyword" '.route.rules[1].rule_set | any(. == $formatted_keyword)' /root/sbox/sbconfig_server.json | grep -q "true"; then
                              echo "geosite已存在，不添加重复项: $formatted_keyword"
                            else
                              http_status=$(curl -s -o /dev/null -w "%{http_code}" "$url")

                              if [ "$http_status" -eq 200 ]; then
                                # 如果不存在，则添加
                                  new_rule='{
                                    "tag": "'"$formatted_keyword"'",
                                    "type": "remote",
                                    "format": "binary",
                                    "url": "https://testingcf.jsdelivr.net/gh/MetaCubeX/meta-rules-dat@sing/geo/geosite/'"$new_keyword"'.srs",
                                    "http_client": "direct-http"
                                  }'

                                jq --arg formatted_keyword "$formatted_keyword" '.route.rules[1].rule_set += [$formatted_keyword]' /root/sbox/sbconfig_server.json > /root/sbox/sbconfig_server.temp && mv /root/sbox/sbconfig_server.temp /root/sbox/sbconfig_server.json
                                jq --argjson new_rule "$new_rule" '.route.rule_set += [$new_rule]' /root/sbox/sbconfig_server.json > /root/sbox/sbconfig_server.temp && mv /root/sbox/sbconfig_server.temp /root/sbox/sbconfig_server.json

                                echo "geosite已添加: $new_rule"
                              else
                                echo "geosite srs文件不存在，请重新输入..."
                              fi
                            fi
                            ;;
                          2)
                            #delete domain keywords
                            read -p "请输入要删除的域名关键字（若要删除geosite-openai，输入openai） " keyword_to_delete
                            formatted_keyword="geosite-$keyword_to_delete"
                            if jq --arg formatted_keyword "$formatted_keyword" '.route.rules[1].rule_set | any(. == $formatted_keyword)' /root/sbox/sbconfig_server.json | grep -q "true"; then
                              jq --arg formatted_keyword "$formatted_keyword" '.route.rules[1].rule_set -= [$formatted_keyword]' /root/sbox/sbconfig_server.json > /root/sbox/sbconfig_server.temp && mv /root/sbox/sbconfig_server.temp /root/sbox/sbconfig_server.json
                              #卸载ruleset
                              jq --arg formatted_keyword "$formatted_keyword" 'del(.route.rule_set[] | select(.tag == $formatted_keyword))' /root/sbox/sbconfig_server.json > /root/sbox/sbconfig_server.temp && mv /root/sbox/sbconfig_server.temp /root/sbox/sbconfig_server.json
                              echo "域名关键字已删除: $formatted_keyword"
                            else
                              echo "域名关键字不存在，不执行删除操作: $formatted_keyword"
                            fi
                              ;;
                          0)
                              echo "退出"
                              break
                              ;;
                          *)
                              echo "无效的输入，请重新输入"
                              ;;
                      esac
                  done
                    break
                    ;;
                2)
                    while :; do
                      echo ""
                      warning "域名关键字为: "
                      #域名关键字为
                      jq '.route.rules[] | select(.domain_keyword) | .domain_keyword' /root/sbox/sbconfig_server.json
                      info "请选择操作："
                      echo "1. 添加域名关键字"
                      echo "2. 删除域名关键字"
                      echo "0. 退出"
                      echo ""

                      read -p "请输入对应数字（0-2）: " user_input

                      case $user_input in
                          1)
                            #add domain keywords
                            read -p "请输入要添加的域名关键字: " new_keyword
                            if jq --arg new_keyword "$new_keyword" '.route.rules[2].domain_keyword | any(. == $new_keyword)' /root/sbox/sbconfig_server.json | grep -q "true"; then
                              echo "域名关键字已存在，不添加重复项: $new_keyword"
                            else
                              jq --arg new_keyword "$new_keyword" '.route.rules[2].domain_keyword += [$new_keyword]' /root/sbox/sbconfig_server.json > /root/sbox/sbconfig_server.temp && mv /root/sbox/sbconfig_server.temp /root/sbox/sbconfig_server.json
                              echo "域名关键字已添加: $new_keyword"
                            fi
                            ;;
                          2)
                            #delete domain keywords
                            read -p "请输入要删除的域名关键字: " keyword_to_delete
                            if jq --arg keyword_to_delete "$keyword_to_delete" '.route.rules[2].domain_keyword | any(. == $keyword_to_delete)' /root/sbox/sbconfig_server.json | grep -q "true"; then
                              jq --arg keyword_to_delete "$keyword_to_delete" '.route.rules[2].domain_keyword -= [$keyword_to_delete]' /root/sbox/sbconfig_server.json > /root/sbox/sbconfig_server.temp && mv /root/sbox/sbconfig_server.temp /root/sbox/sbconfig_server.json
                              echo "域名关键字已删除: $keyword_to_delete"
                            else
                              echo "域名关键字不存在，不执行删除操作: $keyword_to_delete"
                            fi
                              ;;
                          0)
                              echo "退出"
                              break
                              ;;
                          *)
                              echo "无效的输入，请重新输入"
                              ;;
                      esac
                  done

                    break
                    ;;

                0)
                    # Exit the loop if option 0 is selected
                    echo "退出"
                    exit 0
                    ;;
                *)
                    # Handle invalid input
                    echo "无效的输入"
                    ;;
            esac
            reload_singbox
            break
            ;;
          5)
              disable_warp
              break
            ;;
          *)
              echo "退出"
              break
              ;;
        esac


        fi
        echo "配置文件更新成功"
    done
}
enable_warp(){
    #默认提供的warp节点
  while :; do
      warning "请选择是否需要注册warp"
      echo ""
      info "请选择选项："
      echo ""
      info "1. 使用绵羊提供的warp节点(默认)"
      info "2. 使用手动刷的warp节点"
      info "0. 退出"
      echo ""
      read -p "请输入对应数字（0-2）: " user_input
      user_input=${user_input:-1}
      case $user_input in
          1)
              v6="2606:4700:110:87ad:b400:91:eadb:887f"
              private_key="wIC19yRRSJkhVJcE09Qo9bE3P3PIwS3yyqyUnjwNO34="
              reserved="XiBe"
              break
              ;;
          2)
              warning "开始注册warp..."
              output=$(bash -c "$(curl -L warp-reg.vercel.app)")
              v6=$(echo "$output" | grep -oP '"v6": "\K[^"]+' | awk 'NR==2')
              private_key=$(echo "$output" | grep -oP '"private_key": "\K[^"]+')
              reserved=$(echo "$output" | grep -oP '"reserved_str": "\K[^"]+')
              break
              ;;
          0)
              # Exit the loop if option 0 is selected
              echo "退出"
              exit 0
              ;;
          *)
              # Handle invalid input
              echo "无效的输入，请重新输入"
              ;;
      esac
  done
      ipaddress="1.0.0.1"
      tport=53
      ssipaddress="1.0.0.1"
      sstport=53
      sspwd="8JCsPssfgS8tiRwiMlhARg=="
  while :; do
      warning "请选择需要设置的策略（默认为warp-v6优先）"
      echo ""
      info "请选择选项："
      echo ""
      info "1. Ipv6优先(默认)"
      info "2. Ipv4优先"
      info "3. 仅允许Ipv6"
      info "4. 仅允许Ipv4"
      info "5. 任意门链式解锁"
      info "6. ss链式解锁"
      info "0. 退出"
      echo ""
      read -p "请输入对应数字（0-6）: " user_input
      user_input=${user_input:-1}
      case $user_input in
          1)
              warp_out="warp-IPv6-prefer-out"
              sed -i "s/WARP_MODE=.*/WARP_MODE=0/" /root/sbox/config
              break
              ;;
          2)
              warp_out="warp-IPv4-prefer-out"
              sed -i "s/WARP_MODE=.*/WARP_MODE=1/" /root/sbox/config
              break
              ;;
          3)
              warp_out="warp-IPv6-out"
              sed -i "s/WARP_MODE=.*/WARP_MODE=2/" /root/sbox/config
              break
              ;;
          4)
              warp_out="warp-IPv4-out"
              sed -i "s/WARP_MODE=.*/WARP_MODE=3/" /root/sbox/config
              break
              ;;
          5)
              read -p "请输入落地机vps ip: " ssipaddress
              read -p "请输入落地机vps 端口: " sstport
              warp_out="doko"
              sed -i "s/WARP_MODE=.*/WARP_MODE=4/" /root/sbox/config
              break
              ;;
          6)
              read -p "请输入落地机vps ip: " ssipaddress
              read -p "请输入落地机vps 端口: " sstport
              read -p "请输入落地机vps ss密码: " sspwd
              warp_out="ss-out"
              sed -i "s/WARP_MODE=.*/WARP_MODE=5/" /root/sbox/config
              break
              ;;
          0)
              # Exit the loop if option 0 is selected
              echo "退出"
              exit 0
              ;;
          *)
              # Handle invalid input
              echo "无效的输入，请重新输入"
              ;;
      esac
  done

      reserved_json=$(reserved_to_json "$reserved")
      printf '%s %s\n' "$ipaddress" "$tport" > /root/sbox/doko_target; chmod 600 /root/sbox/doko_target
      jq --arg private_key "$private_key" --arg v6 "$v6" --argjson reserved "$reserved_json" --arg warp_out "$warp_out" --arg ipaddress "$ipaddress" --arg tport "$tport" --arg ssipaddress "$ssipaddress" --arg sstport "$sstport" --arg sspwd "$sspwd" '
          .dns = ((.dns // {}) + {final: "local-dns", strategy:
                (if $warp_out == "warp-IPv4-out" then "ipv4_only"
                 elif $warp_out == "warp-IPv6-out" then "ipv6_only"
                 elif $warp_out == "warp-IPv4-prefer-out" then "prefer_ipv4"
                 else "prefer_ipv6" end)})
          | .dns.servers = (if ((.dns.servers // []) | any(.tag == "local-dns")) then .dns.servers
                            else ((.dns.servers // []) + [{type: "local", tag: "local-dns"}]) end)
          | .http_clients = (if ((.http_clients // []) | any(.tag == "direct-http")) then .http_clients
                             else ((.http_clients // []) + [{tag: "direct-http", detour: "direct"}]) end)
          | .route = {
            "final": "direct",
            "default_domain_resolver": "local-dns",
            "default_http_client": "direct-http",
            "rules": [
              { "action": "sniff" },
              ({
                "rule_set": ["geosite-openai","geosite-netflix"],
                "outbound": (if ($warp_out | startswith("warp-")) then "wireguard-out" else $warp_out end)
              } + (if $warp_out == "doko" then {override_address: $ipaddress, override_port: ($tport | tonumber)} else {} end)),
              ({
                "domain_keyword": ["ipaddress"],
                "outbound": (if ($warp_out | startswith("warp-")) then "wireguard-out" else $warp_out end)
              } + (if $warp_out == "doko" then {override_address: $ipaddress, override_port: ($tport | tonumber)} else {} end))
            ],
            "rule_set": [
              {
                "tag": "geosite-openai",
                "type": "remote",
                "format": "binary",
                "url": "https://testingcf.jsdelivr.net/gh/MetaCubeX/meta-rules-dat@sing/geo/geosite/openai.srs",
                "http_client": "direct-http"
              },
              {
                "tag": "geosite-netflix",
                "type": "remote",
                "format": "binary",
                "url": "https://testingcf.jsdelivr.net/gh/MetaCubeX/meta-rules-dat@sing/geo/geosite/netflix.srs",
                "http_client": "direct-http"
              }
            ]
          }
          | .endpoints = (((.endpoints // []) | map(select(.tag != "wireguard-out"))) + [{
              "type": "wireguard",
              "tag": "wireguard-out",
              "address": ["172.16.0.2/32", ($v6 + "/128")],
              "private_key": $private_key,
              "mtu": 1280,
              "peers": [{
                "address": "162.159.192.1",
                "port": 2408,
                "public_key": "bmXOC+F1FxEMF9dyiK2H5/1SUtzH0JuVo51h2wPfgyo=",
                "allowed_ips": ["0.0.0.0/0", "::/0"],
                "reserved": $reserved
              }]
            }])
          | .outbounds |= map(if .tag == "direct" and (.domain_resolver | not)
                              then .domain_resolver = {server: "local-dns"} else . end)
          | .outbounds = (((.outbounds // []) | map(select(.tag != "warp-IPv4-out" and .tag != "warp-IPv6-out" and .tag != "warp-IPv6-prefer-out" and .tag != "warp-IPv4-prefer-out" and .tag != "wireguard-out" and .tag != "doko" and .tag != "ss-out"))) + [
            { "type": "direct", "tag": "doko" },
            {
              "type": "shadowsocks",
              "tag": "ss-out",
              "server": $ssipaddress,
              "server_port": ($sstport | tonumber),
              "method": "2022-blake3-aes-128-gcm",
              "password": $sspwd
            }
          ])' "/root/sbox/sbconfig_server.json" > /root/sbox/sbconfig_server.temp && mv /root/sbox/sbconfig_server.temp "/root/sbox/sbconfig_server.json"

      sed -i "s/WARP_ENABLE=FALSE/WARP_ENABLE=TRUE/" /root/sbox/config
      sed -i "s/WARP_OPTION=.*/WARP_OPTION=0/" /root/sbox/config
      reload_singbox
}

disable_warp(){
    jq '.route = {rules: [{action: "sniff"}], final: "direct"}
        | .outbounds |= map(select(.tag != "warp-IPv4-out" and .tag != "warp-IPv6-out" and .tag != "doko" and .tag != "ss-out" and .tag != "warp-IPv4-prefer-out" and .tag != "warp-IPv6-prefer-out" and .tag != "wireguard-out"))
        | if .endpoints then .endpoints |= map(select(.tag != "wireguard-out")) else . end' "/root/sbox/sbconfig_server.json" > /root/sbox/sbconfig_server.temp && mv /root/sbox/sbconfig_server.temp "/root/sbox/sbconfig_server.json"
    sed -i "s/WARP_ENABLE=TRUE/WARP_ENABLE=FALSE/" /root/sbox/config
    reload_singbox
}

update_singbox(){
    local tag
    tag=$(latest_singbox_tag false)
    info "更新 sing-box 到最新正式版 $tag ..."
    download_singbox "$tag" || { warning "更新失败，旧内核和服务未动"; return 1; }
    restart_singbox_with_rollback
}

generate_random_number() {
    # Generates an 8-digit random number
    echo $((10000000 + RANDOM % 90000000))
}
process_doko() {
  while :; do
      echo "已配置的任意门转发规则如下:"
      jq '.inbounds[] | select(.tag | startswith("direct-in")) | "\(.tag): 本机监听端口 \(.listen_port), 转发至ip \(.override_address), 转发至端口 \(.override_port)"' /root/sbox/sbconfig_server.json
      echo ""
      echo "选择操作:"
      echo "1. 添加规则"
      echo "2. 删除规则"
      echo "0. 退出"
      read -p "请输入选择的操作数字（0-2）: " choice
      case $choice in
          1)
              fport=$(generate_port "本机任意门入站")
              echo "本机端口为: $fport"
              read -p "请输入转发至的vps ip: " ipaddress
              read -p "请输入转发至的vps端口: " tport

              # Generate an 8-digit random number as tag_suffix
              tag_suffix=$(generate_random_number)

              tag="direct-in${tag_suffix}"

              jq --arg ipaddress "$ipaddress" --arg fport "$fport" --arg tport "$tport" --arg tag "$tag" '
                  .inbounds += [
                      {
                          "type": "direct",
                          "tag": $tag,
                          "listen": "::",
                          "listen_port": ($fport | tonumber),
                          "override_address": $ipaddress,
                          "override_port": ($tport | tonumber)
                      }
                  ]' "/root/sbox/sbconfig_server.json" > /root/sbox/sbconfig_server.temp && mv /root/sbox/sbconfig_server.temp "/root/sbox/sbconfig_server.json"
              echo "已添加任意门规则配置 ($tag)"
              reload_singbox
              ;;
          2)
              echo "请输入要删除的任意门规则标签 (例如：direct-in1): "
              read delete_tag
              jq 'del(.inbounds[] | select(.tag == $delete_tag))' --arg delete_tag "$delete_tag" "/root/sbox/sbconfig_server.json" > /root/sbox/sbconfig_server.temp && mv /root/sbox/sbconfig_server.temp "/root/sbox/sbconfig_server.json"
              echo "已删除任意门规则 ($delete_tag)"
              reload_singbox
              ;;
          0)
              echo "退出"
              ;;
          *)
              echo "无效的选择"
              ;;
      esac
    done
}
process_dokoko() {
    warning "任意门落地机设置，目前只支持解锁使用443端口的网站"
    #TODO 目前只支持点对点操作，一台解锁对一台待解锁（为了防止端口直接暴露被利用），可以尝试使用singbox的路由规则，筛选入站的流量再流出，文档https://sing-box.sagernet.org/zh/configuration/route/rule/
    config_file="/root/sbox/sbconfig_server.json"
    tag="direct-in"
    existing_port=$(jq -r --arg tag "$tag" '.inbounds[] | select(.tag == $tag) | .listen_port' "$config_file")
    existing_ip=$(jq -r --arg tag "$tag" '.inbounds[] | select(.tag == $tag) | .listen' "$config_file")

    if [ -n "$existing_port" ]; then
        echo "已存在的监听为: $existing_ip : $existing_port "
        read -p "是否删除已存在的配置？ (y/n): " delete_option
        if [ "$delete_option" = "y" ]; then
            jq --arg tag "$tag" '.inbounds = (.inbounds | map(select(.tag != $tag)))' "$config_file" > "${config_file}.temp" && mv "${config_file}.temp" "$config_file"
            echo "已删除配置"
            systemctl restart sing-box
        else
            echo "未删除配置"
        fi
    else
        while true; do
            read -p "请输入解锁服务监听端口: " fport
            if [[ -n "$fport" && "$fport" =~ ^[0-9]+$ ]]; then
                break
            else
                warning "端口必须为非空数字，请重新输入."
            fi
        done
        while true; do
          read -p "请输入被解锁机vps ip: " fip
          ip_regex="^([0-9]{1,3}\.){3}[0-9]{1,3}$"
          if [[ $fip =~ $ip_regex ]]; then
              break
          else
              warning "输入的IP地址格式不合法"
          fi
        done
        jq --arg fport "$fport" --arg fip "$fip" '
            .inbounds += [
                {
                    "type": "direct",
                    "tag": "direct-in",
                    "listen": $fip,
                    "listen_port": ($fport | tonumber),
                    "override_port": 443
                }
            ]' "$config_file" > "${config_file}.temp" && mv "${config_file}.temp" "$config_file"
        echo "已添加任意门解锁机配置"
        reload_singbox
    fi
}

process_ssko() {
    warning "开始SS落地机设置"
    config_file="/root/sbox/sbconfig_server.json"
    tag="ss-in"
    existing_port=$(jq -r --arg tag "$tag" '.inbounds[] | select(.tag == $tag) | .listen_port' "$config_file")
    existing_pwd=$(jq -r --arg tag "$tag" '.inbounds[] | select(.tag == $tag) | .password' "$config_file")
    server_ip=$(grep -o "SERVER_IP='[^']*'" /root/sbox/config | awk -F"'" '{print $2}')

    if [ -n "$existing_port" ]; then
        info "已存在ss入站配置,监听端口号为: $existing_port"
        info "已存在ss入站配置,密码为: $existing_pwd"
        info "本机ip为: $server_ip"
        echo ""
        read -p "是否删除已存在的配置？ (y/n): " delete_option
        if [ "$delete_option" = "y" ]; then
            jq --arg tag "$tag" '.inbounds = (.inbounds | map(select(.tag != $tag)))' "$config_file" > "${config_file}.temp" && mv "${config_file}.temp" "$config_file"
            echo "已删除配置"
            reload_singbox
        else
            echo "未删除配置"
        fi
    else
        while true; do
            read -p "请输入解锁服务监听端口: " fport
            if [[ -n "$fport" && "$fport" =~ ^[0-9]+$ ]]; then
                break
            else
                warning "端口必须为非空数字，请重新输入."
            fi
        done
        sspwd=$(/root/sbox/sing-box generate rand 16 --base64)
        info "监听端口号为: $fport"
        info "ss密码为：$sspwd"
        info "本机ip为: $server_ip"
        jq --arg sspwd "$sspwd" --arg fport "$fport" '
            .inbounds += [
                {   
                    "type": "shadowsocks",
                    "tag": "ss-in",
                    "listen": "::",
                    "listen_port": ($fport | tonumber),
                    "method": "2022-blake3-aes-128-gcm",
                    "password": $sspwd
                }
            ]' "$config_file" > "${config_file}.temp" && mv "${config_file}.temp" "$config_file"
        echo "已添加ss解锁机配置"
        reload_singbox
    fi
}

process_singbox() {
  while :; do
    echo ""
    echo ""
    info "请选择选项："
    echo ""
    info "1. 重启sing-box"
    info "2. 更新sing-box内核"
    info "3. 查看sing-box状态"
    info "4. 查看sing-box实时日志"
    info "5. 查看sing-box服务端配置"
    info "6. 切换SINGBOX内核版本"
    info "0. 退出"
    echo ""
    read -p "请输入对应数字（0-6）: " user_input
    echo ""
    case "$user_input" in
        1)
            warning "重启sing-box..."
            # 检查配置
            if /root/sbox/sing-box check -c /root/sbox/sbconfig_server.json; then
                info "检查配置文件，启动服务..."
                systemctl restart sing-box
            fi
            info "重启完成"
            break
            ;;
        2)
            update_singbox
            break
            ;;
        3)
            warning "singbox基本信息如下(ctrl+c退出)"
            systemctl status sing-box
            break
            ;;
        4)
            warning "singbox日志如下(ctrl+c退出)："
            journalctl -u sing-box -o cat -f
            break
            ;;
        5)
            echo "singbox服务端如下："
            cat /root/sbox/sbconfig_server.json
            break
            ;;
        6)
            change_singbox
            break
            ;;
        0)
          echo "退出"
          break
          ;;
        *)
            echo "请输入正确选项: 0-6"
            ;;
    esac
  done
}

process_hy2hopping(){
        while :; do
          ishopping=$(grep '^HY_HOPPING=' /root/sbox/config | cut -d'=' -f2)
          if [ "$ishopping" = "FALSE" ]; then
              warning "开始设置端口跳跃范围..."
              enable_hy2hopping       
          else
              warning "端口跳跃已开启"
              echo ""
              info "请选择选项："
              echo ""
              info "1. 关闭端口跳跃"
              info "2. 重新设置"
              info "3. 查看规则"
              info "0. 退出"
              echo ""
              read -p "请输入对应数字（0-3）: " hopping_input
              echo ""
              case $hopping_input in
                1)
                  disable_hy2hopping
                  echo "端口跳跃规则已删除"
                  break
                  ;;
                2)
                  disable_hy2hopping
                  echo "端口跳跃规则已删除"
                  echo "开始重新设置端口跳跃"
                  enable_hy2hopping
                  break
                  ;;
                3)
                  # 查看NAT规则
                  iptables -t nat -L -n -v | grep "udp"
                  ip6tables -t nat -L -n -v | grep "udp"
                  break
                  ;;
                0)
                  echo "退出"
                  break
                  ;;
                *)
                  echo "无效的选项,请重新选择"
                  ;;
              esac
          fi
        done
}
# 开启hysteria2端口跳跃
enable_hy2hopping(){
    hint "开启端口跳跃..."
    warning "注意: 端口跳跃范围不要覆盖已经占用的端口，否则会错误！"
    hy_current_port=$(jq -r '.inbounds[] | select(.tag == "hy2-in") | .listen_port' /root/sbox/sbconfig_server.json)
    read -p "输入UDP端口范围的起始值(默认50000): " -r start_port
    start_port=${start_port:-50000}
    read -p "输入UDP端口范围的结束值(默认51000): " -r end_port
    end_port=${end_port:-51000}
    iptables -t nat -A PREROUTING -i eth0 -p udp --dport $start_port:$end_port -j DNAT --to-destination :$hy_current_port
    ip6tables -t nat -A PREROUTING -i eth0 -p udp --dport $start_port:$end_port -j DNAT --to-destination :$hy_current_port

    sed -i "s/HY_HOPPING=FALSE/HY_HOPPING=TRUE/" /root/sbox/config
}

disable_hy2hopping(){
  echo "正在关闭端口跳跃..."
  iptables -t nat -F PREROUTING >/dev/null 2>&1
  ip6tables -t nat -F PREROUTING >/dev/null 2>&1
  sed -i "s/HY_HOPPING=TRUE/HY_HOPPING=FALSE/" /root/sbox/config
  #TOREMOVE compatible with legacy users
  sed -i "s/HY_HOPPING='TRUE'/HY_HOPPING=FALSE/" /root/sbox/config
  echo "关闭完成"
}

#--------------------------------
print_with_delay "Hysteria2 脚本 by 绵阿羊（sing-box 最新正式版）" 0.03
echo ""
echo ""
install_pkgs
# Check if reality.json, sing-box, and sing-box.service already exist
if [ -f "/root/sbox/sbconfig_server.json" ] && [ -f "/root/sbox/config" ] && [ -f "/root/sbox/mianyang.sh" ] && [ -f "/root/sbox/sing-box" ] && [ -f "/etc/systemd/system/sing-box.service" ]; then
    install_shortcut
    echo ""
    warning "sing-box Hysteria2 已安装"
    show_status
    echo ""
    hint "=======常规配置========="
    warning "请选择选项:"
    echo ""
    info "1. 重新安装"
    info "2. 修改配置"
    info "3. 显示客户端配置"
    info "4. sing-box基础操作"
    info "5. 网络调优+BBR/BBRv3（UDP缓冲/TCP加速）"
    info "6. 流媒体解锁"
    info "7. hysteria2端口跳跃"
    info "8. 本机添加任意门中转规则（本机做中转机）"
    info "0. 卸载"
    echo ""
    hint "=======落地机解锁配置======"
    echo ""
    info "9.  落地机任意门解锁（本机做解锁机）"
    info "10. 落地机ss解锁（本机做解锁机）"
    info "11. 重新生成安卓/iOS短链（旧链接失效）"
    info "12. 设置客户端带宽（HY2 测速慢先调这个）"
    info "13. 服务器带宽测速（查瓶颈）"
    echo ""
    hint "========================="
    echo ""
    read -p "请输入对应数字 (0-13): " choice

    case $choice in
      1)
          uninstall_singbox
        ;;
      2)
          modify_singbox
          show_client_configuration
          exit 0
        ;;
      3)  
          show_client_configuration
          exit 0
      ;;	
      4)  
          process_singbox
          exit 0
          ;;
      5)
          net_tuning_menu
          mianyang
          exit 0
          ;;
      6)
          process_warp
          exit 0
          ;;
      7)
          process_hy2hopping
          exit 0
          ;;
      8) 
          process_doko
          exit 0
          ;;
      9) 
          process_dokoko
          exit 0
          ;;
      10) 
          process_ssko
          exit 0
          ;;
      13)
          server_speedtest
          exit 0
          ;;
      12)
          set_client_bandwidth
          exit 0
          ;;
      11)
          rotate_share_token
          exit 0
          ;;
      0)
          uninstall_singbox
	        exit 0
          ;;
      *)
          echo "选择错误，退出"
          exit 1
          ;;
	esac
	fi

mkdir -p "/root/sbox/"

install_singbox
echo ""
echo ""

# hysteria2
warning "开始配置hysteria2..."
echo ""
hy_password=$(/root/sbox/sing-box generate rand --hex 8)
info "password: $hy_password"
echo ""
hy_port=$(generate_port "HYSTERIA2")
info "生成的端口号为: $hy_port"
read -p "输入自签证书域名 (默认为: bing.com): " hy_server_name
hy_server_name=${hy_server_name:-bing.com}
mkdir -p /root/sbox/self-cert/ && openssl ecparam -genkey -name prime256v1 -out /root/sbox/self-cert/private.key && openssl req -new -x509 -days 36500 -key /root/sbox/self-cert/private.key -out /root/sbox/self-cert/cert.pem -subj "/CN=${hy_server_name}"
info "自签证书生成完成,保存于/root/sbox/self-cert/"
echo ""
echo ""
#get ip
server_ip=$(curl -s4m8 ip.sb -k) || server_ip=$(curl -s6m8 ip.sb -k)

#generate config
cat > /root/sbox/config <<EOF
# VPS ip
SERVER_IP='$server_ip'
# Hysteria2
HY_SERVER_NAME='$hy_server_name'
HY_HOPPING=FALSE
HY_UP_MBPS=0
HY_DOWN_MBPS=0
# Warp
WARP_ENABLE=FALSE
# 1 2 3 4
WARP_MODE=1
# 0 局部分流 1 全局分流
WARP_OPTION=0
EOF

#generate singbox server config
cat > /root/sbox/sbconfig_server.json << EOF
{
  "log": {
    "disabled": false,
    "level": "warn",
    "timestamp": true
  },
  "dns": {
    "servers": [
      { "type": "local", "tag": "local-dns" }
    ]
  },
  "inbounds": [
    {
        "type": "hysteria2",
        "tag": "hy2-in",
        "listen": "::",
        "listen_port": $hy_port,
        "users": [
            {
                "password": "$hy_password"
            }
        ],
        "tls": {
            "enabled": true,
            "alpn": [
                "h3"
            ],
            "certificate_path": "/root/sbox/self-cert/cert.pem",
            "key_path": "/root/sbox/self-cert/private.key"
        }
    }
  ],
    "outbounds": [
        {
            "type": "direct",
            "tag": "direct",
            "domain_resolver": { "server": "local-dns" }
        }
    ],
  "route": {
    "rules": [
      { "action": "sniff" }
    ],
    "final": "direct",
    "default_domain_resolver": "local-dns"
  }
}
EOF

cat > /etc/systemd/system/sing-box.service <<EOF
[Unit]
After=network.target nss-lookup.target
[Service]
User=root
WorkingDirectory=/root/sbox
CapabilityBoundingSet=CAP_NET_ADMIN CAP_NET_BIND_SERVICE CAP_NET_RAW
AmbientCapabilities=CAP_NET_ADMIN CAP_NET_BIND_SERVICE CAP_NET_RAW
Environment=GOMEMLIMIT=384MiB
Environment=GOGC=50
ExecStart=/root/sbox/sing-box run -c /root/sbox/sbconfig_server.json
ExecReload=/bin/kill -HUP \$MAINPID
Restart=on-failure
RestartSec=10
LimitNOFILE=infinity
[Install]
WantedBy=multi-user.target
EOF

if /root/sbox/sing-box check -c /root/sbox/sbconfig_server.json; then
    hint "check config profile..."
    systemctl daemon-reload
    systemctl enable sing-box > /dev/null 2>&1
    systemctl start sing-box
    systemctl restart sing-box
    install_shortcut
    enable_bbr
    show_client_configuration
    warning "输入mianyang,即可打开面板"
else
    error "配置文件检查失败，启动失败!"
fi
