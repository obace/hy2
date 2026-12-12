#!/bin/bash

# ==========================================
# Xray-core VLESS + Vision + REALITY 一键管理脚本
#   - 协议: VLESS + TCP + XTLS-Vision + REALITY
#   - 快捷指令: 输入 reality 即可呼出菜单
# ==========================================

# 脚本托管地址 (用于在线安装模式创建快捷指令)
SCRIPT_URL="https://raw.githubusercontent.com/obace/hy2/refs/heads/main/reality.sh"

# 字体颜色配置
RED="\033[31m"
GREEN="\033[32m"
YELLOW="\033[33m"
PLAIN="\033[0m"

# 路径与服务定义
XRAY_BIN="/usr/local/bin/xray"
SHARE_DIR="/usr/local/share/xray"
CONFIG_DIR="/usr/local/etc/xray-reality"
CONFIG_FILE="${CONFIG_DIR}/config.json"
META_FILE="${CONFIG_DIR}/meta.env"
SERVICE_NAME="xray-reality"
SERVICE_FILE="/etc/systemd/system/${SERVICE_NAME}.service"
SHORTCUT_BIN="/usr/local/bin/reality"

DEFAULT_SNI="learn.microsoft.com"

# 检查是否为 Root 用户
if [[ $EUID -ne 0 ]]; then
    echo -e "${RED}错误：${PLAIN}必须使用 root 用户运行此脚本！"
    exit 1
fi

# 安装基础依赖
install_dependencies() {
    echo -e "${YELLOW}正在检查并安装依赖...${PLAIN}"
    if [[ -f /etc/redhat-release ]]; then
        if command -v dnf >/dev/null 2>&1; then
            dnf install -y curl wget unzip tar ca-certificates || return 1
        else
            yum install -y curl wget unzip tar ca-certificates || return 1
        fi
    elif grep -qiE "debian|ubuntu" /etc/os-release 2>/dev/null || [[ -f /etc/debian_version ]]; then
        apt-get update -y && apt-get install -y curl wget unzip tar ca-certificates || return 1
    else
        echo -e "${RED}不支持的操作系统，请使用 CentOS、Debian 或 Ubuntu。${PLAIN}"
        return 1
    fi
}

# 下载并安装 Xray-core
install_xray_core() {
    echo -e "${YELLOW}正在检测系统架构并下载 Xray-core...${PLAIN}"
    local arch download_url
    arch=$(uname -m)
    case "$arch" in
        x86_64|amd64)
            download_url="https://github.com/XTLS/Xray-core/releases/latest/download/Xray-linux-64.zip"
            ;;
        aarch64|arm64)
            download_url="https://github.com/XTLS/Xray-core/releases/latest/download/Xray-linux-arm64-v8a.zip"
            ;;
        *)
            echo -e "${RED}不支持的系统架构: $arch${PLAIN}"
            return 1
            ;;
    esac

    local tmp_dir
    tmp_dir=$(mktemp -d)
    if ! wget -q --show-progress -O "${tmp_dir}/xray.zip" "$download_url" 2>/dev/null; then
        if ! wget -O "${tmp_dir}/xray.zip" "$download_url"; then
            echo -e "${RED}Xray-core 下载失败，请检查网络连接！${PLAIN}"
            rm -rf "$tmp_dir"
            return 1
        fi
    fi

    if ! unzip -oq "${tmp_dir}/xray.zip" -d "$tmp_dir"; then
        echo -e "${RED}解压 Xray-core 失败！${PLAIN}"
        rm -rf "$tmp_dir"
        return 1
    fi

    mkdir -p /usr/local/bin "$SHARE_DIR" "$CONFIG_DIR"
    mv -f "${tmp_dir}/xray" "$XRAY_BIN"
    [[ -f "${tmp_dir}/geoip.dat" ]] && mv -f "${tmp_dir}/geoip.dat" "${SHARE_DIR}/"
    [[ -f "${tmp_dir}/geosite.dat" ]] && mv -f "${tmp_dir}/geosite.dat" "${SHARE_DIR}/"
    chmod +x "$XRAY_BIN"
    rm -rf "$tmp_dir"
}

# 生成随机端口 (10000-65000)
get_random_port() {
    shuf -i 10000-65000 -n 1
}

# 检查 TCP 端口是否被占用
is_port_in_use() {
    local port="$1"
    if command -v ss >/dev/null 2>&1; then
        ss -H -tuln 2>/dev/null | grep -qE "[:.]${port}[[:space:]]"
        return $?
    elif command -v netstat >/dev/null 2>&1; then
        netstat -tuln 2>/dev/null | grep -qE "[:.]${port}[[:space:]]"
        return $?
    fi
    return 1
}

# 选择端口 (443 优先，支持随机与自定义)
choose_port() {
    local port_443_status default_mode choice custom_port
    if is_port_in_use 443; then
        port_443_status="${RED}已被占用${PLAIN}"
        default_mode="2"
    else
        port_443_status="${GREEN}可用，推荐${PLAIN}"
        default_mode="1"
    fi

    echo -e "\n请选择监听端口:" >&2
    echo -e " 1. 443 端口 (${port_443_status})" >&2
    echo -e " 2. 随机高位端口 (10000-65000)" >&2
    echo -e " 3. 自定义端口 (1-65535)" >&2
    read -rp "请选择 [默认 ${default_mode}]: " choice
    choice="${choice:-$default_mode}"

    case "$choice" in
        1)
            if is_port_in_use 443; then
                echo -e "${YELLOW}警告：443 端口当前已被占用，已自动切换为随机端口。${PLAIN}" >&2
                get_random_port
            else
                echo "443"
            fi
            ;;
        2)
            get_random_port
            ;;
        3)
            while true; do
                read -rp "请输入自定义端口 [1-65535]: " custom_port
                if [[ "$custom_port" =~ ^[0-9]+$ ]] && (( custom_port >= 1 && custom_port <= 65535 )); then
                    if is_port_in_use "$custom_port"; then
                        echo -e "${RED}端口 $custom_port 已被占用，请更换其他端口！${PLAIN}" >&2
                    else
                        echo "$custom_port"
                        break
                    fi
                else
                    echo -e "${RED}无效端口，请输入 1-65535 之间的数字！${PLAIN}" >&2
                fi
            done
            ;;
        *)
            echo -e "${YELLOW}输入无效，使用默认选择。${PLAIN}" >&2
            if [[ "$default_mode" == "1" ]]; then
                echo "443"
            else
                get_random_port
            fi
            ;;
    esac
}

# 选择伪装 SNI 域名
choose_sni() {
    local choice custom_sni
    echo -e "\n请选择 REALITY 伪装目标域名 (SNI):" >&2
    echo -e " 1. learn.microsoft.com (推荐)" >&2
    echo -e " 2. www.apple.com" >&2
    echo -e " 3. addons.mozilla.org" >&2
    echo -e " 4. dl.google.com" >&2
    echo -e " 5. 自定义域名" >&2
    read -rp "请选择 [默认 1]: " choice
    choice="${choice:-1}"

    case "$choice" in
        1) echo "learn.microsoft.com" ;;
        2) echo "www.apple.com" ;;
        3) echo "addons.mozilla.org" ;;
        4) echo "dl.google.com" ;;
        5)
            while true; do
                read -rp "请输入支持 TLS 1.3 的域名 (无需 https://): " custom_sni
                custom_sni=$(echo "$custom_sni" | tr -d '[:space:]')
                if [[ "$custom_sni" =~ ^[A-Za-z0-9.-]+\.[A-Za-z]{2,}$ ]]; then
                    echo "$custom_sni"
                    break
                else
                    echo -e "${RED}域名格式无效，请重新输入！${PLAIN}" >&2
                fi
            done
            ;;
        *) echo "$DEFAULT_SNI" ;;
    esac
}

# 生成 UUID
generate_uuid() {
    local uuid
    uuid=$("$XRAY_BIN" uuid 2>/dev/null | tr -d '[:space:]')
    if [[ -z "$uuid" && -r /proc/sys/kernel/random/uuid ]]; then
        uuid=$(cat /proc/sys/kernel/random/uuid)
    fi
    echo "$uuid"
}

# 生成 x25519 密钥对 (兼容新旧版本 Xray 输出格式)
generate_x25519_keys() {
    local raw_out priv_key pub_key
    raw_out=$("$XRAY_BIN" x25519 2>/dev/null)
    priv_key=$(echo "$raw_out" | awk -F: '/^[[:space:]]*Private[[:space:]]*[Kk]ey[^:]*:/ {gsub(/^[[:space:]]+|[[:space:]]+$/, "", $2); print $2; exit}')
    pub_key=$(echo "$raw_out" | awk -F: '/^[[:space:]]*(Password|Public[[:space:]]*[Kk]ey)[^:]*:/ {gsub(/^[[:space:]]+|[[:space:]]+$/, "", $2); print $2; exit}')

    if [[ -z "$priv_key" || -z "$pub_key" ]]; then
        return 1
    fi
    echo "${priv_key}|${pub_key}"
}

# 生成 ShortId (16位十六进制)
generate_short_id() {
    od -An -N8 -tx1 /dev/urandom | tr -d ' \n'
}

# 写入配置文件与元数据
write_config() {
    local port="$1"
    local uuid="$2"
    local sni="$3"
    local priv_key="$4"
    local pub_key="$5"
    local short_id="$6"

    mkdir -p "$CONFIG_DIR"
    cat > "$CONFIG_FILE" <<EOF
{
  "log": {
    "loglevel": "warning"
  },
  "inbounds": [
    {
      "tag": "vless-reality",
      "port": $port,
      "protocol": "vless",
      "settings": {
        "clients": [
          {
            "id": "$uuid",
            "flow": "xtls-rprx-vision"
          }
        ],
        "decryption": "none"
      },
      "streamSettings": {
        "network": "tcp",
        "security": "reality",
        "realitySettings": {
          "show": false,
          "dest": "${sni}:443",
          "xver": 0,
          "serverNames": [
            "$sni"
          ],
          "privateKey": "$priv_key",
          "shortIds": [
            "$short_id"
          ]
        }
      },
      "sniffing": {
        "enabled": true,
        "destOverride": [
          "http",
          "tls",
          "quic"
        ],
        "routeOnly": true
      }
    }
  ],
  "outbounds": [
    {
      "tag": "direct",
      "protocol": "freedom",
      "settings": {}
    }
  ]
}
EOF

    cat > "$META_FILE" <<EOF
PORT="$port"
UUID="$uuid"
SNI="$sni"
PRIVATE_KEY="$priv_key"
PUBLIC_KEY="$pub_key"
SHORT_ID="$short_id"
EOF
    chmod 600 "$CONFIG_FILE" "$META_FILE"
}

# 配置 Systemd 服务
setup_systemd() {
    cat > "$SERVICE_FILE" <<EOF
[Unit]
Description=Xray REALITY Service
Documentation=https://github.com/xtls
After=network.target nss-lookup.target

[Service]
User=root
CapabilityBoundingSet=CAP_NET_ADMIN CAP_NET_BIND_SERVICE
AmbientCapabilities=CAP_NET_ADMIN CAP_NET_BIND_SERVICE
NoNewPrivileges=true
ExecStart=${XRAY_BIN} run -config ${CONFIG_FILE}
Restart=on-failure
RestartPreventExitStatus=23

[Install]
WantedBy=multi-user.target
EOF
    systemctl daemon-reload
    systemctl enable "$SERVICE_NAME" >/dev/null 2>&1
}

# 重启服务并校验
restart_service() {
    systemctl restart "$SERVICE_NAME"
    sleep 1
    if systemctl is-active --quiet "$SERVICE_NAME"; then
        return 0
    else
        echo -e "${RED}服务启动失败！请运行以下命令查看日志：${PLAIN}"
        echo -e "  journalctl -u ${SERVICE_NAME} --no-pager -n 30"
        return 1
    fi
}

# 放行防火墙 TCP 端口
open_firewall_port() {
    local port="$1"
    echo -e "${YELLOW}正在放行防火墙 TCP 端口 ($port)...${PLAIN}"

    if command -v ufw >/dev/null 2>&1; then
        ufw allow "$port/tcp" >/dev/null 2>&1
        if ufw status 2>/dev/null | grep -qi "Status: active"; then
            ufw reload >/dev/null 2>&1
        fi
    fi

    if command -v firewall-cmd >/dev/null 2>&1 && systemctl is-active --quiet firewalld; then
        firewall-cmd --zone=public --add-port="$port/tcp" --permanent >/dev/null 2>&1
        firewall-cmd --reload >/dev/null 2>&1
    fi

    if command -v iptables >/dev/null 2>&1; then
        iptables -C INPUT -p tcp --dport "$port" -j ACCEPT 2>/dev/null || \
            iptables -I INPUT -p tcp --dport "$port" -j ACCEPT 2>/dev/null
    fi
}

# 创建快捷指令 (reality)
create_shortcut() {
    if [[ -f "$0" && "$0" != /dev/fd/* && "$0" != /proc/self/fd/* ]]; then
        cp -f "$0" "$SHORTCUT_BIN" && chmod +x "$SHORTCUT_BIN"
        echo -e "${GREEN}快捷指令已创建，输入 reality 即可随时调出管理菜单。${PLAIN}"
    elif curl -fsSL --max-time 15 "$SCRIPT_URL" -o "$SHORTCUT_BIN" 2>/dev/null; then
        chmod +x "$SHORTCUT_BIN"
        echo -e "${GREEN}快捷指令已创建，输入 reality 即可随时调出管理菜单。${PLAIN}"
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

# 安装 VLESS + REALITY
install_reality() {
    install_dependencies || {
        echo -e "${RED}依赖安装失败，请检查软件源或网络连接！${PLAIN}"
        return 1
    }

    install_xray_core || return 1

    local port sni uuid key_pair priv_key pub_key short_id
    port=$(choose_port)
    sni=$(choose_sni)
    uuid=$(generate_uuid)
    key_pair=$(generate_x25519_keys)

    if [[ -z "$uuid" || -z "$key_pair" ]]; then
        echo -e "${RED}生成 UUID 或 x25519 密钥对失败！${PLAIN}"
        return 1
    fi

    priv_key="${key_pair%%|*}"
    pub_key="${key_pair#*|}"
    short_id=$(generate_short_id)

    write_config "$port" "$uuid" "$sni" "$priv_key" "$pub_key" "$short_id"
    setup_systemd
    open_firewall_port "$port"

    if ! restart_service; then
        return 1
    fi

    create_shortcut
    echo -e "${GREEN}VLESS + Vision + REALITY 部署成功！${PLAIN}"
    show_config
}

# 加载元数据
load_meta() {
    if [[ ! -f "$META_FILE" || ! -f "$CONFIG_FILE" ]]; then
        echo -e "${RED}未检测到配置文件，请先安装！${PLAIN}"
        return 1
    fi
    # shellcheck disable=SC1090
    source "$META_FILE"
}

# 显示配置与分享链接
show_config() {
    load_meta || return 1

    local ip display_ip status_text vless_link
    ip=$(get_ip)
    display_ip="${ip:-<服务器IP>}"

    if systemctl is-active --quiet "$SERVICE_NAME"; then
        status_text="${GREEN}运行中${PLAIN}"
    else
        status_text="${RED}未运行${PLAIN}"
    fi

    vless_link="vless://${UUID}@${display_ip}:${PORT}?encryption=none&flow=xtls-rprx-vision&security=reality&sni=${SNI}&fp=chrome&pbk=${PUBLIC_KEY}&sid=${SHORT_ID}&type=tcp&headerType=none#VLESS-REALITY"

    echo -e "\n================================================"
    echo -e "        VLESS + Vision + REALITY 配置信息"
    echo -e "================================================"
    echo -e "运行状态  : ${status_text}"
    echo -e "服务器 IP : ${GREEN}${display_ip}${PLAIN}"
    echo -e "端口      : ${GREEN}${PORT}${PLAIN} (TCP)"
    echo -e "UUID      : ${GREEN}${UUID}${PLAIN}"
    echo -e "流控 Flow : ${GREEN}xtls-rprx-vision${PLAIN}"
    echo -e "伪装域名  : ${GREEN}${SNI}${PLAIN}"
    echo -e "Fingerprint: ${GREEN}chrome${PLAIN}"
    echo -e "PublicKey : ${GREEN}${PUBLIC_KEY}${PLAIN}"
    echo -e "ShortId   : ${GREEN}${SHORT_ID}${PLAIN}"
    echo -e "================================================"
    echo -e "分享链接 (导入 v2rayN / Shadowrocket / Clash 等):"
    echo -e "${YELLOW}${vless_link}${PLAIN}"
    echo -e "================================================\n"
}

# 修改端口
change_port() {
    load_meta || return 1
    local new_port
    new_port=$(choose_port)
    write_config "$new_port" "$UUID" "$SNI" "$PRIVATE_KEY" "$PUBLIC_KEY" "$SHORT_ID"
    open_firewall_port "$new_port"

    if restart_service; then
        echo -e "${GREEN}端口已修改为: $new_port${PLAIN}"
        show_config
    fi
}

# 修改伪装 SNI
change_sni() {
    load_meta || return 1
    local new_sni
    new_sni=$(choose_sni)
    write_config "$PORT" "$UUID" "$new_sni" "$PRIVATE_KEY" "$PUBLIC_KEY" "$SHORT_ID"

    if restart_service; then
        echo -e "${GREEN}伪装域名已修改为: $new_sni${PLAIN}"
        show_config
    fi
}

# 重置 UUID / 密钥 / ShortId
reset_credentials() {
    load_meta || return 1
    local new_uuid key_pair new_priv new_pub new_sid
    new_uuid=$(generate_uuid)
    key_pair=$(generate_x25519_keys)
    if [[ -z "$new_uuid" || -z "$key_pair" ]]; then
        echo -e "${RED}重置密钥失败！${PLAIN}"
        return 1
    fi
    new_priv="${key_pair%%|*}"
    new_pub="${key_pair#*|}"
    new_sid=$(generate_short_id)

    write_config "$PORT" "$new_uuid" "$SNI" "$new_priv" "$new_pub" "$new_sid"
    if restart_service; then
        echo -e "${GREEN}UUID 与 REALITY 密钥已重置！${PLAIN}"
        show_config
    fi
}

# 卸载 (保留 xray 二进制以免影响其他如 xray.service 服务)
uninstall_reality() {
    echo -e "${YELLOW}正在卸载 Xray REALITY 服务...${PLAIN}"
    systemctl stop "$SERVICE_NAME" 2>/dev/null
    systemctl disable "$SERVICE_NAME" 2>/dev/null
    rm -f "$SERVICE_FILE" "$SHORTCUT_BIN"
    rm -rf "$CONFIG_DIR"
    systemctl daemon-reload

    if [[ ! -f /etc/systemd/system/xray.service ]]; then
        read -rp "未检测到其他 Xray 服务，是否一并删除 ${XRAY_BIN}？[y/N]: " del_bin
        if [[ "$del_bin" =~ ^[Yy]$ ]]; then
            rm -f "$XRAY_BIN"
            rm -rf "$SHARE_DIR"
        fi
    fi

    echo -e "${GREEN}卸载完成！${PLAIN}"
}

# 状态摘要
get_status_banner() {
    if [[ ! -f "$CONFIG_FILE" ]]; then
        echo -e "${YELLOW}未安装${PLAIN}"
    elif systemctl is-active --quiet "$SERVICE_NAME"; then
        echo -e "${GREEN}已安装 (运行中)${PLAIN}"
    else
        echo -e "${RED}已安装 (未运行)${PLAIN}"
    fi
}

# 主菜单
menu() {
    while true; do
        clear
        echo -e "#############################################"
        echo -e "#   Xray VLESS + Vision + REALITY 管理脚本  #"
        echo -e "#############################################"
        echo -e " 当前状态: $(get_status_banner)"
        echo -e "---------------------------------------------"
        echo -e " 1. 安装 / 重装 REALITY"
        echo -e " 2. 查看当前配置 / 分享链接"
        echo -e " 3. 修改端口 (支持 443 / 随机 / 自定义)"
        echo -e " 4. 修改伪装域名 (SNI)"
        echo -e " 5. 重置 UUID 与 REALITY 密钥"
        echo -e " 6. 重启服务"
        echo -e " 7. 卸载 REALITY"
        echo -e " 0. 退出"
        echo -e "#############################################"
        echo -e " 提示: 输入 ${GREEN}reality${PLAIN} 可随时调出此菜单"
        echo -e "#############################################"

        read -rp "请选择 [0-7]: " choice
        case "$choice" in
            1) install_reality ;;
            2) show_config ;;
            3) change_port ;;
            4) change_sni ;;
            5) reset_credentials ;;
            6)
                if [[ ! -f "$CONFIG_FILE" ]]; then
                    echo -e "${RED}尚未安装 REALITY 服务！${PLAIN}"
                elif restart_service; then
                    echo -e "${GREEN}服务已重启。${PLAIN}"
                fi
                ;;
            7)
                uninstall_reality
                exit 0
                ;;
            0) exit 0 ;;
            *) echo -e "${RED}无效输入，请输入 0-7。${PLAIN}" ;;
        esac

        read -rp "按回车键返回主菜单..." _
    done
}

menu
