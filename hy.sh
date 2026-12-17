#!/bin/bash

# ==========================================
# Hysteria 2 一键管理脚本 (Bing自签版 + 快捷指令)
#   - 快捷指令: 输入 hy2 即可呼出菜单
#   - 特性: 自动放行 UDP 防火墙 / 证书含 SAN / 最小权限 / 支持 SOCKS5 落地
# ==========================================

# 脚本托管地址 (用于生成快捷指令)
SCRIPT_URL="https://raw.githubusercontent.com/obace/hy2-reality-scripts/refs/heads/main/hy.sh"

# 颜色定义
RED="\033[31m"
GREEN="\033[32m"
YELLOW="\033[33m"
PLAIN="\033[0m"

# 路径定义
HY2_BIN="/usr/local/bin/hysteria"
SHORTCUT_BIN="/usr/local/bin/hy2"
LEGACY_SHORTCUT_BIN="/usr/bin/hy2"
CONFIG_DIR="/etc/hysteria"
CONFIG_FILE="${CONFIG_DIR}/config.yaml"
LANDING_FILE="${CONFIG_DIR}/landing.env"
CERT_FILE="${CONFIG_DIR}/server.crt"
KEY_FILE="${CONFIG_DIR}/server.key"
SERVICE_NAME="hysteria-server"

# 检查是否为 root 用户
if [[ $EUID -ne 0 ]]; then
    echo -e "${RED}错误：${PLAIN}必须使用 root 用户运行此脚本！"
    exit 1
fi

# 安装依赖
install_dependencies() {
    echo -e "${YELLOW}正在检查并安装依赖...${PLAIN}"
    if [[ -f /etc/redhat-release ]]; then
        if command -v dnf >/dev/null 2>&1; then
            dnf install -y curl wget openssl ca-certificates || return 1
        else
            yum install -y curl wget openssl ca-certificates || return 1
        fi
    elif grep -qiE "debian|ubuntu" /etc/os-release 2>/dev/null || [[ -f /etc/debian_version ]]; then
        apt-get update -y && apt-get install -y curl wget openssl ca-certificates || return 1
    else
        echo -e "${RED}不支持的操作系统，请使用 CentOS、Debian 或 Ubuntu。${PLAIN}"
        return 1
    fi
}

# 生成随机端口 (10000-65000)
get_random_port() {
    shuf -i 10000-65000 -n 1
}

# 生成随机密码 (16位字母数字)
get_random_pass() {
    tr -dc 'A-Za-z0-9' </dev/urandom | head -c 16
}

# 解析 SOCKS5 落地地址
parse_socks5_url() {
    local input="$1"
    input=$(echo "$input" | sed -E 's/^[[:space:]]+|[[:space:]]+$//g; s|/+$||')

    if [[ ! "$input" =~ ^socks5h?://(.+)$ ]]; then
        return 1
    fi

    local rest="${BASH_REMATCH[1]}"
    local auth_part="" host_port=""
    local user="" pass="" host="" port=""

    if [[ "$rest" == *@* ]]; then
        auth_part="${rest%@*}"
        host_port="${rest##*@}"
        if [[ "$auth_part" != *:* ]]; then
            return 1
        fi
        user="${auth_part%%:*}"
        pass="${auth_part#*:}"
    else
        host_port="$rest"
    fi

    if [[ "$host_port" =~ ^\[([^\]]+)\]:([0-9]+)$ ]]; then
        host="${BASH_REMATCH[1]}"
        port="${BASH_REMATCH[2]}"
    elif [[ "$host_port" =~ ^([^:]+):([0-9]+)$ ]]; then
        host="${BASH_REMATCH[1]}"
        port="${BASH_REMATCH[2]}"
    else
        return 1
    fi

    if [[ -z "$host" ]] || (( port < 1 || port > 65535 )); then
        return 1
    fi
    if [[ "$user" =~ [\"\'\\[:space:]] ]] || [[ "$pass" =~ [\"\'\\[:space:]] ]] || [[ "$host" =~ [\"\'\\[:space:]] ]]; then
        return 1
    fi

    PARSED_SOCKS_URL="socks5://${rest}"
    PARSED_SOCKS_USER="$user"
    PARSED_SOCKS_PASS="$pass"
    PARSED_SOCKS_HOST="$host"
    PARSED_SOCKS_PORT="$port"
    return 0
}

# 加载落地 IP 配置
load_landing() {
    SOCKS_URL=""
    SOCKS_USER=""
    SOCKS_PASS=""
    SOCKS_HOST=""
    SOCKS_PORT=""
    if [[ -f "$LANDING_FILE" ]]; then
        # shellcheck disable=SC1090
        source "$LANDING_FILE"
    fi
}

# 保存落地 IP 配置
save_landing() {
    mkdir -p "$CONFIG_DIR"
    cat > "$LANDING_FILE" <<EOF
SOCKS_URL="$1"
SOCKS_USER="$2"
SOCKS_PASS="$3"
SOCKS_HOST="$4"
SOCKS_PORT="$5"
EOF
}

# 生成自签名证书 (CN + SAN=bing.com)
generate_cert() {
    echo -e "${YELLOW}正在生成自签名证书 (域名: bing.com)...${PLAIN}"
    mkdir -p "$CONFIG_DIR"

    local openssl_conf
    openssl_conf=$(mktemp)
    cat > "$openssl_conf" <<EOF
[req]
default_bits = 2048
prompt = no
default_md = sha256
distinguished_name = dn
x509_extensions = v3_req

[dn]
C = US
ST = Washington
L = Redmond
O = Microsoft Corporation
CN = bing.com

[v3_req]
basicConstraints = CA:FALSE
keyUsage = digitalSignature, keyEncipherment
extendedKeyUsage = serverAuth
subjectAltName = @alt_names

[alt_names]
DNS.1 = bing.com
EOF

    openssl req -x509 -nodes -days 3650 -newkey rsa:2048 \
        -keyout "$KEY_FILE" -out "$CERT_FILE" \
        -config "$openssl_conf" -extensions v3_req >/dev/null 2>&1
    local rc=$?
    rm -f "$openssl_conf"

    if [[ $rc -ne 0 || ! -s "$CERT_FILE" || ! -s "$KEY_FILE" ]]; then
        echo -e "${RED}自签名证书生成失败！${PLAIN}"
        return 1
    fi

    chmod 644 "$CERT_FILE"
    chmod 600 "$KEY_FILE"
}

# 设置配置目录及证书权限 (优先使用 hysteria 用户最小权限)
apply_permissions() {
    if id hysteria >/dev/null 2>&1; then
        chown -R hysteria:hysteria "$CONFIG_DIR"
        chmod 750 "$CONFIG_DIR"
        [[ -f "$CERT_FILE" ]] && chmod 644 "$CERT_FILE"
        [[ -f "$KEY_FILE" ]] && chmod 640 "$KEY_FILE"
        [[ -f "$CONFIG_FILE" ]] && chmod 640 "$CONFIG_FILE"
        [[ -f "$LANDING_FILE" ]] && chmod 600 "$LANDING_FILE"
    else
        chmod 755 "$CONFIG_DIR"
        [[ -f "$CERT_FILE" ]] && chmod 644 "$CERT_FILE"
        [[ -f "$KEY_FILE" ]] && chmod 600 "$KEY_FILE"
        [[ -f "$CONFIG_FILE" ]] && chmod 600 "$CONFIG_FILE"
        [[ -f "$LANDING_FILE" ]] && chmod 600 "$LANDING_FILE"
    fi
}

# 写入配置文件
write_config() {
    local port="$1"
    local password="$2"
    load_landing

    cat > "$CONFIG_FILE" <<EOF
listen: :$port

tls:
  cert: $CERT_FILE
  key: $KEY_FILE

auth:
  type: password
  password: "$password"

masquerade:
  type: proxy
  proxy:
    url: https://bing.com
    rewriteHost: true
EOF

    if [[ -n "$SOCKS_HOST" && -n "$SOCKS_PORT" ]]; then
        local addr
        if [[ "$SOCKS_HOST" == *:* ]]; then
            addr="[${SOCKS_HOST}]:${SOCKS_PORT}"
        else
            addr="${SOCKS_HOST}:${SOCKS_PORT}"
        fi
        cat >> "$CONFIG_FILE" <<EOF

outbounds:
  - name: socks_landing
    type: socks5
    socks5:
      addr: "$addr"
EOF
        if [[ -n "$SOCKS_USER" ]]; then
            cat >> "$CONFIG_FILE" <<EOF
      username: "$SOCKS_USER"
      password: "$SOCKS_PASS"
EOF
        fi
    fi

    apply_permissions
}

# 放行防火墙 UDP 端口
open_firewall_port() {
    local port="$1"
    echo -e "${YELLOW}正在放行防火墙 UDP 端口 ($port)...${PLAIN}"

    if command -v ufw >/dev/null 2>&1; then
        ufw allow "$port/udp" >/dev/null 2>&1
        if ufw status 2>/dev/null | grep -qi "Status: active"; then
            ufw reload >/dev/null 2>&1
        fi
    fi

    if command -v firewall-cmd >/dev/null 2>&1 && systemctl is-active --quiet firewalld; then
        firewall-cmd --zone=public --add-port="$port/udp" --permanent >/dev/null 2>&1
        firewall-cmd --reload >/dev/null 2>&1
    fi

    if command -v iptables >/dev/null 2>&1; then
        iptables -C INPUT -p udp --dport "$port" -j ACCEPT 2>/dev/null || \
            iptables -I INPUT -p udp --dport "$port" -j ACCEPT 2>/dev/null
    fi
}

# 创建快捷指令 (hy2)
create_shortcut() {
    echo -e "${YELLOW}正在创建快捷指令 'hy2'...${PLAIN}"
    if [[ -f "$0" && "$0" != /dev/fd/* && "$0" != /proc/self/fd/* ]]; then
        cp -f "$0" "$SHORTCUT_BIN" && chmod +x "$SHORTCUT_BIN"
        rm -f "$LEGACY_SHORTCUT_BIN"
        echo -e "${GREEN}快捷指令创建成功！以后输入 hy2 即可管理。${PLAIN}"
    elif curl -fsSL --max-time 15 "$SCRIPT_URL" -o "$SHORTCUT_BIN"; then
        chmod +x "$SHORTCUT_BIN"
        rm -f "$LEGACY_SHORTCUT_BIN"
        echo -e "${GREEN}快捷指令创建成功！以后输入 hy2 即可管理。${PLAIN}"
    else
        echo -e "${YELLOW}警告：快捷指令下载失败，不影响当前服务使用。${PLAIN}"
    fi
}

# 获取公网 IPv4
get_ip() {
    local ip
    ip=$(curl -s4 --max-time 5 ipv4.icanhazip.com | tr -d '[:space:]')
    if [[ -z "$ip" ]]; then
        ip=$(curl -s4 --max-time 5 ifconfig.me | tr -d '[:space:]')
    fi
    echo "$ip"
}

# 从配置文件读取端口
get_config_port() {
    sed -nE 's/^[[:space:]]*listen:[[:space:]]*.*:([0-9]+)[[:space:]]*(#.*)?$/\1/p' "$CONFIG_FILE" | head -n 1
}

# 从配置文件读取 auth 下的密码
get_config_password() {
    awk '
        /^[[:alpha:]_]+:/ { in_auth = ($0 ~ /^auth:[[:space:]]*$/) }
        in_auth && /^[[:space:]]+password:[[:space:]]*/ {
            sub(/^[[:space:]]+password:[[:space:]]*/, "", $0)
            sub(/[[:space:]]*$/, "", $0)
            if ((substr($0, 1, 1) == "\"" && substr($0, length($0), 1) == "\"") ||
                (substr($0, 1, 1) == sprintf("%c", 39) && substr($0, length($0), 1) == sprintf("%c", 39))) {
                $0 = substr($0, 2, length($0) - 2)
            }
            print $0
            exit
        }
    ' "$CONFIG_FILE"
}

# 重启服务并校验状态
restart_service() {
    systemctl restart "$SERVICE_NAME"
    sleep 1
    if systemctl is-active --quiet "$SERVICE_NAME"; then
        return 0
    else
        echo -e "${RED}服务启动失败！请运行以下命令查看日志：${PLAIN}"
        echo -e "  journalctl -u $SERVICE_NAME --no-pager -n 30"
        return 1
    fi
}

# 安装 Hysteria 2
install_hy2() {
    install_dependencies || {
        echo -e "${RED}依赖安装失败，请检查软件源或网络连接！${PLAIN}"
        return 1
    }

    echo -e "${YELLOW}正在下载并安装 Hysteria 2 核心...${PLAIN}"
    if ! bash <(curl -fsSL --max-time 30 https://get.hy2.sh/); then
        echo -e "${RED}Hysteria 2 官方脚本安装失败，请检查网络连接！${PLAIN}"
        return 1
    fi

    systemctl stop "$SERVICE_NAME" 2>/dev/null

    local port password
    port=$(get_random_port)
    password=$(get_random_pass)

    generate_cert || return 1
    write_config "$port" "$password"
    open_firewall_port "$port"

    systemctl enable "$SERVICE_NAME" >/dev/null 2>&1
    if ! restart_service; then
        return 1
    fi

    create_shortcut
    echo -e "${GREEN}Hysteria 2 安装并启动成功！${PLAIN}"
    show_config
}

# 显示配置
show_config() {
    if [[ ! -f "$CONFIG_FILE" ]]; then
        echo -e "${RED}配置文件不存在，请先安装！${PLAIN}"
        return 1
    fi

    load_landing
    local port password ip display_ip hy2_link status_text landing_text
    port=$(get_config_port)
    password=$(get_config_password)
    ip=$(get_ip)
    display_ip="${ip:-<服务器IP>}"

    if systemctl is-active --quiet "$SERVICE_NAME"; then
        status_text="${GREEN}运行中${PLAIN}"
    else
        status_text="${RED}未运行${PLAIN}"
    fi

    if [[ -n "$SOCKS_URL" ]]; then
        landing_text="${GREEN}${SOCKS_URL}${PLAIN}"
    else
        landing_text="${YELLOW}直连 (未配置落地 IP)${PLAIN}"
    fi

    echo -e "\n========================================"
    echo -e "       Hysteria 2 配置信息"
    echo -e "========================================"
    echo -e "运行状态: ${status_text}"
    echo -e "IP 地址 : ${GREEN}${display_ip}${PLAIN}"
    echo -e "端口    : ${GREEN}${port}${PLAIN} (UDP)"
    echo -e "密码    : ${GREEN}${password}${PLAIN}"
    echo -e "SNI     : ${GREEN}bing.com${PLAIN}"
    echo -e "落地出站: ${landing_text}"
    echo -e "========================================"

    hy2_link="hy2://${password}@${display_ip}:${port}/?insecure=1&sni=bing.com#Hysteria2-Bing"
    echo -e "分享链接 (复制导入客户端):"
    echo -e "${YELLOW}${hy2_link}${PLAIN}"
    echo -e "========================================"
    echo -e "${YELLOW}注意：自签名证书需在客户端开启【允许不安全连接 / 跳过证书验证】。${PLAIN}\n"
}

# 修改端口
change_port() {
    if [[ ! -f "$CONFIG_FILE" ]]; then
        echo -e "${RED}配置文件不存在，请先安装！${PLAIN}"
        return 1
    fi

    local new_port
    read -rp "请输入新端口 [1-65535] (留空则随机): " new_port
    if [[ -z "$new_port" ]]; then
        new_port=$(get_random_port)
    elif [[ ! "$new_port" =~ ^[0-9]+$ ]] || (( new_port < 1 || new_port > 65535 )); then
        echo -e "${RED}无效端口，请输入 1 到 65535 之间的数字！${PLAIN}"
        return 1
    fi

    local current_pass
    current_pass=$(get_config_password)
    write_config "$new_port" "$current_pass"
    open_firewall_port "$new_port"

    if restart_service; then
        echo -e "${GREEN}端口已修改为: $new_port${PLAIN}"
        show_config
    fi
}

# 修改密码
change_password() {
    if [[ ! -f "$CONFIG_FILE" ]]; then
        echo -e "${RED}配置文件不存在，请先安装！${PLAIN}"
        return 1
    fi

    local new_pass
    read -rp "请输入新密码 (留空则随机): " new_pass
    if [[ -z "$new_pass" ]]; then
        new_pass=$(get_random_pass)
    elif [[ "$new_pass" =~ [[:space:]\"\'\\] ]]; then
        echo -e "${RED}密码不能包含空格、引号或反斜杠！${PLAIN}"
        return 1
    fi

    local current_port
    current_port=$(get_config_port)
    write_config "$current_port" "$new_pass"

    if restart_service; then
        echo -e "${GREEN}密码已修改为: $new_pass${PLAIN}"
        show_config
    fi
}

# 设置或清除落地 IP (SOCKS5)
manage_landing_ip() {
    if [[ ! -f "$CONFIG_FILE" ]]; then
        echo -e "${RED}配置文件不存在，请先安装！${PLAIN}"
        return 1
    fi

    load_landing
    echo -e "\n----------------------------------------"
    if [[ -n "$SOCKS_URL" ]]; then
        echo -e "当前落地出站: ${GREEN}${SOCKS_URL}${PLAIN}"
    else
        echo -e "当前落地出站: ${YELLOW}直连 (未配置落地 IP)${PLAIN}"
    fi
    echo -e "----------------------------------------"
    echo -e "请输入落地 SOCKS5 地址，例如:"
    echo -e "  ${GREEN}socks5://user:pass@1.2.3.4:1080${PLAIN}"
    echo -e "  ${GREEN}socks5://1.2.3.4:1080${PLAIN} (无认证)"
    echo -e "提示: 输入 ${YELLOW}clear${PLAIN} 或 ${YELLOW}0${PLAIN} 恢复默认直连，直接回车取消。"

    local input
    read -rp "落地地址: " input
    if [[ -z "$input" ]]; then
        echo -e "${YELLOW}已取消修改。${PLAIN}"
        return 0
    fi

    local current_port current_pass
    current_port=$(get_config_port)
    current_pass=$(get_config_password)

    if [[ "$input" == "clear" || "$input" == "0" ]]; then
        rm -f "$LANDING_FILE"
        write_config "$current_port" "$current_pass"
        if restart_service; then
            echo -e "${GREEN}已清除落地 IP，恢复默认直连并重启 Hysteria 2！${PLAIN}"
            show_config
        fi
        return 0
    fi

    if ! parse_socks5_url "$input"; then
        echo -e "${RED}格式无效！请按 socks5://用户名:密码@IP:端口 或 socks5://IP:端口 格式输入。${PLAIN}"
        return 1
    fi

    save_landing "$PARSED_SOCKS_URL" "$PARSED_SOCKS_USER" "$PARSED_SOCKS_PASS" "$PARSED_SOCKS_HOST" "$PARSED_SOCKS_PORT"
    write_config "$current_port" "$current_pass"

    if restart_service; then
        echo -e "${GREEN}落地 IP 已设置为 ${PARSED_SOCKS_URL} 并自动重启 Hysteria 2！${PLAIN}"
        show_config
    fi
}

# 卸载
uninstall_hy2() {
    echo -e "${YELLOW}正在卸载 Hysteria 2...${PLAIN}"
    systemctl stop "$SERVICE_NAME" 2>/dev/null
    systemctl disable "$SERVICE_NAME" 2>/dev/null

    # 优先使用官方卸载参数，失败时兜底手动清理
    bash <(curl -fsSL --max-time 20 https://get.hy2.sh/) --remove 2>/dev/null || true

    rm -f "/etc/systemd/system/${SERVICE_NAME}.service"
    rm -f "/etc/systemd/system/${SERVICE_NAME}@.service"
    rm -rf "/etc/systemd/system/${SERVICE_NAME}.service.d"
    rm -rf "$CONFIG_DIR"
    rm -f "$HY2_BIN" "$SHORTCUT_BIN" "$LEGACY_SHORTCUT_BIN"
    userdel hysteria 2>/dev/null
    systemctl daemon-reload
    echo -e "${GREEN}卸载完成！${PLAIN}"
}

# 获取当前状态摘要
get_status_banner() {
    if [[ ! -f "$HY2_BIN" && ! -f "$CONFIG_FILE" ]]; then
        echo -e "${YELLOW}未安装${PLAIN}"
    elif systemctl is-active --quiet "$SERVICE_NAME"; then
        echo -e "${GREEN}已安装 (运行中)${PLAIN}"
    else
        echo -e "${RED}已安装 (未运行)${PLAIN}"
    fi
}

# 菜单
menu() {
    while true; do
        clear
        load_landing
        echo -e "#############################################"
        echo -e "#    Hysteria 2 一键管理脚本 (Bing自签版)   #"
        echo -e "#############################################"
        echo -e " 当前状态: $(get_status_banner)"
        if [[ -n "$SOCKS_URL" ]]; then
            echo -e " 落地出站: ${GREEN}${SOCKS_URL}${PLAIN}"
        else
            echo -e " 落地出站: ${YELLOW}直连${PLAIN}"
        fi
        echo -e "---------------------------------------------"
        echo -e " 1. 安装 Hysteria 2"
        echo -e " 2. 查看当前配置 / 分享链接"
        echo -e " 3. 修改端口"
        echo -e " 4. 修改密码"
        echo -e " 5. 设置 / 清除落地 IP (SOCKS5)"
        echo -e " 6. 重启服务"
        echo -e " 7. 卸载 Hysteria 2"
        echo -e " 0. 退出"
        echo -e "#############################################"
        echo -e " 提示: 输入 ${GREEN}hy2${PLAIN} 可随时调出此菜单"
        echo -e "#############################################"

        read -rp "请选择 [0-7]: " choice
        case "$choice" in
            1) install_hy2 ;;
            2) show_config ;;
            3) change_port ;;
            4) change_password ;;
            5) manage_landing_ip ;;
            6)
                if [[ ! -f "$CONFIG_FILE" ]]; then
                    echo -e "${RED}尚未安装 Hysteria 2！${PLAIN}"
                elif restart_service; then
                    echo -e "${GREEN}服务已重启。${PLAIN}"
                fi
                ;;
            7)
                uninstall_hy2
                exit 0
                ;;
            0) exit 0 ;;
            *) echo -e "${RED}无效输入，请输入 0-7。${PLAIN}" ;;
        esac

        read -rp "按回车键返回主菜单..." _
    done
}

# 运行菜单
menu
