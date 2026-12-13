# Clash Kill Switch · Mihomo Kill Switch for Windows

官方永久免费。允许依照 GPLv3 收费再分发，第三方收费不代表官方。另一个独立项目见 [claude-desktop-protection](https://github.com/makelifeasier/claude-desktop-protection)。

[下载安装包 v1.3.0](https://github.com/makelifeasier/mihomo-kill-switch-windows/releases/download/v1.3.0/Clash-Kill-Switch-v1.3.0-win-x64-Setup.exe) · [校验值和源码](https://github.com/makelifeasier/mihomo-kill-switch-windows/releases/tag/v1.3.0) · [Code signing policy](SIGNING.md) · [GPLv3](LICENSE)

正式版 **v1.3.0**，适用于 Windows 11 x64 和 Windows PowerShell 5.1。正式发布历史见 [GitHub Releases](https://github.com/makelifeasier/mihomo-kill-switch-windows/releases)。本版本未签名。

Clash Kill Switch 负责网络保护。它可以限制全局直连、保持 Rule 模式边界、限制所选应用的联网路径，并在严格模式下持续核验出口。Claude Desktop Protection 是独立可选程序，负责自己的代理、专用浏览器和应用启动。

## 开始使用

1. 对照随包 SHA-256 校验安装器。按[安装与恢复指南](installer/使用与应急恢复.md)安装到专用的 Program Files 子目录。首次启动默认关闭保护。
2. 在 Clash Verge Rev 中启用 TUN。打开托盘，选择 Global 或 Rule，并确认客户端与托盘模式匹配。Rule 需要实际运行配套的受管核心。安装托盘不会自动替换正在运行的 Clash 核心。
3. 如需限制所选程序，先完全退出这些程序及后台进程，再在「应用保护」中选择程序并配置独立代理、监听端口和允许的首跳。若使用系统 DNS 保护，它会影响整机 Windows DNS 客户端。
4. 等待规则、身份和专用监听通过校验。严格模式需等到“已就绪”。受保护的 MSIX 启动入口在启动前复核策略、包身份、首跳和预期出口。其他程序需要自行在就绪后启动。

**重要边界**　从发起保护到阻断规则提交之间，已有连接仍可能传输数据。首次加入或原规则不完整时，服务在安装前后检查新增目标。发现仍运行的目标会拒绝应用，须退出再试。拒绝后该目标仍未受保护。进程快照不能拦住瞬时启动或识别所有无权读取的进程。请保持应用关闭，待就绪后安全启动。操作者主动关闭保护或运行紧急恢复会恢复程序原有的联网能力。

## 如何读懂托盘

顶部显示从运行核心读取的 Global、Rule 或 Direct 和 TUN 状态。主卡片显示本程序的保护状态。客户端已使用 Rule 并不意味着防火墙已接管。普通核心可使用固定节点的全局保护，托盘会定期检查模式变化。规则保护还要求实际运行的受管核心提供联锁接口，服务确认 WFP 规则，且网络闸已经解除。在普通核心运行时选择规则保护会保留现状并说明原因。只有确认核心离线后才允许预先设置阻断，此时联网要等受管核心启动、切至 Rule 并通过检查。

全局保护显示的选项取自已建立的会话。「上游未锁定」表示未限制代理核心的目标 IP，IPv4 包层拦截随之关闭，核心可走 DIRECT，既有直连也可能继续。上游锁定默认开启，可按需取消。由 Rule 联锁切回 Global 仍要求上游锁定和包层拦截。若显示「包层拦截已关闭」，在防护选项勾选该项并应用。若状态待确认，先核对客户端模式、TUN 与服务，再刷新节点。不要仅凭设置文件、代理客户端图标或一次连通请求判断防护有效。

Global 保护固定限制物理网卡公网 IPv6 和局域网直连 DNS（TCP/UDP 53）。旧设置中的关闭选项不再生效，仅提供 IPv6 上游的节点可能无法使用。此处与「应用保护」里单独接管整机 Windows DNS 客户端的选项范围不同。

本版取消了对某个本地 Cage 安装目录的自动放行。已显式指定的额外代理核心路径继续沿用旧参数。升级前请确认需要独立出站的代理与全局策略兼容。

## 按需选择公网出口检测

Global 和 Rule 的本地防护不依赖公网出口检测。应用保护仍会本地检查监听、身份和首跳。填入观测网址只提供按需校验能力。

| 应用保护设置 | 访问观测地址的时机 | 出口不符时 |
| --- | --- | --- |
| 两项都不选（默认） | 无网址时不访问。有网址时仅在点击「立即校验」、使用安全启动或显式请求验证时访问 | 不自动隔离。安全启动仍须通过校验 |
| 定时检测公网出口 | 应用策略约 20 秒后首次检测，此后默认每 300 秒，可按需立即校验 | 记录结果，原规则继续生效 |
| 严格出口保护 | 自动持续核验，取代普通周期任务 | 撤销临时许可，停止专用代理连接 |

旧版仅填写观测地址的普通策略升级后改为按需校验。需要保留后台检测时勾选「定时检测公网出口」并应用。已有严格策略继续自动核验。选择「刷新状态」只读取现有结果。

### 严格出口保护

在「应用保护」启用服务托管、配置至少一个 TCP 首跳、HTTPS 观测地址和预期 IP 后勾选严格保护。观测地址必须是能够通过受保护代理访问的可信域名。若使用第三方观测服务，它可以看到代理出口和请求时间。持续检查默认关闭。

| 观察到的状态 | 使用建议 |
| --- | --- |
| 检查中 | 首次确认或恢复期间等待连续两次验证成功 |
| 已就绪 | 当前证据有效，临时放行所选应用访问专用代理 |
| 待确认 | 暂停安全启动。请核查规则与临时许可 |
| 已隔离 | 检查出口、代理、配置、首跳和系统 DNS |
| 隔离失败或状态不明 | 立即退出受保护应用，核查实际规则，不能假定已经阻断 |

目标每 2 秒发起一次出口检查，单次网络操作超时设为最多 3 秒。观测有效期为 6 秒。首次超时或不匹配时撤销临时许可并停止旧代理连接，过期后同样隔离。服务重启需重新核验。运行中出口可能在两次观测之间发生变化，周期检测不能承诺瞬时断流。观测 IP 匹配仅代表对应请求，不能证明每个应用、每条路径均使用该出口。详情见[服务说明](service/README.md)。

## Claude 专项保护联动

[下载 Claude Desktop Protection v1.0.0](https://github.com/makelifeasier/claude-desktop-protection/releases/tag/v1.0.0)

主页始终显示「Claude 保护」。查看状态无需下载。未安装时点击“前往 GitHub 下载”才会查询独立仓库的正式发布信息，确认存在安装包后打开 GitHub，不会自动安装。旧 NativeClaudeGuard 仍使用原桌面入口。安装新版后可以打开专项面板，或在状态就绪时请求它以普通桌面身份安全启动 Claude。启用联动需两端满足条件，过期、冲突或无法确认时拒绝启动。独立运行不要求对方存在。

程序不会分发、安装或卸载 Firefox。启用过旧的外链分派、Claude 域名拦截或应用策略时，请先按[迁移说明](installer/使用与应急恢复.md)处理，不能直接把旧有规则视为已经移交。

## 从源码验证

在干净检出目录使用 Windows PowerShell 5.1、.NET Framework 4.x 编译器。配套核心可按 [core](core/MIHOMO-NOTICE.md) 的上游版本和构建脚本生成。使用已验证的核心时，指定同时包含 `verge-mihomo.exe` 和 `managed-core.sha256` 的目录。

```powershell
.\tests\Verify-Offline.ps1 -OutputDirectory "$PWD\build\offline" -ManagedCoreDirectory C:\build\managed-core
```

构建脚本按白名单生成 `payload-check.zip` 和 `setup-check.exe`，报告写入 `verify-offline.json`。离线检查不安装服务或写入 WFP。实际协议验收另见 [guest](tests/guest/README.md)。源代码与受管 Mihomo 核心遵循随附的 [GPL v3](LICENSE)，上游与依赖信息见 [MIHOMO-NOTICE.md](core/MIHOMO-NOTICE.md)。
