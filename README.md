# Hysteria 2 一键安装脚本 (自签名 Bing 证书版)

这是一个专为懒人设计的 Hysteria 2 一键安装管理脚本。无需购买域名，使用自签名证书（伪装为 `bing.com`），并自动处理权限、SAN 证书与 UDP 防火墙放行。

## ✨ 脚本特点

- **零门槛**：无需购买域名，自动生成包含 SAN (`DNS:bing.com`) 的自签名证书。
- **高安全性**：默认生成随机 5 位端口 (`10000-65000`) 和 16 位强密码，并遵循最小权限原则赋权给 `hysteria` 用户运行。
- **自动放行防火墙**：自动放行 Hysteria 2 所需的 **UDP** 端口（支持 `ufw`、`firewalld`、`iptables`）。
- **快捷管理**：安装后自动创建 `/usr/local/bin/hy2` 快捷指令，输入 `hy2` 即可随时呼出管理菜单。
- **功能全**：支持一键安装、查看配置/分享链接、修改端口、修改密码、重启服务与完整卸载。

## 🚀 安装命令

在服务器终端 (SSH) 中以 **Root** 用户执行以下命令即可：

```bash
bash <(curl -Ls https://raw.githubusercontent.com/obace/hy2/refs/heads/main/hy.sh)
```
