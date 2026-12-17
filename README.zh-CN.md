# Clash Kill Switch｜Clash Verge Rev 全链路防护，支持 Claude 专项联动

[English](README.md) · **简体中文**　|　[中文官网](https://makelifeasier.github.io/mihomo-kill-switch-windows/zh/) · [安装与恢复](installer/使用与应急恢复.md) · [12 款同类工具对比](#同类项目对比) · [留言板](https://github.com/makelifeasier/mihomo-kill-switch-windows/discussions/1) · [mklfesr@outlook.com](mailto:mklfesr@outlook.com)

**切换模式前先断流，严格模式下应用联网前先验出口。** 保留 Clash Verge Rev 的规则分流，也能免重启切到全局保护。[同一台 Windows 11 电脑实测 12 次](#保护真正生效了吗)，每次都保留原节点，客户端、服务和内核均未重启。切换时会短暂断网并关闭已有代理连接。

**保护整台电脑，也能只管一个应用。** 使用 Claude 时，可联动独立安装的 [Claude Desktop Protection](https://github.com/makelifeasier/claude-desktop-protection)。切换期间保护未就绪，中继就断开并等待，重新核验通过才允许重连。

[**下载 Windows 11 x64 安装包 · v1.5.4**](https://github.com/makelifeasier/mihomo-kill-switch-windows/releases/download/v1.5.4/Clash-Kill-Switch-v1.5.4-win-x64-Setup.exe)　[SHA-256](https://github.com/makelifeasier/mihomo-kill-switch-windows/releases/download/v1.5.4/SHA256SUMS.txt) · [更新说明与源码](https://github.com/makelifeasier/mihomo-kill-switch-windows/releases/tag/v1.5.4) · [GPLv3](LICENSE)

首次启动默认关闭保护。安装器未签名，运行前请核对 SHA-256。

- **先断流，再改路由。** 规则与全局保护互切时，[配套 Mihomo 内核](core/Mihomo-v1.19.35-interlock.patch)会等服务确认 Windows 筛选平台（WFP）已阻断流量，再应用新模式。只有模式、TUN 和防火墙规则核验通过才恢复联网。
- **TUN 掉线，防止回落直连。** 全局保护可锁定代理上游 IP，在包层拦截绕过隧道的 IPv4 流量，并限制物理网卡的公网 IPv6 和局域网直连 DNS。
- **连续两次核验才放行。** 可为指定程序或 MSIX 包限定专用代理。开启[严格出口保护](service/AppGuard.Strict.cs)后，专用代理的出口 IP 须连续两次匹配。首次出口不符或超时，服务就尝试撤销许可并停止旧代理。
- **重启电脑，仍能断网待命。** 可选的[常驻严格保护](KillSwitch.cs)在 Windows 启动时就限制外网，退出托盘后仍生效。此模式与规则保护互斥。

Verge 升级后可[自动维护配套核心](#规则保护与自动维护配套核心)，需先授权。

**与同类工具有何不同？** [clash-egress-guard](https://github.com/tweetyluckless/clash-egress-guard/blob/cb4cdca848523623bfc5a85c5452cea87353ea2e/README.md) 在保护模式下固定出口并拒绝 UDP，[Claude VPN Guard](https://github.com/tianhuojeff/claude-vpn-guard/blob/860452a04bd9d14416d18094ef6883f7922d0e0b/README.md) 可在节点故障时为 Claude 切换线路。Clash Kill Switch 把规则分流、改路由前断流和按应用核验出口组合在一起。[查看 12 款工具对比](#同类项目对比)

<img src="docs/images/protection-zh.png" width="540" alt="Clash Kill Switch 中文界面，规则保护、TUN 与切换到全局保护按钮">

*Clash Kill Switch v1.5.4 界面预览，使用模拟状态。蓝色按钮标明可切换到的保护模式。* [防护选项](docs/images/options-zh.png) · [界面设置](docs/images/appearance-zh.png) · [English UI](docs/images/protection-en.png)

安装器和托盘默认跟随系统语言。托盘可在「界面设置 → 界面语言」选择简体中文或 English，保存后下次打开程序生效，无需中断当前保护。

## 保护真正生效了吗？

在同一台 Windows 11 实机上，使用 Clash Verge Rev 2.6.0 对比已安装的 v1.5.3 和两版 v1.5.4 候选代码。各方向每版测两次，表中为平均用时。从确认后托盘操作入队开始计时，到解除临时阻断为止。用户确认、界面绘制、放行后的独立复核和公网 HTTPS 请求均不计入。

| 切换方向 | v1.5.3 | 首轮候选 | 最终候选 | 最终候选较 v1.5.3 缩短 |
| --- | ---: | ---: | ---: | ---: |
| 规则 → 全局 | 4.809 秒 | 3.890 秒 | 4.068 秒 | 15.4% |
| 全局 → 规则 | 4.272 秒 | 3.377 秒 | 3.277 秒 | 23.3% |

首轮候选减少对同一核心文件的重复哈希计算，最终候选还允许防火墙巡检与状态检查并行。后一项改动在两个方向的结果有快有慢，样本不足以证明它能稳定提速。

12 次切换均保留原节点，客户端、服务和核心均未重启，28 次 IPv4 HTTPS 请求均首次成功。切换时仍会短暂断网并关闭已有代理连接。本轮只在实体电脑上测试，未覆盖公网 IPv6、QUIC 或持续抓包。[完整测试记录](https://github.com/makelifeasier/mihomo-kill-switch-windows/releases/tag/v1.5.4)

正式版 **v1.5.4** 面向 Windows 11 x64 和 Windows PowerShell 5.1。首次启动默认关闭保护。安装器尚无 Authenticode 签名，请先核对校验值。官方发布版永久免费，允许依照 GPLv3 收费再分发，第三方收费不代表官方。[签名政策](SIGNING.md) · [GPLv3](LICENSE) · [发行记录](https://github.com/makelifeasier/mihomo-kill-switch-windows/releases)

## 选择保护模式

| 你要防什么 | 选择哪种保护 | 使用条件 |
| --- | --- | --- |
| TUN 消失后流量回落到直连 | **全局保护**，锁定上游并启用包层拦截 | 固定节点可使用普通核心 |
| 日常分流时失去规则约束 | **规则保护**，在受控变更时联锁 | 兼容的原版核心可在开启时自动适配 |
| 指定应用走错出口 | **应用保护**，可开启严格出口核验 | 严格模式需要服务托管和专用代理 |
| 重启后 Clash 尚未启动 | **常驻严格保护**，整机断网待命 | 默认关闭，与规则保护互斥，需在本机操作 |

严格出口保护以每 2 秒核验一次为目标，成功记录有效 6 秒。每次核验只代表该次观测请求，不能保证每条连接都使用相同出口，也不能保证瞬时断流。请等到托盘显示“已就绪”再启动受保护应用。现有隔离测试未覆盖公网 IPv6 或公网 QUIC。

只需要 Claude 和专用 Firefox 的保护时，也可单独安装 [Claude Desktop Protection](https://github.com/makelifeasier/claude-desktop-protection)。

## 规则保护与自动维护配套核心

v1.5.4 内置 **Clash Verge Rev 2.6.0 / Mihomo v1.19.35** 的 Windows x64 稳定服务配套核心。首次适配这一组合无需下载。仍在使用 2.5.10 / v1.19.33 的用户可按需获取已核准的旧版配套包。[更新说明](CHANGELOG.md) · [核验与发布流程](core/UPDATES.md)

使用配套核心、开启 TUN 并启用一种保护后，点「切换到全局保护」或「切换到规则保护」。确认后会暂时断网，通过 Clash Verge Rev 2.6.0 的托盘菜单切换，并关闭旧代理连接。客户端、服务和核心保持运行，远程会话可能需要重新连接。请为 GLOBAL 选择固定节点。首次使用时 Windows 可能短暂展开隐藏图标。程序核对原进程、节点、保存模式、运行模式、TUN 和防火墙规则后才恢复联网。无法识别菜单时会保持阻断，请收起已打开的菜单、确认 Verge 托盘图标可用后重试。

切到全局需要开启上游 IP 锁定和包层拦截，并选择可用的代理节点。常驻严格保护期间禁用规则保护。切换中断时，先检查配套核心、TUN 和节点，按界面提示重试或切回原保护。未确认接管前保持阻断，请勿直接解除阻断。

1. 在 Clash Verge 中选择 Rule 并开启 TUN，再点首页「选择规则保护」。核心已就绪时直接复用。首次切换前会询问本次授权，也可从「防护选项」手动启用或恢复原核心。
2. 经常使用规则保护、能接受短时断网的用户可以在「防护选项」启用「自动维护配套核心」。默认关闭。旧版的授权只适用于同版恢复，升级后请点「自动维护（仅同版）」重新确认跨版本更新。关闭开关会保留当前核心。
3. 授权后，托盘发现 Clash Verge 更新替换了曾启用的配套核心，会在没有防护任务时检查适配。未来版本须匹配发布者签名清单中的客户端版本、原核心和配套文件校验值。获取失败或尚无匹配包时保留现有核心，等待兼容更新。手动恢复原版后不会后台重装。

需要换核时请在电脑前操作。程序先核验文件，再短暂阻断联网、备份原核心并重启 Clash Verge，远程连接可能中断。启动后复查核心身份、同步联锁、运行模式和 TUN。已有防护或未清理的规则会阻止自动切换。请等待现有任务结束，不必为更新解除防护。


切换本身失败会尝试回退。若从规则保护入口发起，回退后临时阻断仍会保留，可以重试，或先退出敏感应用再从托盘解除。若核心切换成功但服务未确认接管，也会保留阻断。仅更换核心时，程序会保留节点、订阅、TUN 和现有模式。主动切换保护模式时，程序会同步修改 Clash Verge 的模式。请在 Clash Verge 选择 Rule 并打开 TUN，以程序显示规则保护就绪为准。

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

目标每 2 秒发起一次出口检查，单次网络操作超时设为最多 3 秒。观测有效期为 6 秒。首次超时或不匹配时撤销临时许可并停止旧代理连接，过期后同样隔离。服务重启需重新核验。运行中出口可能在两次观测之间发生变化，周期检测不能承诺瞬时断流。观测 IP 匹配仅代表对应请求，不能证明每个应用、每条路径均使用该出口。详情见[服务说明](service/README.md)。

## 全局保护的本地检查

未确认核心同步联锁时，托盘会提示正在用定时检查核对状态。全局会话运行时，托盘约每 3 秒检查 TUN，每 3 轮核对本地控制器的模式及节点设置。切换或刷新期间可能推迟，无法保证立即发现变化。这里不定时查询公网出口 IP。

## Claude 专项保护联动

[下载 Claude Desktop Protection 最新正式版](https://github.com/makelifeasier/claude-desktop-protection/releases/latest)

「防护选项」里的 Claude 专项入口默认关闭。勾选后可从主页打开独立的 Claude Desktop Protection 面板。没有安装时可确认打开独立项目的 GitHub 下载页。配置、启用保护和打开 Claude 或专用 Firefox 均在专项面板操作。


程序不会分发、安装或卸载 Firefox。启用过旧的外链分派、Claude 域名拦截或应用策略时，请先按[迁移说明](installer/使用与应急恢复.md)处理，不能直接把旧有规则视为已经移交。

## 同类项目对比

选型时，先区分两种情况。隧道断开时，防火墙需要拦住意外直连。代理仍在运行但出口变化时，仅检查 TUN 是否在线无法发现差异。

下表对照 Clash Kill Switch v1.5.4 和 12 款相关工具。项目名链接到 2026 年 12 月 16 日核对的文档快照。只列有公开依据的能力，未列出不表示不支持。各项目的默认设置和适用平台不同，未做同环境泄漏率或响应时间排名。

| 项目 | 保护对象或工作方式 | 关键动作与取舍 |
| --- | --- | --- |
| **Clash Kill Switch** | Clash Verge Rev 整机与指定应用 | 配套核心先等断流确认再改路由。规则与全局免重启切换，严格模式连续两次核验出口才临时放行。可选开机断网和独立 Claude 工具联动。 |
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

在干净检出目录使用 Windows PowerShell 5.1、.NET Framework 4.x 编译器。配套核心可按 [core](core/MIHOMO-NOTICE.md) 的上游版本和构建脚本生成。使用已验证的核心时，指定同时包含 `verge-mihomo.exe` 和 `managed-core.sha256` 的目录。

```powershell
.\tests\Verify-Offline.ps1 -OutputDirectory "$PWD\build\offline" -ManagedCoreDirectory C:\build\managed-core
```

构建脚本按白名单生成 `payload-check.zip` 和 `setup-check.exe`，报告写入 `verify-offline.json`。离线检查不安装服务或写入 WFP。实际协议验收另见 [guest](tests/guest/README.md)。源代码与受管 Mihomo 核心遵循随附的 [GPL v3](LICENSE)，上游与依赖信息见 [MIHOMO-NOTICE.md](core/MIHOMO-NOTICE.md)。

## 留言与反馈

欢迎在[留言板](https://github.com/makelifeasier/mihomo-kill-switch-windows/discussions/1)用中文或英文分享体验、提建议。配置遇到困难可以[去问答区提问](https://github.com/makelifeasier/mihomo-kill-switch-windows/discussions/categories/q-a)，遇到故障可以[提交 Issue](https://github.com/makelifeasier/mihomo-kill-switch-windows/issues)。内容公开可见，请勿在正文或截图中泄露订阅链接、令牌、IP 地址或原始日志。
