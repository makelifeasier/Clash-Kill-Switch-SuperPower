# Clash Kill Switch SuperPower

[English](README.md) · **简体中文** · [官网](https://makelifeasier.github.io/Clash-Kill-Switch-SuperPower/zh/) · [三步安装](#开始使用) · [对比 12 款工具](#同类项目对比) · [留言板](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/discussions/1) · [mklfesr@outlook.com](mailto:mklfesr@outlook.com)

**为 Clash Verge Rev 打造的 Windows 11 系统级 WFP 防泄漏工具。** 浏览器照常按你的规则分流，工作软件锁死在你指定的代理；代理一掉线，SuperPower 直接在 Windows 网络层拦住意外直连。

**[下载 v2.0.1 · Windows 11 x64](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/releases/download/v2.0.1/Clash-Kill-Switch-v2.0.1-win-x64-Setup.exe)** · [更新说明与源码](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/releases/tag/v2.0.1) · [安装与恢复](installer/使用与应急恢复.md)

永久免费 · [GPLv3](LICENSE) 开源 · 首次安装**默认关闭保护**，换核前自动备份原版核心，支持一键恢复与卸载。*（Windows 安装器尚未签名，建议从本项目下载并[核对 SHA-256](#开始使用)。）*

<p align="center">
  <img src="docs/images/protection-zh.png" width="540" alt="保护首页，可选择规则、全局和常驻严格保护">
  <br>
  <em>界面预览使用模拟状态 · <a href="docs/images/options-zh.png">防护选项</a> · <a href="docs/images/appearance-zh.png">界面设置</a></em>
</p>

## 为什么选择 Clash Kill Switch SuperPower？

- **保留规则分流，也支持开机断网待命。** 在 **规则（Rule）** 与 **全局（Global）** 模式间免重启切换，切换前先在 Windows 过滤平台（WFP）暂停外网，核验节点、TUN 与防火墙规则就绪后再恢复。v2.0.1 支持在规则与全局下均开启**常驻严格保护**，重启后也能保持断网待命。
- **堵住静默 UDP 回退、DNS 与 WebRTC 泄漏。** 可在「防护选项」限制 WebRTC 和系统 DNS；在规则模式下，若应用或视频通话命中的代理不支持 UDP，新版配套 Mihomo 核心会直接拒绝该 UDP 请求，防止其静默回落到 `DIRECT`。
- **按应用锁定出口 IP，可选专用账户隔离。** 将指定 EXE 或 MSIX 应用绑定到专用代理，严格模式支持双站持续核验出口 IP 并在异常时撤权断连，也支持独立本地账户隔离。
- **拦截原因可查，TUN 异常可安全自愈。** 网页打不开或会议连不上时，打开「诊断 → 拦截与保护记录」查看近期 WFP 拦截、UDP 拒发记录与排查建议；内置 **安全恢复 TUN**，可在断网保护下尝试拉起异常的 TUN 网卡。
- **保护优先的一键更新。** 托盘内点击检查更新并核验签名清单，升级绝不擅自关闭当前防护；若文件占用导致替换中断，安装器会自动尝试回滚旧版。

> **也在用 Claude Desktop？** 独立组件 [Claude Desktop Protection](#claude-专项保护联动) 可与本工具联动：整机保护中断时自动掐断 Claude 中继，恢复后重新核验线路再放行，托盘即可查看状态。

**论防护覆盖面和故障拦截能力，SuperPower 是目前最强的开源 Clash 防泄漏工具之一。** [对比 12 款工具](#同类项目对比) · [查看故障实测](#保护真正生效了吗)

## 开始使用

> 请先准备好自己的代理线路。日常分流选「规则」，命中 `DIRECT` 的网站会看到你的直连 IP；若想让整机公网流量只走固定上游，选「全局」并保持上游 IP 锁定和包层拦截开启。

1. **打开 Clash Verge Rev。** 确认代理可用并开启 **TUN**；日常分流选「规则」，全局模式请选择固定节点。
2. **安装 Clash Kill Switch SuperPower。** [下载 v2.0.1 安装包](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/releases/download/v2.0.1/Clash-Kill-Switch-v2.0.1-win-x64-Setup.exe)，双击运行，确认管理员提示并保留默认安装位置。
3. **从托盘开启保护。** 首次安装默认关闭。在「保护」页选择与 Verge 一致的规则或全局保护，**等界面显示保护已开启后，再打开敏感应用。**

程序会自动匹配受支持的核心（首次适配可能会提示重启一次 Verge）。需要跨重启断网保护时，再单独开启「常驻严格保护」。

<details>
<summary>高级说明 · 校验安装包（SHA-256）</summary>

安装器尚无 Windows 数字签名。如需核对文件，在下载目录打开 PowerShell 运行：

```powershell
Get-FileHash .\Clash-Kill-Switch-v2.0.1-win-x64-Setup.exe -Algorithm SHA256
```

对照[校验清单](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/releases/download/v2.0.1/SHA256SUMS.txt)中同名文件的 SHA-256。如果不一致，请勿运行安装包。

</details>

<details>
<summary>兼容性、应急恢复与安全卸载</summary>

- **内置配套核心：** 适用于 **Clash Verge Rev 2.6.0 / Mihomo v1.19.35**（仍在使用 2.5.10 / v1.19.33 的用户可按需获取已核准的旧版配套包）。
- **若切换后仍断网：** 保持敏感应用关闭，检查节点、TUN、配套核心和 Verge 托盘菜单后重试。
- **卸载或解除常驻：** 卸载时若看不到恢复确认框，按 **Alt+Tab** 查找；托盘异常时可在开始菜单使用「解除常驻严格保护」，或以管理员身份运行此版本安装程序并附加 `--emergency-release-resident` 参数。解除常驻可能立即恢复直连，请先退出敏感应用。
- 详见[安装与应急恢复](installer/使用与应急恢复.md) · [签名说明](SIGNING.md)。

</details>

<a id="选择保护模式"></a>

## 能保护什么？

| 需要保护的对象 | 用哪个功能 |
| --- | --- |
| **整机网络** | 规则保护保留分流，全局保护可锁定上游；常驻严格保护默认关闭，开启后关闭当前模式会进入断网待命 |
| **某个 EXE 或 MSIX 应用** | 在「应用保护」单独配置代理和允许的首跳；可选严格出口核验，需连续两次匹配才临时放行（两次检查之间仍有时间差） |
| **Chrome、Edge、Brave、Firefox** | 在「防护选项」设置浏览器隐私策略（限制 WebRTC 可能影响音视频通话和会议） |
| **Claude 桌面版、辅助进程和专用 Firefox** | 单独安装 [Claude Desktop Protection](https://github.com/makelifeasier/claude-desktop-protection/releases/latest) 并开启联动，两款软件各自独立安装、配置和升级 |

## 适合我吗？

| 你最在意的事 | 建议 | 需要接受的取舍 |
| --- | --- | --- |
| 已经使用 Clash Verge Rev，想在分流与全局之间切换 | **Clash Kill Switch SuperPower**。常驻保护随模式切换，失去接管时断网待命 | 规则保护需要配套核心；切换会断开旧代理连接，远程会话可能中断 |
| 主要想在启用保护时核对 Clash 出口国家或 IP | [clash-egress-guard](https://github.com/tweetyluckless/clash-egress-guard) 的保护流程会核验出口，并做停服务测试 | 本项目整机模式不自动核验每条连接的公网出口；需要固定应用出口时另配专用代理 |
| 自己维护 Windows 防火墙规则，或想按应用查看每条连接 | [simplewall](https://github.com/henrypp/simplewall) 提供 WFP 规则编辑，[Portmaster](https://safing.io/) 提供连接监视和按应用控制 | 本项目侧重 Clash 的模式切换和故障阻断，诊断页只保留有限的状态历史 |
| 想使用带断线保护的现成 VPN 服务 | [Mullvad VPN](https://mullvad.net/en/help/using-mullvad-vpn-app) 自带断线保护和可选 Lockdown | 本项目不提供 VPN 节点，也不替你配置订阅 |

## 同类项目对比

选型时先区分两种场景：**隧道断开时**，防火墙需要拦住意外直连；**代理仍在运行但出口变化时**，仅检查 TUN 是否在线无法发现差异。

下表按整机、应用和浏览器三个层面，对照各工具在断线、切换和恢复时的处理方式。本项目按 **v2.0.1** 更新，其他 12 款工具以 2026 年 12 月 16 日查阅的公开资料为准。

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

这个样本里，Clash Kill Switch SuperPower 的特点是把**内核级配置联锁、指定应用的出口核验与临时授权、整机启动期阻断**放进同一套工具（各项按需启用）。若工作流依赖通用子进程继承，请注意本项目按程序路径或包家族识别应用，包外辅助程序需单独选择。

[应用身份与放行条件](service/README.md) · [严格模式测试用例](tests/service/StrictExitTests.cs) · [隔离客机测试矩阵](tests/guest/README.md)

<a id="claude-专项保护联动"></a>

## Claude Desktop 专项联动

当 Claude 正在走专项线路、你从规则保护切到全局保护（或整机保护暂未就绪）时，联动后的 [Claude Desktop Protection](https://github.com/makelifeasier/claude-desktop-protection/releases/latest) 会自动关停中继并断开原连接；等整机恢复就绪，专项会重新检查本地规则、原 Cage 进程和出口，全部通过后才允许重新连接。手动停止中继会取消等待，联动不会自动启动 Claude 或 Firefox。

<details>
<summary>如何配置 Claude Desktop 联动（3 步）</summary>

1. **分开安装。** [下载 Claude Desktop Protection](https://github.com/makelifeasier/claude-desktop-protection/releases/latest)（仅需 Claude 保护也可以单独使用）。专项管理 Claude 桌面版、辅助进程和可选的专用 Firefox，请按[安装指南](https://github.com/makelifeasier/claude-desktop-protection/blob/v1.0.8/docs/setup.md)准备 Claude Desktop MSIX、ClaudeCage、专用 Mihomo 和 Node.js，配置线路及预期出口。
2. **从 Kill Switch 打开专项。** 在「防护选项」勾选「显示 Claude 入口及按需诊断（需单独安装）」，回到「保护」点「Claude 专项保护」（未安装时可前往下载）。打开「诊断 → 拦截与保护记录 → Claude」可查看整机阻断、专项中继、联动和出口核验快照。*（仅打开或刷新时通过本机只读接口读取，无法判断单次请求去向，不会启动中继、启用联动或写入复制报告。）*
3. **让专项跟随整机状态。** 确认 Kill Switch 的规则或全局保护已就绪后，在专项的「配置线路 → 持续校验」勾选「启用与 Clash Kill Switch 的联动」，保存并启用专项，等出口核验通过再启动应用（两个开关默认均关闭）。

整机规则始终有效，请勿让「应用保护」重复接管相同程序或端口。若全局保护阻止 Cage 直接出站，可按[线路配置](https://github.com/makelifeasier/claude-desktop-protection/blob/v1.0.8/docs/setup.md)选择现有上游隧道网卡；默认 Hysteria2 首跳需要支持 UDP 的上游。联动不会自动换节点或增加直连例外。详见[联动条件与恢复行为](https://github.com/makelifeasier/claude-desktop-protection/blob/v1.0.8/docs/runtime.md#联动接口)。

</details>

## 保护真正生效了吗？

- **代理不支持 UDP（v2.0.0 实测）：** 测试线路仅支持 TCP 时，v2.0.0 配套核心拒绝了 1 次 UDP 请求，同一线路上的 HTTPS 请求仍返回 `200`。*（本地拒绝计数反映核心决策，远端是否收包仍需接收端记录。）*
- **专项线路中断（v2.0.0 实测）：** 在独立公网测试链上停止接受新上游连接后，Claude Desktop Protection 中继约 **3.27 秒**进入隔离，关闭旧连接并拒绝新连接；恢复上游后约 **6.30 秒**重新核验通过，
