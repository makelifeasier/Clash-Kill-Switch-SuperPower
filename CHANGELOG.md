# Clash Kill Switch SuperPower

[Releases](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/releases) · [English setup](installer/Recovery.md) · [简体中文](README.zh-CN.md)

## v2.0.1

最小化到托盘后，桌面不再残留白条。升级程序后，即使 Clash Verge Rev 仍为 2.6.0，托盘也能在防护空闲时自动更新已核验的旧版配套联锁核心。仅限已同时授权自动维护和跨版本更新的用户，无需重新设置。换核会短暂断网并重启 Clash Verge Rev。请自行恢复保护，确认就绪后再打开敏感应用。

Minimizing to the tray no longer leaves a white bar on the desktop. After an app upgrade, the tray can update a verified older companion core even if Clash Verge Rev stays on 2.6.0. This requires both automatic core maintenance and permission for cross-version updates. The tray waits until protection is idle and keeps your settings. Replacing the core briefly interrupts connectivity and restarts Clash Verge Rev. Re-enable protection and verify its status before reopening sensitive apps.

## v2.0.0

v2.0.0 支持用独立账户隔离应用。遇到不支持 UDP 的代理，新版核心会拦住这条请求，防止它转为直连。想知道连接为什么被拦，打开托盘里的「拦截与保护记录」就能查看。 [故障实测](README.zh-CN.md#保护真正生效了吗)

In v2.0.0, you can isolate an app under its own account. If a proxy can’t handle UDP, the updated core blocks the request before it can fall back to a direct connection. Open Blocks and Protection History in the tray to see why a connection was blocked. [Failure tests](README.md#what-happens-when-something-breaks)

**Windows 11 x64 · Clash Verge Rev**　整机保护可保留规则分流，也可锁定全局代理上游。切换模式时先阻断流量，复核节点和 TUN 后再恢复。请自备代理线路。

- **减少意外直连。** 新版 Mihomo v1.19.35 配套核心在规则命中的代理或代理组不支持 UDP 时拒绝该流量，避免继续匹配后面的 DIRECT。明确命中的 DIRECT 仍会直连。
- **查看阻断原因。** 打开「诊断 → 拦截与保护记录」，按需查看近 15 分钟可归因的 Windows 过滤事件、UDP 防回落计数和严格出口撤权原因。记录可能不完整。
- **隔离指定应用。** 可选专用普通账户隔离会限制整个账户联网。只有指定路径和账户通过主程序 SHA-256 与严格核验后才能连接专用代理。跨账户阻断仅适合有本地恢复手段的专用虚拟机，会中断系统 DNS 和远程管理。独立宿主 Hyper-V 模块尚未验证真实来宾流量。
- **独立使用 Claude Desktop Protection。** 在「防护选项」显示入口即可按需只读查看专项状态。联动须在专项单独开启，整机未就绪时专项断开中继，恢复后重新核验。

**升级前**请退出敏感应用。v1.8.0 及更早版本需手动运行安装器一次，后续版本可在托盘检查更新。升级后确认新版配套核心和保护均已就绪。普通应用无需回显地址。严格模式须配置不同域名的主站和业务 HTTPS 来源 IP 回显，两站连续两轮均符合预期才临时放行。缺少业务地址时保持隔离。核验无法覆盖其他目标或两轮之间的出口变化。整机保护不增加公网轮询。

**Windows 11 x64 · Clash Verge Rev**　Keep split routing in Rule or pin the upstream in Global. During a mode change, protection pauses traffic until it verifies the node and TUN. Bring your own proxy.

- **Prevent accidental direct UDP.** With the updated Mihomo v1.19.35 companion core, Rule rejects UDP when the matched proxy or group lacks UDP support. Traffic cannot fall through to a later DIRECT rule. Explicit DIRECT matches still connect directly.
- **Find out why traffic stopped.** Open Diagnostics → Block History for attributable Windows filtering events from the last 15 minutes, UDP fallback counts and strict access revocations. Some blocks leave no matching event.
- **Isolate selected apps.** Optional dedicated account isolation restricts the entire standard account. Only the selected path and account can reach the dedicated proxy after executable SHA-256 and strict checks pass. Cross-account blocking disrupts system DNS and remote administration. Use it only in a dedicated VM with local console recovery. The separate host Hyper-V module remains unverified with live guest traffic.
- **Keep Claude Desktop Protection independent.** Enable its shortcut in Options to read status on demand. Enable linking separately in the companion to drop the relay when PC protection loses readiness and repeat verification after recovery.

**Before upgrading**, close sensitive apps. Run Setup once on v1.8.0 or earlier. Later versions can check for updates in the tray. Confirm the updated companion core and protection are ready before reopening apps. Basic app protection needs no echo URL. Strict mode requires a primary observer and an HTTPS IP echo on a different business domain. Both must report the expected IP twice in succession for temporary access. A missing business URL keeps the app isolated. Checks cannot cover other destinations or changes between probes. Whole-PC protection adds no public polling.

## v1.10.0

普通应用保护无需填写业务回显地址。启用可选的严格出口保护后，需要主观测站和业务域名下的 HTTPS 来源 IP 回显。两站须不同域名，连续两轮返回相同的预期 IP 才临时放行。旧配置须补填业务地址，否则保持隔离。核验只覆盖这两条请求，无法保证其他目标或两次核验之间的出口。整机保护不增加公网轮询。

停用时会取消尚未完成的核验连接。安装器在停服超时后保留恢复旧服务的责任，回退前检查服务归属和保护状态。此版还优化了全局模式的 TCP 下载和严格模式空闲时的资源使用。

Basic app protection needs no business URL. Optional strict protection requires a primary observer and an HTTPS IP echo on the business domain. Both hosts must be distinct and report the same expected IP twice in succession. Existing policies stay blocked until you supply the business URL. The checks only cover those requests. Other traffic may take a different route, and exits can change between checks. Whole-PC protection adds no public polling.

Disabling protection cancels pending verification connections. If a service stop times out during an upgrade, Setup retains the restart request and checks service ownership and protection before recovery. This version also optimizes Global TCP downloads and idle resource use in strict mode.

## v1.9.0

**[下载正式版](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/releases/tag/v1.9.0) · [Download for Windows 11 x64](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/releases/download/v1.9.0/Clash-Kill-Switch-v1.9.0-win-x64-Setup.exe)** · [SHA-256](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/releases/download/v1.9.0/SHA256SUMS.txt) · [中文验收报告](docs/acceptance/v1.9.0.zh-CN.md) · [Test report](docs/acceptance/v1.9.0.md)

### 一键更新

- **从 v1.8.0 及更早版本升级**　请先下载并运行一次安装器，保留原设置。升级结束后复核防护状态。
- **以后升级**　在托盘或「诊断」点击「检查更新」。确认后自动下载并核对项目签名清单、GitHub 附件、文件大小和 SHA-256，安装完成后重新打开托盘。下载可取消。
- **保护占用时暂缓安装**　不会替你关闭防护。已验证的下载最多在内存中保留 30 分钟，稍后可点「安装更新」。
- **失败恢复**　如果文件占用中断替换，安装器会尝试恢复原版和服务，并在验证成功后重开托盘。关闭占用程序后再检查更新。如果提示恢复不完整，请保留备份并使用原版本修复。
- **独立组件**　配套核心自动维护、Clash Verge Rev 和 Claude Desktop Protection 的更新各自独立。Windows 安装器尚无 Authenticode 签名。

### One-click updates

Run Setup once if upgrading from v1.8.0 or earlier. For future upgrades, choose **Check for Updates** in the tray or **Check Updates** in Diagnostics. After confirmation, the updater verifies the project signature, GitHub asset and downloaded bytes before installation. It keeps settings and reopens the tray. Active protection can defer installation for up to 30 minutes without being switched off. If file replacement fails, Setup attempts to restore the previous installation. Check protection after any upgrade or recovery.

## v1.8.0

**[下载正式版](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/releases/tag/v1.8.0) · [Download for Windows 11 x64](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/releases/download/v1.8.0/Clash-Kill-Switch-v1.8.0-win-x64-Setup.exe)** · [SHA-256](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/releases/download/v1.8.0/SHA256SUMS.txt) · [中文验收报告](docs/acceptance/v1.8.0.zh-CN.md) · [Test report](docs/acceptance/v1.8.0.md)

### 从 v1.5.4 升级

- 规则保护现在可以开启常驻严格保护。适配核心后，常驻策略可随规则和全局切换。重启或失去控制时可以断网待命。规则仍允许命中 DIRECT 的流量直连。
- 已核验的规则或全局会话可在意外失去 TUN 时尝试恢复和复核。主动关闭 TUN 时不会自动重开。切换可能断开已有连接，恢复可能重启 Verge。
- 「防护选项」新增 [浏览器隐私和 IPv6 策略](PRIVACY.md)，可分别选择 WebRTC、QUIC、浏览器 DoH、DNS 预取等限制。增加保护历史和托盘启动检查。
- 安装器识别升级和同版修复。托盘新增「修复或卸载」。支持文件占用后重试、恢复原核心和卸载时清理本程序管理的设置。更新检查在后台进行。
- 新增自动验收与形式模型。31 个阶段、21 个浏览器样本通过。重启待命期间尝试发送 45,116 次，接收端未观察到外发 IP 包。首次开启到确认阻断之间仍有未采样区间。

**升级提示**　安装器尚未签名。先退出敏感应用并核对校验值，按[安装指南](installer/使用与应急恢复.md)升级，等待目标保护就绪。若卸载提示被挡，请按 Alt+Tab。[Claude Desktop Protection](https://github.com/makelifeasier/claude-desktop-protection/releases/latest) 仍独立安装和维护。

### Changes since v1.5.4

- Always-on now supports Rule and follows protected Rule and Global changes with the matching core. Rule continues to honor DIRECT. Reboot or loss of control can leave the PC offline.
- Verified sessions can attempt TUN recovery when Verge still requests a tunnel. An intentional shutdown is respected. Recovery may restart Verge. Mode switches close existing proxy connections.
- Choose [browser privacy and IPv6 options](PRIVACY.md#english), including controls for WebRTC, QUIC, browser DoH and DNS prefetch. Review recent protection history and tray startup checks.
- Setup recognizes upgrades and same-version repairs. The tray opens repair or removal. Retry after file locks, restore the original core and undo managed settings during removal. Update checks run in the background.
- New automated tests and formal models. 31 stages and 21 browser samples passed. The reboot standby test recorded 45,116 attempts with zero outbound IP packets. The first few milliseconds of activation remain unsampled.

**Before upgrading**, close sensitive apps, verify the unsigned installer and follow the [setup guide](installer/Recovery.md). Wait for confirmed protection. Use Alt+Tab if the restore prompt is hidden. Claude Desktop Protection remains separate.

## v1.5.4

**Faster Rule and Global switching.** During a switch, Clash Kill Switch keeps the original core file open for reading. It reopens the path on each check and reuses a SHA-256 result only if the file identity still matches. Otherwise it computes the full hash again. A read-only firewall inspection can run alongside status checks. The three stability checks, spaced at least 700 ms apart, still run before traffic resumes.

Switching still briefly blocks traffic and closes existing proxy connections. The selected proxy stays in place and Verge, its service and the core keep running. [Windows 11 timings and limitations](README.md#windows-11-test-results)

- **规则与全局保护免重启切换提速。** 每次切换期间只读持有原核心文件。每次检查都会重新打开路径，仅在确认仍为同一文件时复用本次切换内的 SHA-256 结果。无法确认时重新计算完整哈希。
- **保留放行前的核验。** 只读防火墙巡检可与状态检查并行，仍连续核验三次，相邻检查的开始时间至少间隔 700 毫秒。切换时保留原节点，客户端、服务和核心持续运行。网络仍会短暂中断，已有代理连接会关闭。[实机计时与限制](README.zh-CN.md#保护真正生效了吗)

## v1.5.3

**Switch between Rule and Global without restarting Clash Verge Rev.** Both directions use the Verge tray menu. Choose a fixed proxy for GLOBAL and save your work first. The client, service and core stay running. Existing Mihomo connections close, so remote sessions may need to reconnect. Replacing or restoring the core still restarts Verge.

Clash Kill Switch blocks traffic before changing modes. It checks that the original processes and proxy selections are unchanged, existing connections have closed, and the saved mode, active mode, TUN and Windows filters agree. If the menu cannot be verified or a check fails during the handoff, traffic stays blocked. Check the tray icon and close open menus before retrying.

- **规则与全局双向切换免重启。** 两个方向都使用 Clash Verge Rev 托盘菜单，客户端、服务和核心保持运行。请先为 GLOBAL 选择固定节点并保存工作。旧代理连接会关闭，远程会话可能需要重连。更换或恢复核心仍会重启 Verge。
- **切换前阻断，接管确认后放行。** 核对原进程和节点、旧连接关闭情况、保存模式与运行模式、TUN 及防火墙规则。无法核验托盘菜单或接管检查失败时保持阻断。请确认托盘图标可用，收起已打开的菜单后重试。

## v1.5.2

**Faster switching between Rule and Global.** The tray reuses its worker after a successful return to Rule. It checks for saved settings and service readiness sooner and displays the verified mode immediately. Core identity, TUN, firewall and stability checks still run before traffic resumes. Save your work first. Clash Verge Rev may restart and interrupt remote access.

The Protection tab highlights the switch button, shows the target mode during a handoff and clears stale upstream details. The installer, tray, Start menu and service now display Clash Kill Switch. The existing install path and service identifiers stay in place.

- **双向切换提速。** 切回规则保护后复用后台线程，减少等候配置保存和服务就绪的时间。接管成功后立即显示已核验的模式。保留临时阻断、核心身份、TUN、防火墙及连续稳定性检查。切换可能重启 Clash Verge Rev 并中断远程连接，请先保存编辑。
- **界面微调。** 蓝色按钮标明可切换的模式，切换时显示目标，清除旧节点信息。规则保护就绪后显示分流说明。统一按钮高度与间距。
- **统一显示名称。** 安装器、托盘、开始菜单和服务统一显示 Clash Kill Switch，保留原安装路径与服务标识。内置配套核心与跨版本维护许可机制保持不变。

## v1.5.1

**Switch between Rule and Global from the Protection tab.** The app holds traffic, synchronizes Clash Verge Rev and verifies the saved mode, running core, TUN and firewall filters before releasing the hold. Save edits first. A client restart may interrupt remote access.

Both directions require the managed service core. Global also requires upstream pinning and packet blocking. Always-on remains incompatible with Rule. If a handoff cannot be confirmed, traffic stays blocked while you retry or switch back. Retrying Global rebuilds the rules for the current adapter and node.


- 首页「切换到全局保护」和「切换到规则保护」可双向切换。只需在 Kill Switch 确认一次，无需再手动更改 Clash Verge 模式。
- 修复全局保护和 Clash Verge 界面模式不一致的问题。先阻断联网，按需重启 Clash Verge，再核对保存配置、运行模式、TUN、核心身份及新防护，确认就绪才恢复。切换前请保存编辑，远程连接可能中断。
- 双向切换需使用已适配的服务核心。转到全局需要上游锁定和包层拦截。常驻严格保护与规则保护仍互斥。无法确认接管时保持阻断，支持重试或切回。重试全局会重建节点和网卡对应的拦截规则。

## v1.5.0

**Clash Verge Rev 2.6.0 and signed core updates.** The Windows x64 build bundles the stable service core for Mihomo v1.19.35. The approved 2.5.10 / v1.19.33 package is available on demand.

Auto-maintenance requires permission and runs only while protection is idle. Cross-version upgrades require a new opt-in. A signed catalog binds the client version to hashes for the original, download and managed core. Unmatched builds are left alone. A switch backs up the original, briefly blocks traffic, restarts Clash Verge Rev and attempts rollback if checks fail. Restoring the original manually also stops automatic replacement.

Keep the PC within reach. Verify readiness before reopening sensitive apps. Node choice, subscriptions and TUN settings remain under your control. Claude Desktop Protection installs separately. Verify the unsigned installer against the release checksum.


- 适配 Clash Verge Rev 2.6.0 的 Windows x64 稳定服务核心 Mihomo v1.19.35，安装包内置该组合。2.5.10 / v1.19.33 仍可按需下载。
- 选择「防护选项 → 自动维护配套核心」，可在客户端更新后为曾启用配套核心的安装自动适配。默认关闭。旧版用户点击「自动维护（仅同版）」后确认，才会允许跨版本维护。
- 新组合通过签名清单分发。必须匹配客户端版本和官方稳定核心的 SHA-256，并核对压缩包长度、压缩包和解压后文件的 SHA-256。找不到核准项或验证失败时保留当前核心。新版本可能需要等待适配。
- 切换前检查保护是否空闲。切换时临时阻断联网、备份原核心并重启 Clash Verge。若启动检查失败，会尝试回退。本地下载缓存损坏时仍可用匹配的备份恢复原核心。手动恢复后不会自动重装。
- 不替用户选择节点、修改订阅、开启 TUN 或切换代理模式。Claude Desktop Protection 仍独立安装和升级。

**升级提示**　请在电脑前操作，切换会短暂断网。现有防护生效时不会强制换核。等待托盘确认就绪再启动敏感应用。Windows 安装器尚未签名，请先核对 SHA-256。

[安装与应急恢复](installer/使用与应急恢复.md) · [更新机制与签名](core/UPDATES.md) · [历史版本](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/releases)
