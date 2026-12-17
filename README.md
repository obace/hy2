# 🚀 Hysteria 2 & VLESS-REALITY 一键部署脚本合集

本仓库包含两个免域名的轻量级代理一键安装与管理脚本（均支持 CentOS、Debian、Ubuntu，互不冲突，可同机共存，且均支持 **SOCKS5 落地出站**）：

1. **`hy.sh`**：**Hysteria 2**（Bing 自签名证书版，走 **UDP**，快捷指令：`hy2`）
2. **`reality.sh`**：**VLESS + TCP + XTLS-Vision + REALITY**（无需自签证书，走 **TCP**，快捷指令：`vless`）

---

## 1. Hysteria 2 (`hy.sh`)

### ✨ 脚本特点
- **零门槛**：无需购买域名，自动生成包含 SAN (`DNS:bing.com`) 的自签名证书。
- **高安全性**：默认生成随机 5 位端口 (`10000-65000`) 和 16 位强密码，并遵循最小权限原则赋权给 `hysteria` 用户运行。
- **支持落地 IP (SOCKS5)**：在管理菜单中可随时设置或清除 SOCKS5 落地出站（格式如 `socks5://user:pass@ip:port`），修改后自动重启生效。
- **自动放行防火墙**：自动放行 **UDP** 端口（支持 `ufw`、`firewalld`、`iptables`）。
- **快捷管理**：安装后输入 `hy2` 即可随时呼出管理菜单。

### 🚀 一键安装
```bash
bash <(curl -Ls https://raw.githubusercontent.com/obace/hy2-reality-scripts/refs/heads/main/hy.sh)
```

---

## 2. VLESS + Vision + REALITY (`reality.sh`)

### ✨ 脚本特点
- **端口智能选择**：自动检测 `443` 端口是否被占用——空闲时默认推荐 `443`，已被占用时自动回退至随机高位端口 (`10000-65000`)，也支持自定义端口。
- **兼容性强**：自动适配新旧版本 `xray x25519` 密钥输出格式。
- **支持落地 IP (SOCKS5)**：在管理菜单中可随时设置或清除 SOCKS5 落地出站（格式如 `socks5://user:pass@ip:port`），修改后自动重启生效。
- **服务隔离**：使用独立服务名 `xray-reality` 与配置目录 `/usr/local/etc/xray-reality`，不与已有 `xray` 服务冲突。
- **自动放行防火墙**：自动放行 **TCP** 端口（支持 `ufw`、`firewalld`、`iptables`）。
- **快捷管理**：安装后输入 `vless` 即可随时呼出管理菜单。

### 🚀 一键安装
```bash
bash <(curl -Ls https://raw.githubusercontent.com/obace/hy2-reality-scripts/refs/heads/main/reality.sh)
```

---

## 💡 常用管理指令

| 协议 | 快捷指令 | 配置文件路径 | 服务名称 |
| :--- | :--- | :--- | :--- |
| **Hysteria 2** | `hy2` | `/etc/hysteria/config.yaml` | `hysteria-server` |
| **VLESS + REALITY** | `vless` | `/usr/local/etc/xray-reality/config.json` | `xray-reality` |

> 若之前已安装过旧版脚本，可直接执行以下指令更新本地快捷命令：
> - 更新 `hy2`：`curl -fsSL https://raw.githubusercontent.com/obace/hy2-reality-scripts/refs/heads/main/hy.sh -o /usr/local/bin/hy2 && chmod +x /usr/local/bin/hy2`
> - 更新 `vless`：`curl -fsSL https://raw.githubusercontent.com/obace/hy2-reality-scripts/refs/heads/main/reality.sh -o /usr/local/bin/vless && chmod +x /usr/local/bin/vless && rm -f /usr/local/bin/reality`
