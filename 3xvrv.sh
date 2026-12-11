#!/bin/bash
# ============================================================
# 3X-UI + VLESS REALITY 一键安装脚本
# 支持：Ubuntu 22.04+ / Debian 12+ / RHEL 9+ 系（x86_64/aarch64）
# 安装配置见 3xvrv.conf，节点模板见 ref/node.json。
# 运行 bash 3xvrv.sh --help 查看本地和在线安装命令。
# ============================================================

RAW_BASE_URL="https://raw.githubusercontent.com/syklabs/3xui-vless-reality-vision/main"
SUB_SCHEME=""
DB="/etc/x-ui/x-ui.db"
CERT_DIR="/etc/x-ui/cert"
XUI_BIN="${XUI_MAIN_FOLDER:-/usr/local/x-ui}/x-ui"

SERVER_IP="${SERVER_IP:-}"
COUNTRY_CODE="${COUNTRY_CODE:-}"
PANEL_PASS="${PANEL_PASS:-}"
PANEL_PATH="${PANEL_PATH:-}"
PANEL_TOKEN="${PANEL_TOKEN:-}"
VLESS_UUID="${VLESS_UUID:-}"
VLESS_SUB_ID="${VLESS_SUB_ID:-}"
SHORT_ID="${SHORT_ID:-}"
PUBLIC_KEY="${PUBLIC_KEY:-}"
PRIVATE_KEY="${PRIVATE_KEY:-}"
SUB_PATH="${SUB_PATH:-}"
CLASH_PATH="${CLASH_PATH:-}"
SUB_URL="${SUB_URL:-}"
CLASH_URL="${CLASH_URL:-}"
BASIC_URL="${BASIC_URL:-}"
OS_FAMILY="${OS_FAMILY:-}"
ARCH="${ARCH:-}"
XRAY_ARCH="${XRAY_ARCH:-}"
PKG_MGR="${PKG_MGR:-}"

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[0;33m'
CYAN='\033[0;36m'
NC='\033[0m'

info()    { printf '%b[INFO]%b  %s\n' "$CYAN" "$NC" "$*"; }
warn()    { printf '%b[WARN]%b  %s\n' "$YELLOW" "$NC" "$*"; }
error()   { printf '%b[ERROR]%b %s\n' "$RED" "$NC" "$*" >&2; exit 1; }
success() { printf '%b[ OK ]%b    %s\n' "$GREEN" "$NC" "$*"; }
title()   { printf '\n%b========== %s ==========%b\n' "$CYAN" "$1" "$NC"; }

usage() {
    cat <<EOF
用法（安装或卸载请在 root Bash 中执行）：
  bash 3xvrv.sh --sub-http  [--config 文件]   安装，订阅使用 HTTP
  bash 3xvrv.sh --sub-https [--config 文件]   安装，订阅使用 HTTPS（自签名证书）
  bash 3xvrv.sh --uninstall                 卸载面板、节点配置及数据库
  bash 3xvrv.sh --help                      显示帮助（也可使用 -h）

在线安装：
  bash <(curl -fsSL "$RAW_BASE_URL/3xvrv.sh") --sub-https

安装请选择一种订阅协议。面板始终使用 HTTPS 自签名证书。
可用 --config 指定本地配置。默认读取脚本同目录的 3xvrv.conf 和 ref/node.json，
缺少本地文件或通过进程替换运行时，从 GitHub 获取相应文件。
EOF
}

# 从脚本目录读取资源。进程替换提供的是管道，直接使用 GitHub 上的资源。
read_asset() {
    local asset="$1" file="${2:-}" local_file url
    if [[ -z "$file" && -f "${BASH_SOURCE[0]}" ]]; then
        local_file="$(dirname -- "${BASH_SOURCE[0]}")/$asset"
        if [[ -e "$local_file" || -L "$local_file" ]]; then
            file="$local_file"
        fi
    fi
    if [[ -n "$file" ]]; then
        [[ -f "$file" && -r "$file" ]] || error "找不到可读的本地文件：$file"
        info "读取本地文件：$file" >&2
        cat -- "$file" || error "读取本地文件失败：$file"
        return
    fi

    command -v curl >/dev/null 2>&1 || error "下载 $asset 需要 curl，请先安装 curl"
    url="$RAW_BASE_URL/$asset"
    info "从 GitHub 下载：$url" >&2
    curl -fsSL --connect-timeout 10 --max-time 30 "$url" || error "下载失败：$url"
}

# 按字面值解析配置，保留节点名中的空格和符号。
load_config() {
    local contents line key value
    local -A config=()
    contents=$(read_asset 3xvrv.conf "$1") || exit 1
    contents="${contents#$'\xef\xbb\xbf'}"
    while IFS= read -r line; do
        line="${line%$'\r'}"
        case "$line" in
            ''|\#*) continue ;;
            *=*) key="${line%%=*}" ;;
            *) error "配置必须使用 KEY=VALUE 格式" ;;
        esac
        case "$key" in
            PANEL_VERSION|PANEL_PORT|SUB_PORT|PANEL_USER|VLESS_PORT|VLESS_SNI|VLESS_FLOW|VLESS_NETWORK|VLESS_FINGERPRINT|NODE_NAME)
                config[$key]="${line#*=}"
                ;;
            *) error "未知的配置项：$key" ;;
        esac
    done <<< "$contents"

    for key in PANEL_VERSION PANEL_PORT SUB_PORT PANEL_USER VLESS_PORT VLESS_SNI VLESS_FLOW VLESS_NETWORK VLESS_FINGERPRINT NODE_NAME; do
        value="${config[$key]:-}"
        [[ "$key" == NODE_NAME || -n "$value" ]] || error "配置缺少 $key 的值"
        case "$key" in
            PANEL_PORT|SUB_PORT|VLESS_PORT|NODE_NAME) value="${!key:-$value}" ;;
            PANEL_VERSION|VLESS_SNI|VLESS_FLOW|VLESS_NETWORK|VLESS_FINGERPRINT)
                [[ "$value" =~ ^[A-Za-z0-9._-]+$ ]] || error "配置项 $key 的值无效"
                ;;
        esac
        printf -v "$key" '%s' "$value"
    done
}

_gen_uuid() {
    local uuid h
    uuid=$(cat /proc/sys/kernel/random/uuid 2>/dev/null || true)
    if [[ "$uuid" =~ ^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$ ]]; then
        printf '%s\n' "${uuid,,}"
        return 0
    fi
    h=$(openssl rand -hex 16)
    printf '%s-%s-4%s-%x%s-%s\n' \
        "${h:0:8}" "${h:8:4}" "${h:13:3}" \
        "$(( (16#${h:16:1} & 3) | 8 ))" "${h:17:3}" "${h:20:12}"
}

os_family() {
    case "$1" in
        ubuntu|debian) echo debian ;;
        centos|rhel|rocky|almalinux) echo rhel ;;
        *) return 1 ;;
    esac
}

version_ok() {
    local id="$1" version="$2" major
    major="${version%%.*}"
    [[ "$major" =~ ^[0-9]+$ ]] || return 1
    case "$id" in
        ubuntu) (( major >= 22 )) ;;
        debian) (( major >= 12 )) ;;
        centos|rhel|rocky|almalinux) (( major >= 9 )) ;;
        *) return 1 ;;
    esac
}

detect_os() {
    # shellcheck source=/dev/null
    . /etc/os-release
    OS_FAMILY=$(os_family "${ID:-}") \
        || error "不支持的系统：${ID:-unknown}；仅支持矩阵列出的 ID"
    version_ok "${ID:-}" "${VERSION_ID:-}" \
        || error "系统版本过低或未列出：${ID:-unknown} ${VERSION_ID:-unknown}"
}

detect_pkg_mgr() {
    if command -v apt-get >/dev/null 2>&1; then
        PKG_MGR=apt
    elif command -v dnf >/dev/null 2>&1; then
        PKG_MGR=dnf
    else
        error "未找到 apt-get/dnf"
    fi
}

install_deps() {
    case "$PKG_MGR" in
        apt) apt-get update -qq
             apt-get install -y -qq curl openssl sqlite3 ca-certificates iproute2 jq ;;
        dnf) dnf install -y -q curl openssl sqlite ca-certificates iproute jq ;;
        *) error "未识别的包管理器：${PKG_MGR:-unknown}" ;;
    esac
    local c
    for c in curl openssl sqlite3 ss jq; do
        command -v "$c" >/dev/null 2>&1 || error "依赖缺失：$c"
    done
}

validate_port() {
    local name="$1" port="$2"
    [[ "$port" =~ ^[0-9]{1,5}$ ]] || error "${name} 不是合法端口：${port}"
    (( 10#$port >= 1 && 10#$port <= 65535 )) \
        || error "${name} 超出范围：${port}"
    printf -v "$name" '%d' "$(( 10#$port ))"
}

validate_ports() {
    validate_port PANEL_PORT "$PANEL_PORT"
    validate_port VLESS_PORT "$VLESS_PORT"
    validate_port SUB_PORT "$SUB_PORT"
    [[ "$PANEL_PORT" != "$VLESS_PORT" && "$PANEL_PORT" != "$SUB_PORT" && "$VLESS_PORT" != "$SUB_PORT" ]] \
        || error "PANEL_PORT、VLESS_PORT 和 SUB_PORT 必须使用不同的端口"
}

node_name() {
    local cc="${1:-}" hi lo h1 h2 flag
    if [[ "$cc" =~ ^[A-Za-z]{2}$ && "${cc^^}" != "XX" ]]; then
        cc="${cc^^}"
        printf -v hi '%d' "'${cc:0:1}"
        printf -v lo '%d' "'${cc:1:1}"
        # 区域指示符 A 的 UTF-8 末字节是 A6，其余字母依次 +1
        printf -v h1 '%02X' $(( 0xA6 + hi - 65 ))
        printf -v h2 '%02X' $(( 0xA6 + lo - 65 ))
        printf -v flag '%b' "\\xF0\\x9F\\x87\\x${h1}\\xF0\\x9F\\x87\\x${h2}"
    else
        printf -v flag '\xF0\x9F\x8C\x90'
    fi
    printf '%s syk %s\n' "$flag" "$(openssl rand -hex 2)"
}

port_warning() {
    [[ "${1:-}" == "443" ]] && return 0
    cat <<'EOF'
⚠️ 当前端口非 443，容易被 GFW 封禁。你可以二选一：

1. 将端口修改为 443（确认没有其它服务占用该端口）：
   入站 -> 编辑 -> 基础配置 -> 端口：443

2. 使用 nginx 代理 443，通过 stream 转发到本端口，3x-ui 同步配置：
    - 入站 -> 编辑 -> 传输 -> Proxy Protocol
        如果不开这个，xray 会把 nginx 发来的 PROXY 头当成 TLS 数据，直接连不上。
        反过来，如果以后不走 nginx 了，这个开关必须关掉。
    - 主机 -> 添加主机 -> 填写`备注(stream-443)`, `入站`, `端口(443)`
        包装已有`入站`，改动入站的连接信息
EOF
}

is_ipv4() {
    local ip="$1" octet
    [[ "$ip" =~ ^([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})$ ]] || return 1
    for octet in "${BASH_REMATCH[@]:1}"; do
        (( 10#$octet <= 255 )) || return 1
    done
}

normalize_path() {
    local p="$1"
    [[ "$p" == /* ]] || p="/$p"
    [[ "$p" == */ ]] || p="$p/"
    printf '%s' "$p"
}

build_url() {
    local base="$1" path="$2" id="$3"
    printf '%s%s%s' "$base" "$(normalize_path "$path")" "$id"
}

read_setting() {
    sqlite3 "$DB" "SELECT value FROM settings WHERE key='$1' ORDER BY id LIMIT 1;"
}

# key/value 只允许来自脚本内部常量或已校验的端口数字。
set_setting() {
    local key="$1" value="$2"
    sqlite3 "$DB" "
        UPDATE settings SET value='${value}' WHERE key='${key}';
        INSERT INTO settings(key, value)
        SELECT '${key}', '${value}'
        WHERE NOT EXISTS (SELECT 1 FROM settings WHERE key='${key}');
    "
}

assert_sub_transport() {
    local cert key
    cert=$(read_setting subCertFile) || return 1
    key=$(read_setting subKeyFile) || return 1
    case "$SUB_SCHEME" in
        http) [[ -z "$cert" && -z "$key" ]] ;;
        https) [[ -n "$cert" && -f "$cert" && -n "$key" && -f "$key" ]] ;;
        *) return 1 ;;
    esac
}

verify_sub_endpoints() {
    local code
    local tls_args=()
    if [[ "$SUB_SCHEME" == "https" ]]; then
        tls_args=(--insecure)
    fi
    code=$(curl -s "${tls_args[@]}" --noproxy '*' --max-time 3 -o /dev/null -w '%{http_code}' \
        "${SUB_SCHEME}://127.0.0.1:${SUB_PORT}$(normalize_path "$SUB_PATH")${VLESS_SUB_ID}") || return 1
    [[ "$code" == "200" ]] || return 1
    code=$(curl -s "${tls_args[@]}" --noproxy '*' --max-time 3 -o /dev/null -w '%{http_code}' \
        "${SUB_SCHEME}://127.0.0.1:${SUB_PORT}$(normalize_path "$CLASH_PATH")${VLESS_SUB_ID}") || return 1
    [[ "$code" == "200" ]]
}

configure_subscription() {
    local sub_path clash_path
    set_setting subEnable true
    set_setting subClashEnable true
    set_setting subPort "$SUB_PORT"

    # x-ui cert 同时为面板和订阅写入证书；HTTP 模式只清空订阅证书。
    if [[ "$SUB_SCHEME" == "http" ]]; then
        set_setting subCertFile ""
        set_setting subKeyFile ""
    fi
    assert_sub_transport || error "订阅 ${SUB_SCHEME^^} 配置未生效，请检查订阅证书设置"

    sub_path=$(read_setting subPath 2>/dev/null || true)
    clash_path=$(read_setting subClashPath 2>/dev/null || true)

    [[ "$(read_setting subClashEnable)" == "true" ]] \
        || error "subClashEnable 写入失败"
    [[ "$(read_setting subPort)" == "$SUB_PORT" ]] \
        || error "subPort 写入失败"
    [[ -n "$sub_path" ]] \
        || error "3x-ui 未生成订阅路径，请检查数据库或版本"
    [[ -n "$clash_path" ]] \
        || error "3x-ui 未生成 Clash 订阅路径，请检查数据库或版本"
}

port_in_use() {
    local port="$1" listeners
    listeners=$(ss -H -tlnp 2>/dev/null || true)
    grep -Eq "[:.]${port}[[:space:]]" <<<"$listeners"
}

preflight() {
    title "检测服务器环境"

    ARCH=$(uname -m)
    case "$ARCH" in
        x86_64)  XRAY_ARCH="amd64" ;;
        aarch64) XRAY_ARCH="arm64" ;;
        *)       error "不支持的系统架构：$ARCH" ;;
    esac

    detect_os
    validate_ports

    if [[ -f "$DB" ]] || command -v x-ui >/dev/null 2>&1; then
        warn "检测到 3X-UI 已安装。为防止配置被覆盖，脚本已停止执行。"
        info "如需卸载后重装，请重新运行安装脚本并传入 --uninstall"
        exit 0
    fi
}

prepare() {
    title "安装系统依赖"
    detect_pkg_mgr
    install_deps
    success "依赖安装完成"
}

detect_env() {
    title "探测服务器网络"
    local trace=""
    if [[ -z "$SERVER_IP" || -z "$COUNTRY_CODE" ]]; then
        trace=$(curl -fsS4 --max-time 5 https://www.cloudflare.com/cdn-cgi/trace 2>/dev/null || true)
    fi
    if [[ -z "$SERVER_IP" ]]; then
        SERVER_IP=$(sed -n 's/^ip=//p' <<<"$trace" | head -n 1)
    fi
    if [[ -z "$COUNTRY_CODE" ]]; then
        COUNTRY_CODE=$(sed -n 's/^loc=//p' <<<"$trace" | head -n 1)
    fi

    is_ipv4 "$SERVER_IP" || error "无法获取合法的服务器 IPv4 地址，请通过 SERVER_IP 环境变量指定"
    [[ -n "$NODE_NAME" ]] || NODE_NAME=$(node_name "$COUNTRY_CODE")
    info "服务器公网 IP：${SERVER_IP}，国家码：${COUNTRY_CODE:-unknown}，节点名：${NODE_NAME}"

    local port
    for port in "$PANEL_PORT" "$VLESS_PORT" "$SUB_PORT"; do
        if port_in_use "$port"; then
            warn "端口 ${port} 已被占用，以下进程正在使用它："
            ss -H -tlnp 2>/dev/null | grep -E "[:.]${port}[[:space:]]" || true
            error "请先释放端口 ${port}，或修改 3xvrv.conf 中对应的端口设置后重试"
        fi
    done
    info "端口检测通过，${PANEL_PORT}、${VLESS_PORT}、${SUB_PORT} 可用"
}

setup_params() {
    title "生成配置参数"
    PANEL_PASS=$(openssl rand -hex 12)
    PANEL_PATH=$(normalize_path "/$(openssl rand -hex 6)/")
    VLESS_UUID=$(_gen_uuid)
    VLESS_SUB_ID=$(openssl rand -hex 8)

    [[ "$VLESS_UUID" =~ ^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$ ]] \
        || error "UUID 生成失败：$VLESS_UUID"
    [[ "$VLESS_SUB_ID" =~ ^[0-9a-f]{16}$ ]] \
        || error "SubId 生成失败：$VLESS_SUB_ID"

    info "配置参数生成完成"
    info "面板路径：${PANEL_PATH}"
}

install_3xui() {
    title "安装 3X-UI 面板"
    local installer_3xui="/tmp/3xui_install.sh" version
    info "目标 3X-UI 版本：$PANEL_VERSION"
    curl -fsSL "https://raw.githubusercontent.com/Mhsanaei/3x-ui/${PANEL_VERSION}/install.sh" \
        -o "$installer_3xui" || error "下载 3X-UI 安装脚本失败"

    XUI_NONINTERACTIVE=1 XUI_DB_TYPE=sqlite XUI_SSL_MODE=none \
        bash "$installer_3xui" "$PANEL_VERSION" </dev/null \
        || error "3X-UI 安装失败，请检查网络连接"

    command -v x-ui >/dev/null 2>&1 || error "3X-UI 安装失败：未找到 x-ui 管理脚本"
    [[ -x "$XUI_BIN" ]] || error "3X-UI 安装失败：未找到主程序 $XUI_BIN"
    version=$("$XUI_BIN" -v 2>/dev/null | head -n 1 || true)
    success "3X-UI 安装完成：${version:-未知版本}"
}

configure_panel() {
    title "配置面板与订阅"
    systemctl stop x-ui 2>/dev/null || true

    [[ -x "$XUI_BIN" ]] || error "未找到 3X-UI 主程序：$XUI_BIN"
    "$XUI_BIN" setting -username "$PANEL_USER" -password "$PANEL_PASS" \
        -port "$PANEL_PORT" -webBasePath "$PANEL_PATH" >/dev/null \
        || error "面板账号或端口写入失败"

    [[ "$(read_setting webPort 2>/dev/null || true)" == "$PANEL_PORT" ]] \
        || error "面板端口未写入数据库，检查 $XUI_BIN setting"
    [[ "$(read_setting webBasePath 2>/dev/null || true)" == "$PANEL_PATH" ]] \
        || error "面板路径未写入数据库，检查 $XUI_BIN setting"

    mkdir -p "$CERT_DIR"
    chmod 700 "$CERT_DIR"
    openssl req -x509 -newkey rsa:2048 -nodes -days 3650 \
        -keyout "${CERT_DIR}/private.key" \
        -out "${CERT_DIR}/cert.crt" \
        -subj "/CN=${SERVER_IP}" \
        -addext "subjectAltName=IP:${SERVER_IP}" >/dev/null 2>&1 \
        || error "自签名证书生成失败"
    chmod 600 "${CERT_DIR}/private.key"

    "$XUI_BIN" cert -webCert "${CERT_DIR}/cert.crt" -webCertKey "${CERT_DIR}/private.key" >/dev/null \
        || error "x-ui cert 证书写入失败"

    configure_subscription

    local token_out
    token_out=$("$XUI_BIN" setting -getApiToken -tokenScope admin 2>/dev/null) \
        || error "API Token 生成失败"
    PANEL_TOKEN=$(sed -n 's/^apiToken:[[:space:]]*//p' <<<"$token_out" | tail -n 1 | tr -d '\r')
    [[ -n "$PANEL_TOKEN" ]] || error "API Token 生成失败：${token_out}"
}

setup_firewall() {
    title "配置防火墙"
    if command -v ufw >/dev/null 2>&1; then
        local ufw_status
        ufw_status=$(ufw status 2>/dev/null || true)
        if [[ "$ufw_status" != *"Status: active"* ]]; then
            warn "ufw 未启用；规则已写入但暂不生效"
        fi
        ufw allow "${PANEL_PORT}/tcp" comment '3X-UI Panel'
        ufw allow "${VLESS_PORT}/tcp" comment 'VLESS'
        ufw allow "${SUB_PORT}/tcp" comment '3X-UI Subscription'
        ufw status numbered
        return 0
    fi
    if command -v firewall-cmd >/dev/null 2>&1; then
        if firewall-cmd --state >/dev/null 2>&1; then
            firewall-cmd --permanent --add-port="${PANEL_PORT}/tcp"
            firewall-cmd --permanent --add-port="${VLESS_PORT}/tcp"
            firewall-cmd --permanent --add-port="${SUB_PORT}/tcp"
            firewall-cmd --reload
            firewall-cmd --list-ports
        else
            warn "firewalld 未运行；启用后请手动开放 ${PANEL_PORT}/tcp、${VLESS_PORT}/tcp、${SUB_PORT}/tcp"
        fi
        return 0
    fi
    warn "未检测到 ufw/firewalld；请在云安全组开放 ${PANEL_PORT}/tcp、${VLESS_PORT}/tcp、${SUB_PORT}/tcp"
}

remove_firewall_rules() {
    local panel_port="$1" vless_port="$2" sub_port="$3"
    if command -v ufw >/dev/null 2>&1; then
        if [[ -n "$panel_port" ]]; then
            ufw delete allow "${panel_port}/tcp" 2>/dev/null || true
        fi
        if [[ -n "$vless_port" ]]; then
            ufw delete allow "${vless_port}/tcp" 2>/dev/null || true
            ufw delete allow "${vless_port}/udp" 2>/dev/null || true
        fi
        if [[ -n "$sub_port" ]]; then
            ufw delete allow "${sub_port}/tcp" 2>/dev/null || true
        fi
        return 0
    fi
    if command -v firewall-cmd >/dev/null 2>&1 && firewall-cmd --state >/dev/null 2>&1; then
        if [[ -n "$panel_port" ]]; then
            firewall-cmd --permanent --remove-port="${panel_port}/tcp" 2>/dev/null || true
        fi
        if [[ -n "$vless_port" ]]; then
            firewall-cmd --permanent --remove-port="${vless_port}/tcp" 2>/dev/null || true
            firewall-cmd --permanent --remove-port="${vless_port}/udp" 2>/dev/null || true
        fi
        if [[ -n "$sub_port" ]]; then
            firewall-cmd --permanent --remove-port="${sub_port}/tcp" 2>/dev/null || true
        fi
        firewall-cmd --reload 2>/dev/null || true
    fi
}

do_uninstall() {
    title "执行完全卸载程序"
    local panel_port="" vless_port="" sub_port="" confirm=""

    echo -e "${RED}⚠️  警告：此操作将彻底删除 3X-UI 面板、所有节点配置及数据库！${NC}"
    printf '%b' "${YELLOW}确认要继续卸载吗？(y/n)：${NC}" >&2
    read -r confirm || true
    case "${confirm,,}" in
        y|yes) ;;
        *)
            info "已取消卸载操作"
            return 0
            ;;
    esac

    info "正在执行卸载，请稍候..."
    if [[ -f "$DB" ]] && command -v sqlite3 >/dev/null 2>&1; then
        panel_port=$(read_setting webPort 2>/dev/null || true)
        sub_port=$(read_setting subPort 2>/dev/null || true)
        vless_port=$(sqlite3 "$DB" "SELECT port FROM inbounds WHERE protocol='vless' LIMIT 1;" 2>/dev/null || true)
    fi

    systemctl stop x-ui 2>/dev/null || true
    systemctl disable x-ui 2>/dev/null || true
    rm -f /etc/systemd/system/x-ui.service
    systemctl daemon-reload 2>/dev/null || true
    systemctl reset-failed 2>/dev/null || true
    rm -rf /usr/local/x-ui /etc/x-ui
    rm -f /usr/bin/x-ui /var/log/x-ui.log

    remove_firewall_rules "$panel_port" "$vless_port" "$sub_port"
    success "3X-UI 已从系统中完整卸载。"
}

start_3xui() {
    title "启动 3X-UI 服务"
    systemctl enable x-ui >/dev/null 2>&1 || error "systemctl enable x-ui 失败"
    systemctl restart x-ui >/dev/null 2>&1 || error "systemctl restart x-ui 失败"

    BASIC_URL="https://127.0.0.1:${PANEL_PORT}$(normalize_path "$PANEL_PATH")"
    warn "等待面板启动（最长 60 秒）..."
    local ready=false code="" _
    for _ in $(seq 1 30); do
        sleep 2
        code=$(curl -sk --noproxy '*' --max-time 3 -o /dev/null -w '%{http_code}' \
            "$BASIC_URL" 2>/dev/null || true)
        case "$code" in
            200|301|302|401)
                ready=true
                break
                ;;
        esac
        printf '.'
    done
    printf '\n'

    if [[ "$ready" != "true" ]]; then
        systemctl status x-ui --no-pager || true
        journalctl -u x-ui -n 30 --no-pager 2>/dev/null || true
        error "面板未在预期时间内响应，请检查 systemctl status x-ui 与 journalctl -u x-ui"
    fi
    success "面板已就绪（HTTP ${code}）"
}

_find_xray() {
    local candidates=(
        "/usr/local/x-ui/bin/xray-linux-${XRAY_ARCH}"
        "/usr/local/x-ui/bin/xray"
        "/usr/local/bin/xray"
    )
    local p
    for p in "${candidates[@]}"; do
        if [[ -x "$p" ]]; then
            printf '%s\n' "$p"
            return 0
        fi
    done
    p=$(command -v xray 2>/dev/null || true)
    if [[ -n "$p" && -x "$p" ]]; then
        printf '%s\n' "$p"
        return 0
    fi
    find /usr/local/x-ui -name 'xray*' -type f -executable -print -quit 2>/dev/null
}

# 字符串先做 JSON 和 sed 转义。转义 @ 可避免值中的占位符再次被替换。
render_node_template() {
    local template="$1" key replacement rendered
    # 连同占位符的引号一起替换，确保 API 收到数字端口。
    local rules=("s|\"@@VLESS_PORT@@\"|${VLESS_PORT}|g")
    for key in NODE_NAME VLESS_UUID VLESS_FLOW VLESS_SUB_ID VLESS_NETWORK VLESS_SNI PRIVATE_KEY SHORT_ID PUBLIC_KEY VLESS_FINGERPRINT; do
        replacement=$(printf '%s' "${!key}" | jq -Rrs '@json | .[1:-1] | gsub("@"; "\\u0040")' \
            | sed 's/[\\&|]/\\&/g') || error "无法转义节点模板变量 $key"
        rules+=("s|@@${key}@@|${replacement}|g")
    done

    rendered=$(sed -f <(printf '%s\n' "${rules[@]}") <<< "$template") || error "替换节点模板失败"
    [[ ! "$rendered" =~ @@[A-Za-z_][A-Za-z0-9_]*@@ ]] || error "节点模板存在未替换的占位符"
    jq -es 'length == 1 and (.[0] | type == "object")' >/dev/null <<< "$rendered" \
        || error "节点模板渲染后必须是一个 JSON 对象"
    printf '%s\n' "$rendered"
}

setup_node() {
    title "创建 VLESS Reality 节点"
    local template="$1" inbound_json xray_bin key_output add_url add_res add_body add_code ready=false _
    xray_bin=$(_find_xray || true)
    [[ -n "$xray_bin" ]] || error "找不到 xray 可执行文件，3X-UI 可能未正确安装"
    info "xray 路径：${xray_bin}"

    key_output=$("$xray_bin" x25519 2>&1) || true
    PRIVATE_KEY=$(awk 'tolower($0) ~ /private/ {print $NF}' <<<"$key_output" | head -n 1)
    PUBLIC_KEY=$(awk 'tolower($0) ~ /(public|password)/ {print $NF}' <<<"$key_output" | head -n 1)
    SHORT_ID=$(openssl rand -hex 8)
    [[ -n "$PRIVATE_KEY" && -n "$PUBLIC_KEY" ]] \
        || error "Reality 密钥对生成失败：${key_output}"
    [[ "$SHORT_ID" =~ ^[0-9a-f]{16}$ ]] \
        || error "ShortId 生成失败：${SHORT_ID}"

    inbound_json=$(render_node_template "$template") || exit 1

    add_url="${BASIC_URL}panel/api/inbounds/add"
    add_res=$(curl -sk --noproxy '*' --max-time 10 -X POST "$add_url" \
        -H "Content-Type: application/json" \
        -H "Authorization: Bearer ${PANEL_TOKEN}" \
        --data-binary @- \
        -w $'\n%{http_code}' <<< "$inbound_json") \
        || error "请求面板 API 失败：${add_url}"

    add_code="${add_res##*$'\n'}"
    add_body="${add_res%$'\n'*}"
    if ! grep -Eq '"success"[[:space:]]*:[[:space:]]*true' <<<"$add_body"; then
        warn "节点创建失败（HTTP ${add_code}）"
        echo "请求 URL: ${add_url}"
        echo "面板 URL: ${BASIC_URL}"
        echo "响应信息："
        echo "${add_body}"
        error "请登录面板手动添加 VLESS Reality 节点"
    fi
    success "VLESS Reality 节点已成功下发到面板"

    warn "等待 xray 绑定端口 ${VLESS_PORT}（最长 15 秒）..."
    for _ in $(seq 1 5); do
        sleep 3
        if port_in_use "$VLESS_PORT"; then
            ready=true
            break
        fi
    done
    if [[ "$ready" != "true" ]]; then
        error "xray 未在端口 ${VLESS_PORT} 监听，节点可能无法连接"
    fi
    success "xray 已在端口 ${VLESS_PORT} 监听"
}

print_summary() {
    local panel_url vless_link node_fragment file previous_umask sub_url clash_url
    panel_url="https://${SERVER_IP}:${PANEL_PORT}$(normalize_path "$PANEL_PATH")"
    node_fragment=$(printf '%s' "$NODE_NAME" | jq -Rrs '@uri') || error "无法编码节点链接中的节点名"
    vless_link="vless://${VLESS_UUID}@${SERVER_IP}:${VLESS_PORT}?encryption=none&flow=${VLESS_FLOW}&security=reality&sni=${VLESS_SNI}&fp=${VLESS_FINGERPRINT}&pbk=${PUBLIC_KEY}&sid=${SHORT_ID}&type=${VLESS_NETWORK}&headerType=none#${node_fragment}"

    sub_url="$SUB_URL"
    clash_url="$CLASH_URL"
    if [[ -z "$sub_url" && -n "$SUB_PATH" && -n "$VLESS_SUB_ID" && -n "$SUB_PORT" ]]; then
        sub_url=$(build_url "${SUB_SCHEME}://${SERVER_IP}:${SUB_PORT}" "$SUB_PATH" "$VLESS_SUB_ID")
    fi
    if [[ -z "$clash_url" && -n "$CLASH_PATH" && -n "$VLESS_SUB_ID" && -n "$SUB_PORT" ]]; then
        clash_url=$(build_url "${SUB_SCHEME}://${SERVER_IP}:${SUB_PORT}" "$CLASH_PATH" "$VLESS_SUB_ID")
    fi

    file="${HOME:-/root}/vless_${SERVER_IP}.txt"
    previous_umask=$(umask)
    umask 077

    {
        printf '%s\n' "============================================================"
        printf '%s\n' "        🎉 全部完成！以下是所有信息"
        printf '%s\n' "============================================================"
        printf '\n%s\n' "【面板信息】"
        printf '%s\n' "  访问方式：HTTPS（自签名证书）"
        printf '  URL:          %s\n' "$panel_url"
        printf '  Username:     %s\n' "$PANEL_USER"
        printf '  Password:     %s\n' "$PANEL_PASS"
        printf '  Bearer Token: %s\n' "$PANEL_TOKEN"
        printf '\n%s\n' "【节点信息】"
        printf '  name:                   %s\n' "$NODE_NAME"
        printf '  type:                   vless\n'
        printf '  server:                 %s\n' "$SERVER_IP"
        printf '  port:                   %s\n' "$VLESS_PORT"
        printf '  uuid:                   %s\n' "$VLESS_UUID"
        printf '  tls:                    true\n'
        printf '  flow:                   %s\n' "$VLESS_FLOW"
        printf '  servername:             %s\n' "$VLESS_SNI"
        printf '  network:                %s\n' "$VLESS_NETWORK"
        printf '  public-key:             %s\n' "$PUBLIC_KEY"
        printf '  private-key:            %s\n' "$PRIVATE_KEY"
        printf '  short-id:               %s\n' "$SHORT_ID"
        printf '  support-x25519mlkem768: true\n'
        printf '  client-fingerprint: %s\n' "$VLESS_FINGERPRINT"
        printf '\n%s\n' "【订阅访问方式】"
        if [[ "$SUB_SCHEME" == "http" ]]; then
            printf '%s\n' "  HTTP（无证书）：订阅链接和节点凭据以明文传输。"
        else
            printf '%s\n' "  HTTPS（自签名证书）：订阅客户端需要信任该证书。"
        fi
        printf '%s\n' "  此选项仅影响订阅下载，节点仍使用 VLESS REALITY 加密。"
        printf '\n%s\n' "【原始订阅（${SUB_SCHEME^^}）】"
        printf '%s\n' "$sub_url"
        printf '\n%s\n' "【Clash 订阅（${SUB_SCHEME^^}）】"
        printf '%s\n' "$clash_url"
        printf '\n%s\n' "【节点链接】"
        printf '%s\n' "$vless_link"
        if [[ "$VLESS_PORT" != "443" ]]; then
            printf '\n'
            port_warning "$VLESS_PORT"
        fi
        printf '%s\n' "============================================================"
        printf '%s\n' "⚠️  以上信息包含密码和 Token，仅 root 可读，请妥善保存。"
    } | tee "$file"

    chmod 600 "$file"
    umask "$previous_umask"
    success "所有信息已保存到 ${file}（权限 600，仅 root 可读）"
    warn "请妥善保存该文件，一旦丢失密码将无法找回！"
}

read_and_print() {
    title "读取真实订阅配置"
    SUB_PATH=$(read_setting subPath)
    CLASH_PATH=$(read_setting subClashPath)
    SUB_PORT=$(read_setting subPort)
    [[ -n "$SUB_PATH" && -n "$CLASH_PATH" ]] \
        || error "3x-ui 未生成订阅路径，请检查数据库或版本"
    [[ -n "$SUB_PORT" ]] \
        || error "3x-ui 未写入订阅端口，请检查数据库"
    [[ "$(read_setting subClashEnable)" == "true" ]] \
        || error "subClashEnable 未生效，请检查数据库或重启 x-ui"

    assert_sub_transport || error "订阅 ${SUB_SCHEME^^} 配置未生效，请检查订阅证书设置"
    SUB_URL=$(build_url "${SUB_SCHEME}://${SERVER_IP}:${SUB_PORT}" "$SUB_PATH" "$VLESS_SUB_ID")
    CLASH_URL=$(build_url "${SUB_SCHEME}://${SERVER_IP}:${SUB_PORT}" "$CLASH_PATH" "$VLESS_SUB_ID")

    local ok=false _
    for _ in $(seq 1 10); do
        if verify_sub_endpoints; then
            ok=true
            break
        fi
        sleep 1
    done
    [[ "$ok" == "true" ]] \
        || error "${SUB_SCHEME^^} 订阅端点未在 10 秒内返回 200，请检查面板与订阅服务"
    success "原始订阅和 Clash 订阅端点均通过 ${SUB_SCHEME^^} 返回 200"

    print_summary
}

main() {
    set -euo pipefail
    umask 077

    local operation="${1:-}" config_path="" node_template
    if (( $# == 3 )) && [[ "$operation" == --sub-http || "$operation" == --sub-https ]] &&
        [[ "$2" == --config && -n "$3" ]]; then
        config_path="$3"
    elif (( $# != 1 )); then
        printf '%s\n' "错误：请选择一项操作，安装时可加 --config 文件。" >&2
        usage >&2
        return 1
    fi

    case "$operation" in
        --sub-http) SUB_SCHEME=http ;;
        --sub-https) SUB_SCHEME=https ;;
        --uninstall)
            do_uninstall
            return
            ;;
        --help|-h)
            usage
            return 0
            ;;
        *)
            printf '错误：未知参数 %s\n' "$operation" >&2
            usage >&2
            return 1
            ;;
    esac

    [[ $EUID -eq 0 ]] || error "安装需要 root 权限，请先执行 sudo -i 再重新运行安装命令"
    title "读取安装配置"
    load_config "$config_path"
    preflight
    node_template=$(read_asset ref/node.json) || exit 1
    prepare
    detect_env
    setup_params
    install_3xui
    configure_panel
    setup_firewall
    start_3xui
    setup_node "$node_template"
    read_and_print
}

# 被测试脚本 source 时不执行 main
if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
    main "$@"
fi
