# 隐私保护 · Privacy controls

适用于 v2.0.1。浏览器策略和应用出口核验分别配置。首次运行沿用原有网络防护，四个浏览器均为「关闭」。打开「防护选项」即可进入「浏览器隐私保护」或「IPv6 防护策略」。每项单独应用，关闭窗口不会撤销。修改前请结束通话和敏感传输。

## 浏览器

支持标准安装在 Program Files 或 Program Files (x86) 的 Chrome、Edge、Brave 和普通 Firefox。找不到安装时不写策略。不会打开用户资料目录，也不会操作独立 Claude 专用 Firefox。便携版、用户目录版和自定义安装路径不在本次支持范围。

| 浏览器 | 标准保护 | 严格保护 | 核对策略 |
| --- | --- | --- | --- |
| Chrome | 限制非代理 WebRTC UDP | 标准策略加应用 UDP 拦截 | `chrome://policy`，`WebRtcIPHandling` |
| Edge | 同上 | 同上 | `edge://policy`，`WebRtcLocalhostIpHandling` |
| Brave | 同上 | 同上 | `brave://policy`，`WebRtcIPHandling` |
| Firefox | 限制本地候选地址，要求 WebRTC 使用代理 | 关闭 `RTCPeerConnection` | `about:policies`，`Preferences` |

Chrome、Edge 和 Brave 使用计算机级策略，影响该品牌所有用户和配置文件，浏览器可能显示“由组织管理”。严格档另用 Windows 筛选平台阻止选中程序路径的新建 IPv4 和 IPv6 UDP 通信，会影响局域网、回环、QUIC 和网页通话。TCP 仍可能可用。并存多份安装时，以确认框中的程序路径为准。Firefox 只接管所选普通安装的策略文件。

1. 先在目标浏览器做一次对照。点击「复制本地检测链接」，两分钟内将链接粘贴到该浏览器，保持隐私窗口打开。
2. 选择保护等级并确认。完全退出目标浏览器，包括后台实例，重新打开并在上表的策略页核对有效值、有无冲突或错误。前三款应显示 `disable_non_proxied_udp`。
3. 重新生成检测链接并比较。检测页仅用本机回环测试点对点接口、ICE 候选类别和 STUN 请求。它不上传候选地址，不访问公网检测站点。检测到明文地址或 UDP 时先核对例外。无候选、只出现掩码或超时均不能证明没有公网泄露。Firefox 严格档应显示本页无法使用点对点连接。

## 可单独选择的限制

在「浏览器隐私保护」中按浏览器分别选择。WebRTC 可以保持关闭。三项限制均默认不勾选，应用后需要完全退出并重启浏览器。启用前请确认代理、系统 DNS 和实际工作网站的兼容性。

| 选项 | Chrome、Edge、Brave | 普通 Firefox | 影响 |
| --- | --- | --- | --- |
| 禁用 QUIC / HTTP/3 | `QuicAllowed=0` | `network.http.http3.enable=false` | 支持 TCP 的网站可回退。此项本身不拦截所有 UDP。 |
| 禁用浏览器安全 DNS | `DnsOverHttpsMode=off` | `DNSOverHTTPS` 关闭并锁定 | 浏览器可能交给系统解析，域名可能暴露给系统解析服务。网页或其他应用仍可自行发 HTTPS 请求。 |
| 禁用 DNS 预读取 | `NetworkPredictionOptions=2` | `network.dns.disablePrefetch=true` | 减少预测性解析，前三款还会影响预连接。实际访问网站仍需解析。 |

托盘默认仅对已接管并启用自动复查的浏览器约每五分钟检查一次版本、策略和应有的 UDP 规则。发现版本变化或配置不符时提醒，不联网、不自动重写。升级后请重开浏览器，在策略页和检测页验证后重新应用，记录已核对的版本。可取消「托盘自动复查版本和策略」再应用，改为手动复查。未完成的操作会继续提示恢复。

Firefox 完整安装包升级时可能删除安装目录内的 `distribution\policies.json`。此时浏览器策略可能已失效。升级后请先检查「浏览器隐私保护」。若提示文件缺失，完全退出 Firefox，核对原选项后点「应用到此浏览器」，再重开并检查 `about:policies` 和检测页。复查只提醒，恢复需要手动确认。缺失文件只在原安装目录内重建，已有文件、外部策略或未完成的写入会阻止重建。此操作不影响独立的 Claude 专用 Firefox。

已有外部策略时只接管不冲突的选项。Firefox 已有策略文件时保持原样。关闭 WebRTC 后，如仍勾选任一独立限制，该限制会继续生效。要恢复一个浏览器，请同时清除三项限制并将 WebRTC 设为「关闭」，再应用。

## IPv6

| 选择 | 适用范围 |
| --- | --- |
| 保持现有防护 | 全局保护维持原有物理 IPv6 限制，规则保护保留核心分流。 |
| 两种模式均阻止直连 | 规则保护额外限制物理 IPv6 出站，包括核心直连。保留 TUN 和回环。可能影响 IPv6 上游及局域网。退出模式保护后不单独生效。 |
| 关闭 Windows 外部 IPv6 | 包含上一档。确认后备份并设置系统 `DisabledComponents` 为 `0xFF`，重启 Windows 后生效。内部回环保留。关闭托盘或模式保护后仍生效，可能影响 VPN、远程连接和 Windows 组件。 |

[微软的 IPv6 说明](https://learn.microsoft.com/troubleshoot/windows-server/networking/configure-ipv6-in-windows)建议保留系统 IPv6。单纯限制直连可优先选择第二档。

## 恢复

把指定浏览器设为「关闭」，或把 IPv6 调回第一档后点击对应的应用按钮。也可点击「恢复全部隐私设置」。隐私窗口需关闭后才能升级或卸载。卸载确认后恢复由本工具管理的设置。静默卸载也会执行恢复。重开浏览器，涉及系统档时还需自行重启 Windows。

程序拒绝覆盖已有的相关浏览器策略和 Firefox 的 `distribution\policies.json`。用计算机注册表 `HKLM\SOFTWARE\ClashKillSwitch\Privacy` 保存接管记录和原始系统值，区分原值不存在和原值为零。外部改动会保留，必要时先恢复再检查。管理员将设置改成与工具完全相同的值时，无法区分来源。不要直接删除程序目录或接管记录。

## English

Browser policies and app exit checks are configured separately. In v2.0.1, open **Options → Browser privacy** or **IPv6 protection**. Defaults keep the existing mode rules and leave browsers alone. Each Apply button commits its own changes. Settings persist independently of the tray.

- Standard Chrome, Edge and Brave policies restrict non-proxied WebRTC UDP for all users. Strict also blocks new UDP traffic for the displayed executable path, including QUIC, local networks and loopback. TCP remains possible. Standard Firefox suppresses local candidates and requires a proxy. Strict disables peer connections. Calls and file transfers can fail. Only standard Program Files installations are targeted. Dedicated Claude Firefox is excluded.
- Compare a baseline with a fresh test after fully restarting the browser. Paste **Copy local test URL** into the selected browser within two minutes. Check the policy page listed above. The page tests loopback STUN and ICE locally. Absence of packets or literal candidates is inconclusive for public traffic.
- QUIC/HTTP/3, browser DNS over HTTPS and DNS prefetch limits are independent per browser, including with WebRTC protection off. They default to off. Restart the browser after applying. Disabling DoH can expose names to the system resolver. Prefetch limits can affect preconnections. Disabling QUIC does not block all UDP.
- While the tray is running, automatic review checks managed installations, policy and filters locally about every five minutes. It reports changes without overwriting them. After an update, check the policy page and behavior before reapplying. Uncheck automatic review to check manually. To stop managing one browser, turn WebRTC off, clear all three limits and apply.
- Default IPv6 keeps Global restrictions and Rule routing. The second option blocks direct physical IPv6 in both modes, keeping TUN and loopback. Advanced also sets Windows `DisabledComponents` to `0xFF` until restored. It requires a reboot and may break Windows components, remote access and IPv6-only routes.
- To restore IPv6, apply Default. To clear all managed settings, use **Restore all privacy settings**. Close the window before uninstalling. Uninstall restores managed changes. Existing browser policies are skipped. The original Windows value or its absence is recorded. Different external edits are retained. Restart browsers and reboot after system changes.

With the optional Claude shortcut and diagnostics enabled, opening or refreshing Blocks and Protection History queries the separately installed local status script. The companion may check its own loopback relay and the local Clash service. The tab shows a snapshot. No companion fields are copied into the shared report. This adds no public checks or background polling.
