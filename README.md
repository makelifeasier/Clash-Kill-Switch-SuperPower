# Clash Kill Switch · Mihomo Kill Switch for Windows

**代理还连着，出口 IP 却变了，怎么办？** Clash Kill Switch 可以分别保护整机和指定应用。开启应用的严格出口保护后，首次核验超时或 IP 不符就会撤销临时许可，停止旧代理连接。目标每 2 秒检查一次，观测有效期 6 秒。两次检查之间仍有时间差。

| 你要防什么 | 选择哪种保护 |
| --- | --- |
| TUN 消失后流量回落到直连 | **全局保护**，锁定上游并启用包层拦截 |
| 日常分流时失去规则约束 | **规则保护**，通过配套 Mihomo 核心联锁，确认防火墙已接管 |
| 指定应用走错出口 | **应用保护**，可开启严格出口核验，检查代理实际使用的公网 IP |
| 重启电脑后 Clash 还没启动 | **常驻严格保护**，托盘退出或重启后仍可断网待命 |

常驻严格保护默认关闭，与规则保护互斥。开启前请确保能在本机操作并恢复网络。

A Windows 11 kill switch for Clash Verge Rev and Mihomo. Lock down the whole machine, enforce Rule mode with a compatible core, or protect individual apps. Strict app mode checks the expected exit IP and revokes temporary access on a mismatch or timeout.

官方永久免费。允许依照 GPLv3 收费再分发，第三方收费不代表官方。另一个独立项目见 [claude-desktop-protection](https://github.com/makelifeasier/claude-desktop-protection)。

[下载安装包 v1.4.3](https://github.com/makelifeasier/mihomo-kill-switch-windows/releases/download/v1.4.3/Clash-Kill-Switch-v1.4.3-win-x64-Setup.exe) · [校验值和源码](https://github.com/makelifeasier/mihomo-kill-switch-windows/releases/tag/v1.4.3) · [Code signing policy](SIGNING.md) · [GPLv3](LICENSE)

正式版 **v1.4.3**，适用于 Windows 11 x64 和 Windows PowerShell 5.1。正式发布历史见 [GitHub Releases](https://github.com/makelifeasier/mihomo-kill-switch-windows/releases)。Windows 安装器尚无 Authenticode 签名。

Clash Kill Switch 负责网络保护。它可以限制全局直连、保持 Rule 模式边界、限制所选应用的联网路径，并在严格模式下持续核验出口。Claude Desktop Protection 是独立可选程序，负责自己的代理、专用浏览器和应用启动。

## 一键启用配套核心

在「防护选项」选择「一键启用配套核心」。需要规则保护，或经常切换 Clash 模式时建议开启。首次支持 Windows x64 的 Clash Verge Rev 2.5.10 稳定服务核心及 Mihomo v1.19.33。请在电脑前操作，先退出敏感应用并关闭全局、规则和常驻保护。

切换时会短暂阻断联网并重启 Clash Verge。程序保存原核心，通过 Clash Verge 自带的服务安装器更新服务核心，启动后确认核心身份、联锁、模式和 TUN。失败会尝试恢复原核心，并在恢复失败时保留临时阻断。成功后可从同一按钮恢复原核心。

托盘定时检查核心兼容性。Clash 更新后如果更换了核心，界面会提示检查配套版本。程序不会自动重装，也不会拿旧配套核心覆盖较新的官方核心。Clash Verge 的订阅和用户配置由 Clash Verge 管理。

## 常驻严格保护（默认关闭）

适合希望电脑在 Clash 尚未启动、托盘退出或 Windows 重启时保持断网的用户。原有使用方式默认不变。

1. 在本机操作。先停止敏感传输，确保可以在本地恢复网络。不要只依赖手机远程连接来操作此开关。
2. 打开「保护」首页，点击右上角的「常驻保护说明」。确认已启用上游 IP 固定、包层锁定且没有允许局域网直连，再点击下方的「常驻严格保护」。规则保护期间需要先退出规则保护。
3. 确认后会立即限制整机外网。等待「常驻严格保护 · 断网待命」或全局保护已开启的状态。若出现「未确认」，请先停止传输并检查服务。待命期间 DNS 和自动获取地址可能受限，节点请使用缓存或明确指定的 IP。
4. 将 Clash 切到 Global 并启动 TUN，再开启全局保护。关闭全局或退出托盘后，常驻规则仍将限制外网。重新启动系统后需要重新建立可用的全局会话。
5. 要取消常驻，再次点击下方的常驻按钮并确认关闭。托盘异常时可在开始菜单使用「解除常驻严格保护」，或以管理员身份运行此版本安装程序并附加 --emergency-release-resident 参数。应用保护、临时阻断与模式保护独立管理，详见[应急恢复](installer/使用与应急恢复.md)。

首次从可直连状态开启时，规则生效前已发送的数据无法收回。常驻规则只在用户选择后建立。仅需当前托盘会话内断网的用户可选[断网待命](tests/Activation-Standby.md)。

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

## 全局保护的本地检查

未确认核心同步联锁时，托盘会提示正在用定时检查核对状态。全局会话运行时，托盘约每 3 秒检查 TUN，每 3 轮核对本地控制器的模式及节点设置。切换或刷新期间可能推迟，无法保证立即发现变化。这里不定时查询公网出口 IP。

## Claude 专项保护联动

[下载 Claude Desktop Protection 最新正式版](https://github.com/makelifeasier/claude-desktop-protection/releases/latest)

「防护选项」里的 Claude 专项入口默认关闭。勾选后可从主页打开独立的 Claude Desktop Protection 面板。没有安装时可确认打开独立项目的 GitHub 下载页。配置、启用保护和打开 Claude 或专用 Firefox 均在专项面板操作。


程序不会分发、安装或卸载 Firefox。启用过旧的外链分派、Claude 域名拦截或应用策略时，请先按[迁移说明](installer/使用与应急恢复.md)处理，不能直接把旧有规则视为已经移交。

## 从源码验证

在干净检出目录使用 Windows PowerShell 5.1、.NET Framework 4.x 编译器。配套核心可按 [core](core/MIHOMO-NOTICE.md) 的上游版本和构建脚本生成。使用已验证的核心时，指定同时包含 `verge-mihomo.exe` 和 `managed-core.sha256` 的目录。

```powershell
.\tests\Verify-Offline.ps1 -OutputDirectory "$PWD\build\offline" -ManagedCoreDirectory C:\build\managed-core
```

构建脚本按白名单生成 `payload-check.zip` 和 `setup-check.exe`，报告写入 `verify-offline.json`。离线检查不安装服务或写入 WFP。实际协议验收另见 [guest](tests/guest/README.md)。源代码与受管 Mihomo 核心遵循随附的 [GPL v3](LICENSE)，上游与依赖信息见 [MIHOMO-NOTICE.md](core/MIHOMO-NOTICE.md)。
