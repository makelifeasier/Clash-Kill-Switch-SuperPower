**Clash Verge Rev 用户现在可以保留规则分流，同时让断线保护跨重启生效。** v1.8.0 适合已有代理线路的 Windows 11 x64 用户。规则命中 DIRECT 仍会直连。要固定上游，请选全局保护并保留 IP 锁定和包层拦截。[与其他工具怎么选](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/blob/main/README.zh-CN.md#适合我吗)

**[下载 Windows 安装器 · Download for Windows](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/releases/download/v1.8.0/Clash-Kill-Switch-v1.8.0-win-x64-Setup.exe)** · [SHA-256](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/releases/download/v1.8.0/SHA256SUMS.txt) · [中文官网](https://makelifeasier.github.io/Clash-Kill-Switch-SuperPower/zh/) · [Website](https://makelifeasier.github.io/Clash-Kill-Switch-SuperPower/)

Windows 安装器未签名。运行前核对同名文件的 SHA-256。

**Unsigned installer. Verify this SHA-256 before running Setup.**

`F31908B410C51D9D4FC2D5F54AE48031E2D4C31BBB9D2C51B726AE80754A5920`

## 相比 v1.5.4

- **常驻严格保护支持规则模式。** 过去常驻与规则保护互斥。现在可随规则、全局双向切换，失去接管时断网待命。切换会断开旧代理连接。
- **TUN 故障自动恢复。** 在满足条件的已核验会话中，Verge 仍要求 TUN 开启但网卡或路由意外失效时，程序可先阻断、再尝试恢复并复核。主动关闭 TUN 不触发自动重开。
- **新增浏览器与 IPv6 控制。** Chrome、Edge、Brave、Firefox 可按需限制 WebRTC，另有 QUIC、浏览器 DoH、DNS 预取和 IPv6 设置。严格策略可能影响通话。[范围与撤销](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/blob/main/PRIVACY.md)
- **维护入口更完整。** 托盘支持修复或卸载，同版可修复，占用文件可释放后重试。升级前关闭敏感应用，按提示解除现有保护及恢复原核心。若确认框被挡住，请按 Alt+Tab。
- **可与独立的 [Claude Desktop Protection](https://github.com/makelifeasier/claude-desktop-protection/releases/latest) 联动。** Kill Switch 的「防护选项 → 显示 Claude 专项入口」只控制面板入口。要让专项跟随整机状态，在专项「配置线路 → 持续校验」勾选「启用与 Clash Kill Switch 的联动」。切换时若整机未就绪，专项会断开中继，恢复并重新核验后才允许重连。两款软件可单独使用，联动不增加直连例外。[设置与限制](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/blob/main/README.zh-CN.md#claude-专项保护联动)

## 安装与实测

1. 在 Clash Verge Rev 开启 TUN，选择 Rule 或为 GLOBAL 指定固定节点。已验证的内置组合为 Verge 2.6.0 / Mihomo v1.19.35。
2. 校验并运行安装器，按提示安装或升级。首次安装保护默认关闭。首次适配核心可能重启 Verge 并短暂断网。
3. 从托盘选择相应保护，确认就绪后再启动敏感应用。常驻需单独开启。[安装与恢复](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/blob/main/installer/使用与应急恢复.md)

**[维护者验收报告](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/blob/main/docs/acceptance/v1.8.0.zh-CN.md)** 覆盖 31 个阶段、224 项协议检查、21 个浏览器样本和 4 类故障恢复。重启待命期间共 45,116 次发送尝试，接收端观察到 0 个外发 IP 包。解除待命后的对照成功。两台隔离虚拟机共用一台物理电脑，包含真实公网双栈对照。首次请求到确认阻断的 5.69 毫秒间没有探针发起发送，不能据此承诺零窗口。

---

## Always-on for Rule and Global

Keep split routing in Clash Verge Rev with protection across reboots. Rule still honors DIRECT. Use Global with IP pinning and packet filtering for a fixed upstream. [Choosing a tool](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/blob/main/README.md#is-this-the-right-tool)

- **New since v1.5.4.** Always-on can now follow Rule and Global. Switching closes old connections. Loss of control can leave the PC in offline standby.
- **TUN recovery.** During a verified session the tray can block traffic and attempt recovery if Verge still requests TUN. It respects intentional shutdowns. Recovery may restart Verge.
- **Browser and IPv6 controls.** Choose per-browser WebRTC protection and optional QUIC, browser DoH, DNS prefetch and IPv6 restrictions. Calls may be affected. [Reversing changes](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/blob/main/PRIVACY.md#english)
- **Maintenance.** Repair the same version or retry removal after closing programs holding files. Restore the original core when prompted. Use Alt+Tab if the prompt is hidden.
- **Optional [Claude Desktop Protection](https://github.com/makelifeasier/claude-desktop-protection/releases/latest) integration.** The tray shortcut opens the separate panel. Turn on readiness checks in the companion to disconnect its relay while PC protection is unavailable. It must verify the route again before allowing reconnection. Whole-PC rules still apply. [Setup and limits](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/blob/main/README.md#claude-desktop)

**Install or upgrade.** Close sensitive apps, enable TUN in Verge and choose Rule or a fixed GLOBAL proxy. Verify the installer, run Setup and choose protection in the tray. A fresh install starts off. The first core change may restart Verge once. The bundled pairing is Verge 2.6.0 / Mihomo v1.19.35. Wait for readiness before opening sensitive apps. [Setup and recovery](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/blob/main/installer/Recovery.md)

**[Maintainer test report](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/blob/main/docs/acceptance/v1.8.0.md)** covers 31 stages, 224 protocol checks, 21 browser samples and four recovery scenarios. During reboot standby the receiver saw zero outbound IP packets over 45,116 attempts. Positive controls passed. Two isolated VMs on one PC used live public IPv4 and IPv6 controls. No probe initiated a send in the 5.69 ms from activation request to confirmed block.

[Machine-readable results](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/blob/main/docs/acceptance/v1.8.0.json) · [Signing policy](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/blob/main/SIGNING.md) · [Project source](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/releases/download/v1.8.0/mihomo-kill-switch-windows-v1.8.0-source.zip) · [Mihomo source](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/releases/download/v1.8.0/Mihomo-v1.19.35-clashkill-corresponding-source.tar.gz) · [Signed core catalog](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/releases/download/v1.8.0/core-v1.json)

### v1.8.0 随包文档更正 / Documentation correction

此页的 **v1.8.0** 是正式版。安装目录、Git 标签和源码包中的旧版 README 仍有 v1.5.4 下载链接，隐私指南仍有预览字样。请使用上方安装器及[中文指南](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/blob/main/README.zh-CN.md)和[隐私设置说明](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/blob/main/PRIVACY.md)。本次仅更新介绍和文档，已发布文件、标签和校验值保持不变。

**v1.8.0 is stable.** The bundled and tagged documents still mention a preview and point to the v1.5.4 download. Use the links above, the [current README](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/blob/main/README.md) and the [privacy guide](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/blob/main/PRIVACY.md#english). Published files, checksums and the signed tag are unchanged.
