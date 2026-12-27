# Clash Kill Switch SuperPower

[English](README.md) · **简体中文** · [官网](https://makelifeasier.github.io/Clash-Kill-Switch-SuperPower/zh/) · [三步安装](#开始使用) · [mklfesr@outlook.com](mailto:mklfesr@outlook.com) · [留言板](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/discussions/1)

**Clash Kill Switch SuperPower** 是为 Clash Verge Rev 打造的 Windows 11 开源防泄漏工具。哪些网站直连，哪些应用必须走代理，都由你决定。

浏览器照常按规则分流，工作软件只走你指定的代理。代理一掉线，SuperPower 就在 Windows 网络层拦住工作软件发起的直连请求。

**[下载 v2.0.1 · Windows 11 x64](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/releases/download/v2.0.1/Clash-Kill-Switch-v2.0.1-win-x64-Setup.exe)** · [更新说明与源码](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/releases/tag/v2.0.1) · [安装与恢复](installer/使用与应急恢复.md)

永久免费 · [GPLv3](LICENSE) 开源 · v2.0.1 发布后开放下载。Windows 安装器尚未签名，请从本项目下载。

## 按你的规则分流，拦住意外直连。

- **保护整台电脑**　切换规则和全局模式时，SuperPower 先暂停联网，确认节点、TUN 和 Windows 过滤规则就绪后再恢复。开启常驻严格保护，重启后也能断网待命。
- **单独保护一个应用**　用两个站点核对出口 IP，也可以让应用在专用账户下运行。
- **保护浏览器和 DNS**　你可以限制 WebRTC 和系统 DNS。视频通话用到的代理如果不支持 UDP，新版核心会拦住这条请求，防止它转为直连。
- **查清拦截原因**　网页打不开，会议连不上？打开「诊断 → 拦截与保护记录」，看看最近的拦截原因和排查建议。

**也在用 Claude Desktop？** [Claude Desktop Protection](#claude-专项保护联动) 可以独立使用。开启联动后，整机保护中断时，Claude 中继会自动断开，恢复后重新核验线路。只想查看状态，打开托盘就行。

**论防护覆盖面和拦截能力，SuperPower 是最强的开源 Clash 防泄漏工具之一。** [对比 12 款工具](#同类项目对比) · [查看故障实测](#保护真正生效了吗)

## 专用账户隔离（可选）

在「应用保护」选中单个 Win32 主程序，启用服务托管和严格双站核验，展开「显示专用账户隔离设置」。必须使用单独的本地普通账户，并独立确认主程序 SHA-256。开启后该账户的其他进程不能直接联网，同一路径的主程序在其他账户下也会受限。关闭前请退出应用及后台进程。

需要阻断其他身份代发的连接时，可在能从本地控制台恢复的专用 Windows 客机中额外启用整台虚拟机隔离。该选项默认关闭，会限制所有账户、DNS 和远程管理。不要在日常主机启用。详见[适用范围和解除操作](service/ISOLATION.zh-CN.md)。

使用该专用账户运行 MihomoAppGuard.exe --launch-isolated，应用需自行配置指定的本机代理。程序文件在授权期间被锁定。不要把现用账户、共享助手、系统服务或 Claude 桌面专项保护纳入此功能。请先阅读[配置及升级说明](service/ISOLATION.zh-CN.md)。[虚拟网络隔离](virtual/README.zh-CN.md)是单独的源码模块，安装应用不会启用它。

## 适合我吗？

| 你最在意的事 | 建议 | 需要接受的取舍 |
| --- | --- | --- |
| 已经使用 Clash Verge Rev，想在分流与全局之间切换 | **Clash Kill Switch**。常驻保护随模式切换，失去接管时断网待命 | 规则保护需要配套核心。切换会断开旧代理连接，远程会话可能中断 |
| 主要想在启用保护时核对 Clash 出口国家或 IP | [clash-egress-guard](https://github.com/tweetyluckless/clash-egress-guard) 的保护流程会核验出口，并做停服务测试 | 本项目整机模式不自动核验每条连接的公网出口。需要固定应用出口时另配专用代理 |
| 自己维护 Windows 防火墙规则，或想按应用查看每条连接 | [simplewall](https://github.com/henrypp/simplewall) 提供 WFP 规则编辑，[Portmaster](https://safing.io/) 提供连接监视和按应用控制 | 本项目侧重 Clash 的模式切换和故障阻断，诊断页只保留有限的状态历史 |
| 想使用带断线保护的现成 VPN 服务 | [Mullvad VPN](https://mullvad.net/en/help/using-mullvad-vpn-app) 自带断线保护和可选 Lockdown | 本项目不提供 VPN 节点，也不替你配置订阅 |

[另看 12 款工具的实现对比](#同类项目对比)

## 一键更新

- **首次升级。** v1.8.0 及更早版本需要手动下载安装包。先退出敏感应用，按安装器提示暂停模式保护，常驻用户请转入待命。完成后确认原保护已恢复。
- **以后升级。** 托盘或「诊断」里点击「检查更新」并确认。程序自动核验项目签名清单和安装包，保留设置并重新打开托盘。下载时可查看进度或取消。
- **防护优先。** 保护占用时只下载，不自动停用。验证过的文件最多在内存保留 30 分钟，方便时再点「安装更新」。文件占用导致替换失败时，安装器尝试还原旧版。
- **核心与程序分开。** 「自动维护配套核心」只负责适配 Clash Verge。Claude Desktop Protection 仍单独安装和更新。[完整更新记录](CHANGELOG.md)

**v2.0.1 修复**　最小化到托盘后，桌面不再残留白条。升级程序后，即使 Clash Verge Rev 仍为 2.6.0，托盘也能在防护空闲时自动更新已核验的旧版配套联锁核心。仅限已同时授权自动维护和跨版本更新的用户，无需重新设置。换核会短暂断网并重启 Clash Verge Rev。请自行恢复保护，确认就绪后再打开敏感应用。

## 保护真正生效了吗？

v2.0.1 尚未使用同一安装包完成双机公网双栈测试、72 小时连续运行测试和完整 RC 验收。

### v2.0.0 组件实测

- **代理不支持 UDP。** 测试线路只支持 TCP 时，v2.0.0 配套核心拒绝了 1 次 UDP 请求。同一线路上的 HTTPS 请求仍返回 200。 本地拒绝计数能说明核心采取的动作，远端是否收包仍需接收端记录。
- **专项线路中断。** 在独立公网测试链上，停止接受新的上游连接后，Claude Desktop Protection 中继约 3.27 秒进入隔离，旧连接关闭，新连接被拒绝。恢复上游后约 6.30 秒重新核验通过，HTTPS 再次返回 200。

测试使用独立运行的配套核心、Claude Desktop Protection v1.1.0 原版中继和临时测试端口，未登录 Claude。时间来自单次观测。联动状态读取中断另用测试程序注入，恢复后中继重新启动并通过核验。

### 历史版本

[查看 v1.9.0 验收报告](docs/acceptance/v1.9.0.zh-CN.md)，了解跨版本升级、文件占用回退、IPv4 / IPv6 公网对照和重启待命的测试结果与边界。

首次开启到确认阻断之间存在短暂窗口，已发出的数据无法收回。**请等保护就绪后再打开敏感应用。**

## 开始使用

准备好自己的代理线路。日常分流选「规则」，命中 DIRECT 的网站会看到你的直连 IP。想让公网流量只走指定上游，选「全局」，并保持上游 IP 锁定和包层拦截开启。

1. **打开 Clash Verge Rev。** 确认代理可用，开启 TUN。日常分流选「规则」，全局模式请选择固定节点。
2. **安装 Clash Kill Switch。** [下载安装包](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/releases/download/v2.0.1/Clash-Kill-Switch-v2.0.1-win-x64-Setup.exe)，双击运行，确认管理员提示，保留默认安装位置。
3. **从托盘开启保护。** 首次安装默认关闭。在「保护」页选择与 Verge 一致的规则或全局保护。等界面显示相应保护已开启，再打开敏感应用。

程序会自动匹配受支持的核心。首次适配时，可能会提示你确认重启 Verge。需要跨重启保护时，单独开启「常驻严格保护」。

<details>
<summary>高级说明 · 校验安装包（SHA-256）</summary>

安装器尚无 Windows 数字签名。如需核对文件，在下载目录打开 PowerShell，运行以下命令。

```powershell
Get-FileHash .\Clash-Kill-Switch-v2.0.1-win-x64-Setup.exe -Algorithm SHA256
```

对照[校验清单](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/releases/download/v2.0.1/SHA256SUMS.txt)中同名文件的 SHA-256。如果不一致，请勿运行安装包。

</details>

<details>
<summary>兼容性与故障恢复</summary>

内置配套核心适用于 **Clash Verge Rev 2.6.0 / Mihomo v1.19.35**。若切换后仍断网，保持敏感应用关闭，检查节点、TUN、配套核心和托盘菜单后重试。卸载时若看不到恢复确认框，按 **Alt+Tab** 查找。解除常驻可能立即恢复直连。[故障恢复](installer/使用与应急恢复.md) · [签名说明](SIGNING.md)

</details>

<img src="docs/images/protection-zh.png" width="540" alt="保护首页，可选择规则、全局和常驻严格保护">

*界面预览使用模拟状态。* [防护选项](docs/images/options-zh.png) · [界面设置](docs/images/appearance-zh.png)

<a id="选择保护模式"></a>

## 功能与独立的 Claude 专项保护

| 需要保护的对象 | 用哪个功能 |
| --- | --- |
| 整机网络 | 规则保护保留分流。全局保护可锁定上游。常驻严格保护默认关闭，开启后关闭当前模式会进入断网待命 |
| 某个 EXE 或 MSIX 应用 | 在「应用保护」单独配置代理和允许的首跳。可选严格出口核验连续两次匹配后才临时放行，两次检查之间仍有时间差 |
| Chrome、Edge、Brave、Firefox | 在「防护选项」设置浏览器隐私策略。限制 WebRTC 可能影响通话和会议 |
| Claude 桌面版、辅助进程和专用 Firefox | 单独安装 [Claude Desktop Protection](https://github.com/makelifeasier/claude-desktop-protection/releases/latest)。两款软件可独立使用，分别安装、配置和升级 |

应用保护按路径或包身份匹配。先退出目标及其后台进程，再配置代理、允许的 TCP 首跳和监听端口。包外辅助程序需单独选择。旧版用户请先[迁移已有规则](installer/使用与应急恢复.md)。涉及整机 DNS 的选项会影响其他应用。

<a id="claude-专项保护联动"></a>

### Claude Desktop Protection 怎么联动？

**切换场景**　Claude 正在走专项线路，你从规则保护切到全局保护。若专项检测到整机保护暂未就绪，它会关停中继并断开原连接。整机恢复就绪后，专项重新检查本地规则、原 Cage 进程和出口。通过后才允许重新连接。手动停止中继会取消等待，联动不会自动打开 Claude 或 Firefox。

1. **分开安装。** [下载 Claude Desktop Protection](https://github.com/makelifeasier/claude-desktop-protection/releases/latest)。只需 Claude 保护可以单独装它。专项管理 Claude 桌面版、辅助进程和可选的专用 Firefox。按[安装指南](https://github.com/makelifeasier/claude-desktop-protection/blob/v1.0.8/docs/setup.md)准备 Claude Desktop MSIX、ClaudeCage、专用 Mihomo 和 Node.js，配置线路及预期出口。
2. **从 Kill Switch 打开专项。** 在「防护选项」勾选「显示 Claude 入口及按需诊断（需单独安装）」，回到「保护」点「Claude 专项保护」。未安装时可前往下载。打开「诊断 → 拦截与保护记录 → Claude」，查看整机阻断、专项中继、联动和出口核验情况。仅打开或刷新记录时通过专项的本机只读接口读取。页面是当时的快照，无法判断某次请求的去向。不会启动中继、启用联动或将专项信息加入复制报告。
3. **让专项跟随整机状态。** 确认 Kill Switch 的规则或全局保护已经就绪。在专项的「配置线路 → 持续校验」勾选「启用与 Clash Kill Switch 的联动」，保存后启用专项，等出口核验通过再启动应用。两个开关默认都关闭。

整机规则始终有效。请勿让「应用保护」重复接管相同程序或端口。若全局保护阻止 Cage 直接出站，可按[线路配置](https://github.com/makelifeasier/claude-desktop-protection/blob/v1.0.8/docs/setup.md)选择现有上游隧道网卡。默认 Hysteria2 首跳需要支持 UDP 的上游。联动不会自动换节点或增加直连例外。[联动条件与恢复行为](https://github.com/makelifeasier/claude-desktop-protection/blob/v1.0.8/docs/runtime.md#联动接口)

## 规则保护与自动维护配套核心

v2.0.1 内置 **Clash Verge Rev 2.6.0 / Mihomo v1.19.35** 的 Windows x64 稳定服务配套核心。首次适配这一组合无需下载。仍在使用 2.5.10 / v1.19.33 的用户可按需获取已核准的旧版配套包。[更新说明](CHANGELOG.md) · [核验与发布流程](core/UPDATES.md)

**规则模式下的 UDP。** 如果命中规则所选的出站不支持 UDP，本版打包的 Mihomo v1.19.35 配套核心会拒绝该 UDP 流量，不再尝试后续的 `DIRECT` 或其他规则。明确命中 `DIRECT` 的流量和支持 UDP 的代理仍按原方式处理。旧版核心需更新后才有此保护。

使用配套核心、开启 TUN 并启用一种保护后，点「切换到全局保护」或「切换到规则保护」。确认后会暂时断网，通过 Clash Verge Rev 2.6.0 的托盘菜单切换，并关闭旧代理连接。客户端、服务和核心保持运行，远程会话可能需要重新连接。请为 GLOBAL 选择固定节点。首次使用时 Windows 可能短暂展开隐藏图标。程序核对原进程、节点、保存模式、运行模式、TUN 和防火墙规则后才恢复联网。无法识别菜单时会保持阻断，请收起已打开的菜单、确认 Verge 托盘图标可用后重试。

切到全局需要开启上游 IP 锁定和包层拦截，并选择可用的代理节点。v2.0.1 支持带常驻的规则与全局双向切换。切换中断时，先检查配套核心、TUN 和节点，按界面提示重试或切回原保护。未确认接管前保持阻断，请勿直接解除阻断。

**v2.0.1 的 TUN 自动恢复**　如果 Clash Verge 仍要求开启 TUN，但网卡或路由持续不可用，托盘会在阻断流量后尝试恢复。需要配套核心和已核验的规则保护或全局保护，全局模式还需锁定上游并启用包层拦截。恢复时可能重启 Clash Verge，核对原模式、节点和防护规则后才解除阻断。手动关闭 TUN 后不会擅自打开。每次故障只自动尝试一次，两次自动尝试至少间隔 5 分钟。

1. 在 Clash Verge 中选择 Rule 并开启 TUN，再点首页「选择规则保护」。核心已就绪时直接复用。首次切换前会询问本次授权，也可从「防护选项」手动启用或恢复原核心。
2. 经常使用规则保护、能接受短时断网的用户可以在「防护选项」启用「自动维护配套核心」。默认关闭。旧版的授权只适用于同版恢复，升级后请点「自动维护（仅同版）」重新确认跨版本更新。关闭开关会保留当前核心。
3. 授权后，托盘发现 Clash Verge 更新替换了曾启用的配套核心，会在没有防护任务时检查适配。未来版本须匹配发布者签名清单中的客户端版本、原核心和配套文件校验值。获取失败或尚无匹配包时保留现有核心，等待兼容更新。手动恢复原版后不会后台重装。

需要换核时请在电脑前操作。程序先核验文件，再短暂阻断联网、备份原核心并重启 Clash Verge，远程连接可能中断。启动后复查核心身份、同步联锁、运行模式和 TUN。已有防护或未清理的规则会阻止自动切换。请等待现有任务结束，不必为更新解除防护。

切换本身失败会尝试回退。若从规则保护入口发起，回退后临时阻断仍会保留，可以重试，或先退出敏感应用再从托盘解除。若核心切换成功但服务未确认接管，也会保留阻断。仅更换核心时，程序会保留节点、订阅、TUN 和现有模式。主动切换保护模式时，程序会同步修改 Clash Verge 的模式。请在 Clash Verge 选择 Rule 并打开 TUN，以程序显示规则保护就绪为准。

## 常驻严格保护（默认关闭）

**v2.0.1**　安装与本版匹配的配套核心后，规则与全局共用一个常驻开关。在保护已经就绪时，通过 Clash Verge 2.6.0 的模式菜单或 Kill Switch 发起切换，先阻断外网，再核验实际模式、保存的模式、TUN、节点选择与 Windows 防护。切换会关闭原代理连接。日常切换无需重启，首次换装配套核心需要重启一次 Clash Verge。旧核心没有此联动能力。

| 当前状态 | 联网范围 |
| --- | --- |
| 常驻全局 | 代理只可连接已锁定的上游，保持包层和物理网卡 IPv6 限制。 |
| 常驻规则 | 普通应用经 TUN 或本地代理交给已核验的核心。由核心按规则分流，命中 DIRECT 的目标可看到直连地址。物理网卡 IPv6 直连仍被阻断。不会为其他代理、专用浏览器或应用增加例外。 |
| 待命、切换未完成 | 保留阻断。切到 Direct、关闭 TUN 或缺少匹配的核心都不能解除阻断。要恢复请检查节点和 TUN，在首页重试目标模式。 |

规则分流由服务持有临时许可。服务异常退出会失去该许可，重新启动服务不等于已经恢复。全局许可随托盘会话失效。切换到一张新网卡后可能需要重试以核验新接口。

### 访问失败时，如何找到原因

打开 **诊断 → 拦截与保护记录**，在本机重现问题后点「刷新」。先按发生时间和程序查看拦截，再核对状态变化。不要为了排查而关闭保护。

- **拦截原因**按防护类型归并近期 Windows 事件，列出影响和排查建议。新版配套核心的 UDP 防回落另列自启动以来的累计拒绝次数和最近时间，核心重启后归零。
- **事件明细**显示能核对到本产品过滤器的记录。系统提供时显示时间、程序文件名、协议和远端端口。单次读取近 15 分钟内最多 1,024 条 Windows 网络事件。未开启采集、权限不足、规则已移除或读取不完整时可能缺记录。一次访问可能产生多条事件。
- **当前限制**列出模式、应用、系统 DNS、浏览器策略等排查线索。浏览器可能在发送前就取消请求，这类策略无法逐请求归因。
- **状态变化**显示服务最近 24 次状态变更和当前严格应用保护进程最近 24 次撤权触发原因。历史仅存内存，重启相应进程后清空。

报告只在打开或刷新时读取，不改变系统审计和防护设置，不写访问日志。「复制脱敏报告」不包含程序名、路径、端口明细、网址、IP 或节点。报告中的计数不能用于推断每次访问的结果。

适合希望电脑在 Clash 尚未启动、托盘退出或 Windows 重启时保持断网的用户。原有使用方式默认不变。

1. 在本机操作。先停止敏感传输，确保可以在本地恢复网络。不要只依赖手机远程连接来操作此开关。
2. 打开「保护」首页，点击右上角的「常驻保护说明」。确认已启用上游 IP 固定、包层锁定且没有允许局域网直连，再点击下方的「常驻严格保护」。可在已核验的规则或全局保护中直接开启常驻。
3. 确认后会立即限制整机外网。等待「常驻严格保护 · 断网待命」或所选模式的保护已开启。若出现「未确认」，请先停止传输并检查服务。待命期间 DNS 和自动获取地址可能受限，节点请使用缓存或明确指定的 IP。
4. 开启 TUN 后选择规则或全局保护。关闭模式保护会转入断网待命。重启后需再次核验目标模式才能恢复联网。
5. 要取消常驻，再次点击下方的常驻按钮并确认关闭。托盘异常时可在开始菜单使用「解除常驻严格保护」，或以管理员身份运行此版本安装程序并附加 --emergency-release-resident 参数。应用保护、临时阻断与模式保护独立管理，详见[应急恢复](installer/使用与应急恢复.md)。

首次从可直连状态开启时，规则生效前已发送的数据无法收回。常驻规则只在用户选择后建立。仅需当前托盘会话内断网的用户可选[断网待命](tests/Activation-Standby.md)。

## 如何读懂托盘

### 本地只读诊断与安全恢复

在「诊断」选择「一键诊断」，只读检查本机。程序分别显示整机模式、常驻、核心、TUN、上游、应用、DNS、IPv6 和浏览器管理记录。缺少读数时请先暂停敏感应用。应用状态以标明的服务或托盘会话为准。路由存在不能证明公网可达，管理记录也不能证明浏览器已应用策略。「复制诊断信息」重新读取并复制固定字段与托盘快照，省略节点、地址、凭据和原始报错。「校验规则」和公网探活仍为单独操作。

托盘无法启动时，在脚本所在目录使用普通 Windows PowerShell 运行 `.\Clash-Kill-Switch.ps1 -Diagnose`，可加 `-Json`。此命令仅查应用服务，不接管独立的托盘会话。没有随附的服务程序时会查找默认安装目录。自定义客户端的核心状态可能显示未知。

「安全恢复 TUN」只处理配置仍要求 TUN、模式规则已就绪、配套核心可核验、系统路由未确认的情况。确认后先阻断外网，必要时重启 Clash Verge，重新核对原节点、模式、网卡和保护。失败可能保留阻断。要解除保护，请先停止敏感流量，再单独确认相应开关。解除可能暴露真实 IP，常驻、应用与其他软件的限制仍需分别核对。

顶部显示从运行核心读取的 Global、Rule 或 Direct 和 TUN 状态。主卡片显示本程序的保护状态。客户端已使用 Rule 并不意味着防火墙已接管。普通核心可使用固定节点的全局保护，托盘会定期检查模式变化。规则保护还要求实际运行的受管核心提供联锁接口，服务确认 WFP 规则，且网络闸已经解除。运行中的普通核心通过兼容性检查后可按需适配。只有确认核心离线后才允许预先设置阻断，此时联网要等受管核心启动、切至 Rule 并通过检查。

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

放行期间目标每秒核验一轮，许可从上一次成功核验的请求开始算起有效 3 秒。隔离时目标每 2 秒一轮，需连续两轮匹配才能恢复。严格模式须同时填写主观测地址和实际业务域名下的 HTTPS 来源 IP 回显地址。两站须不同域名、返回同一预期 IP，共用 3 秒预算。旧配置在补填业务地址前保持隔离，原第二观测站不会自动转为业务站。若业务站不提供回显，无法用该模式核实其出口。严格模式每个已配置站点按上述频率接收请求。首次超时或不匹配时撤销临时许可并停止旧代理连接，过期后同样隔离。服务重启需重新核验。出口变化后，发现并完成隔离前仍可能有业务流量通过。若上游让两次核验均走 A，其他业务请求走 B，服务仍可能漏检。需要所有网站使用同一出口时，须由上游保证。详情见[服务说明](service/README.md)。

## 全局保护的本地检查

未确认核心同步联锁时，托盘会提示正在用定时检查核对状态。全局会话运行时，托盘约每 3 秒检查 TUN，每 3 轮核对本地控制器的模式及节点设置。切换或刷新期间可能推迟，无法保证立即发现变化。这里不定时查询公网出口 IP。

## 同类项目对比

选型时，先区分两种情况。隧道断开时，防火墙需要拦住意外直连。代理仍在运行但出口变化时，仅检查 TUN 是否在线无法发现差异。

下表按整机、应用和浏览器三个层面，对照各工具在断线、切换和恢复时的处理方式。本项目按 v2.0.1 更新，其他 12 款工具以 2026 年 12 月 16 日查阅的公开资料为准。

| 项目 | 保护对象或工作方式 | 关键动作与取舍 |
| --- | --- | --- |
| **Clash Kill Switch SuperPower** | Windows 11 · Clash Verge Rev | 规则和全局均支持常驻保护。切换前先阻断，代理不支持 UDP 时拒绝回落。可选专用账户隔离、双站核验、WebRTC 与 DNS 限制。核验只反映两站所见的出口。 |
| [clash-egress-guard](https://github.com/tweetyluckless/clash-egress-guard/blob/cb4cdca848523623bfc5a85c5452cea87353ea2e/README.md) | Clash Verge Rev 整机 | 保护模式固定出口、拒绝 UDP，切回保护时核验出口并做停服务测试。 |
| [daemon-killer](https://github.com/zhousiru/daemon-killer/blob/6257425febfbe8de2dfa21661b4d819e3d1208e7/README.md) | Clash TUN 与物理网卡 | 防火墙规则在守护进程退出后保留。Windows 按路径豁免核心，保留 DIRECT 分流。 |
| [ProxyGauge](https://github.com/ValenLan/ProxyGauge/blob/84e08fe3155a8c98b944eeda3a7eabedec049dac/README.md) | 按 Windows 用户保护，支持 ARM64 | 交叉核对多个出口查询源，支持第二出口诊断，界面退出后持久规则仍在。 |
| [Tunnel Guard](https://github.com/ed1ct7/tunnel-guard/blob/79e724572f7f90be9263ae3e0e82a3b40f9b1941/README.md) | v2rayN 与 Mihomo | 配合 Rule 与 TUN 管理整机防火墙和分流，也能手动阻断进程组。 |
| [mihomo-service](https://github.com/virtuezo/mihomo-service/blob/65d69589f8b60f910c5f8513c6582bafcfeede3b/README.md) | Windows 服务托管整机 TUN | 持久规则在启动阶段生效，节点故障时可按顺序切换。 |
| [Antlane](https://github.com/lprensoft/antlane/blob/c0489afee51fc5037ecb42b1d64e952053474711/README.md) | 分应用透明代理与子进程树 | 支持子进程继承、持久 WFP 阻断与 WSL 2 代理入口，适合会拉起多个辅助程序的工具链。 |
| [Routa](https://github.com/c0010c/Routa/blob/462a61201f57223a84be15c4058250aa3106c7cf/README.md) | 应用与进程分流 | 按需开启 TUN，服务退出后保留持久阻断，[动态许可随会话结束而撤销](https://github.com/c0010c/Routa/blob/462a61201f57223a84be15c4058250aa3106c7cf/src-tauri/procsvc/src/wfp.rs#L3-L8)。 |
| [Velo](https://github.com/DustScarbJ/Velo/blob/266c02181da31fe3f629ad9e5c2f0919ed29fd37/README.md) | 按应用和地区选择节点 | 可按 IP、地区和 ASN 筛选节点，目标节点全部失效时可[结束指定应用](https://github.com/DustScarbJ/Velo/blob/266c02181da31fe3f629ad9e5c2f0919ed29fd37/src/controller.py#L496-L514)。 |
| [ExitLock](https://github.com/liuyun-c/ExitLock/blob/37c8af928dd30bdcbb27fa8974a9e43a28b189be/README.md) | 整机保护与特定 AI 服务 | 遇到未经确认的新出口时，可暂停选定服务，等待用户确认。 |
| [KwikProxy](https://github.com/kanabicks/KwikProxy/blob/af49d2639746f1d9f28f25c0a4bf7fe496ece067/README.md) | 自带 Mihomo 的 Windows 客户端 | 使用动态 WFP 会话，持有会话的进程退出时自动清除相应过滤器。 |
| [Claude VPN Guard](https://github.com/tianhuojeff/claude-vpn-guard/blob/860452a04bd9d14416d18094ef6883f7922d0e0b/README.md) | Claude 专用入口 | 持久规则限制连接，可核对出口国家、切换节点，并在异常时关闭 Claude。 |
| [IpLeash](https://github.com/hosseinnarimanirad/IpLeash/blob/a66e231875060bf9ab0615cab5d90ffbc99b91b9/README.md) | 用整机公网 IP 判断指定程序能否联网 | 公网 IP 不符或无法获取时应用阻断规则。应用单独走代理时，实际出口可能与整机不同。 |

这个样本里，Clash Kill Switch 的特点是把**内核级配置联锁、指定应用的出口核验与临时授权、整机启动期阻断**放进同一套工具。各项需按场景启用。若工作流依赖通用子进程继承，请注意本项目按程序路径或包家族识别应用，包外辅助程序需要单独选择。

[应用身份与放行条件](service/README.md) · [严格模式测试用例](tests/service/StrictExitTests.cs) · [隔离客机测试矩阵](tests/guest/README.md)

## 从源码验证

发布后请核对 [v2.0.1 标签](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/tree/v2.0.1)和[源码包](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/releases/download/v2.0.1/mihomo-kill-switch-windows-v2.0.1-source.zip)与安装器构建记录是否一致。使用本版前请阅读[正式版发布说明](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/releases/tag/v2.0.1)。

构建时请在 Windows x64 干净检出目录使用 Windows PowerShell 5.1、.NET Framework 4.x 和安装在 Program Files 下的 x64 .NET SDK 10.0.301（运行时 10.0.9）。普通用户无需安装 SDK。配套核心可按 [core](core/MIHOMO-NOTICE.md) 的上游版本和构建脚本生成。使用已验证的核心时，指定同时包含 `verge-mihomo.exe` 和 `managed-core.sha256` 的目录。

```powershell
.\tests\Verify-Offline.ps1 -OutputDirectory "$PWD\build\offline" -ManagedCoreDirectory C:\build\managed-core
```

构建脚本按白名单生成 `payload-check.zip` 和 `setup-check.exe`，报告写入 `verify-offline.json`。离线检查不安装服务或写入 WFP。实际协议验收另见 [guest](tests/guest/README.md)。源代码与受管 Mihomo 核心遵循随附的 [GPL v3](LICENSE)，上游与依赖信息见 [MIHOMO-NOTICE.md](core/MIHOMO-NOTICE.md)。

## 留言与反馈

欢迎在[留言板](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/discussions/1)用中文或英文分享体验、提建议。配置遇到困难可以[去问答区提问](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/discussions/categories/q-a)，遇到故障可以[提交 Issue](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/issues)。内容公开可见，请勿在正文或截图中泄露订阅链接、令牌、IP 地址或原始日志。
