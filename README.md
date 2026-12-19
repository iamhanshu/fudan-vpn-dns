# fudan-vpn-dns

复旦 EasyConnect VPN 自动 DNS 分流工具，解决 VPN 已连接但 iCourse 等校园网域名无法解析的问题。支持 macOS、Windows 和 Linux，开机自启，连接时自动启用，断开后自动清理。

适用于复旦大学旧版 VPN（`stuvpn.fudan.edu.cn`）。新版 VPN（`vpn.fudan.edu.cn`）是否存在相同的 DNS 解析问题尚未验证。

## 测试状态

| 平台 | 测试状态 |
| --- | --- |
| macOS | 测试通过 |
| Windows | 尚未实测 |
| Linux | 尚未实测 |

## 安装与更新

macOS / Linux：

```bash
sudo bash fudan-vpn-dns.sh
```

Windows（管理员 Windows PowerShell）：

```powershell
powershell -ExecutionPolicy Bypass -File .\fudan-vpn-dns.ps1
```

更新时替换安装脚本并重新执行。

## 卸载

macOS / Linux：

```bash
sudo bash fudan-vpn-dns.sh uninstall
```

Windows（管理员 Windows PowerShell）：

```powershell
powershell -ExecutionPolicy Bypass -File .\fudan-vpn-dns.ps1 uninstall
```

## 说明

- 仅为 `fudan.edu.cn` 及其子域名配置 DNS，实际访问路由由 VPN 决定。
- 每约 5 秒检测两台校园 DNS（`202.120.224.6`、`202.120.224.26`）的路由是否经过同一可识别的 VPN 接口；路由变化时主动验证 DNS，成功后每约 60 秒复查，失败后约 10 秒重试。不限制 VPN IP 地址段，也不保证区分所有 VPN。
- Linux 需要 systemd、systemd-resolved（stub DNS）、iproute2、flock 和 dig；不覆盖已有接口 DNS/域名配置。由旧版设置的 default-route 属性不会主动重置，可在 VPN 重新连接后由客户端恢复。
- Windows 新版使用 Program Files 下的受限目录；旧版 ProgramData 下的文件不会继续执行，也不会自动删除。异常禁用后台任务时可能需要重新运行卸载命令以清理规则。
- 部分 VPN 驱动、路由策略、第三方 DNS 或浏览器加密 DNS 可能不兼容。

本项目为非官方工具，与复旦大学及深信服无官方关联。

## License

This project is licensed under the [MIT License](LICENSE).
