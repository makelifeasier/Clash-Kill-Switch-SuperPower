### Clash Kill Switch SuperPower @TAG@ · 按你的规则分流，拦住意外直连。

Clash Kill Switch SuperPower 是一款专为 Windows 11 上的 Clash Verge Rev 打造的开源防泄漏工具。

v2.0.0 新增专用账户隔离、UDP 防回落和拦截原因报告。你可以更精确地控制哪些程序能联网，也能在连接失败时查明原因。

- **减少意外直连。** 新版 Mihomo v1.19.35 配套核心在规则命中的代理或代理组不支持 UDP 时拒绝该流量，避免继续匹配后面的 DIRECT。明确命中的 DIRECT 仍会直连。
- **按需防护浏览器和 DNS。** 可限制浏览器 WebRTC、直连 UDP 和系统 DNS，减少会议、网页与解析请求绕开代理的机会。严格选项可能影响通话、局域网访问和域名解析。选择前请查看影响范围。
- **查看阻断原因。** 打开「诊断 → 拦截与保护记录」，按需查看近 15 分钟可归因的 Windows 过滤事件、UDP 防回落计数和严格出口撤权原因。记录可能不完整。
- **隔离指定应用。** 可选专用普通账户隔离会限制整个账户联网。只有指定路径和账户通过主程序 SHA-256 与严格核验后才能连接专用代理。跨账户阻断仅适合有本地恢复手段的专用虚拟机，会中断系统 DNS 和远程管理。独立宿主 Hyper-V 模块尚未验证真实来宾流量。
- **独立使用 Claude Desktop Protection。** 在「防护选项」显示入口即可按需只读查看专项状态。联动须在专项单独开启，整机未就绪时专项断开中继，恢复后重新核验。

**综合防护覆盖面和故障阻断能力，SuperPower 是我们调研过的最强开源 Clash 防泄漏工具之一。** [与 12 款工具对比](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/blob/@TAG@/README.zh-CN.md#同类项目对比)

**组件实测**

测试线路只支持 TCP 时，v2.0.0 配套核心拒绝了 1 次 UDP 请求。同一线路上的 HTTPS 请求仍返回 200。

在独立公网测试链上，停止接受新的上游连接后，Claude Desktop Protection 中继约 3.27 秒进入隔离，旧连接关闭，新连接被拒绝。恢复上游后约 6.30 秒重新核验通过，HTTPS 再次返回 200。

独立测试链使用 v2.0.0 配套核心和 Claude Desktop Protection v1.1.0 原版中继，未登录 Claude。耗时为单次观测。UDP 数据来自本地核心计数，未取得远端收包日志。

**升级前**请退出敏感应用。v1.8.0 及更早版本需手动运行安装器一次，后续版本可在托盘检查更新。升级后确认新版配套核心和保护均已就绪。普通应用无需回显地址。严格模式须配置不同域名的主站和业务 HTTPS 来源 IP 回显，两站连续两轮均符合预期才临时放行。缺少业务地址时保持隔离。核验无法覆盖其他目标或两轮之间的出口变化。整机保护不增加公网轮询。

[Windows 11 x64 安装器](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/releases/download/@TAG@/@SETUP@) · 发布后可下载。v1.9.0 的公网双栈及重启待命结果仅适用于原测试包。

### Clash Kill Switch SuperPower @TAG@ · Keep your routing rules. Block unintended direct connections.

Clash Kill Switch SuperPower is an open-source leak protection tool for Clash Verge Rev on Windows 11.

Version 2.0.0 adds dedicated-account isolation, safeguards against direct UDP fallback and reports that explain blocked connections. You can control which programs get online and investigate failures from the tray.

- **Prevent accidental direct UDP.** With the updated Mihomo v1.19.35 companion core, Rule rejects UDP when the matched proxy or group lacks UDP support. Traffic cannot fall through to a later DIRECT rule. Explicit DIRECT matches still connect directly.
- **Find out why traffic stopped.** Open Diagnostics → Blocks and Protection History for attributable Windows filtering events from the last 15 minutes, UDP fallback counts and strict access revocations. Some blocks leave no matching event.
- **Isolate selected apps.** Optional dedicated account isolation restricts the entire standard account. Only the selected path and account can reach the dedicated proxy after executable SHA-256 and strict checks pass. Cross-account blocking disrupts system DNS and remote administration. Use it only in a dedicated VM with local console recovery. The separate host Hyper-V module remains unverified with live guest traffic.
- **Keep Claude Desktop Protection independent.** Enable its shortcut in Options to read status on demand. Enable linking separately in the companion to drop the relay when PC protection loses readiness and repeat verification after recovery.
- **Choose browser and DNS protection.** Optional controls restrict WebRTC, direct browser UDP and system DNS. Check the scope first. Calls, local access and name resolution can be affected.

**For breadth of coverage and blocking during failures, SuperPower is one of the strongest open-source leak protection tools for Clash that we reviewed.** [Compare 12 alternatives](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/blob/@TAG@/README.md#compare-12-tools)

**Component tests**

With a TCP-only upstream, the v2.0.0 companion core recorded one UDP refusal while an HTTPS request through the same upstream returned 200.

On a separate public test route, the Claude Desktop Protection relay isolated traffic about 3.27 seconds after we blocked new upstream connections. The old connection closed and a new one was refused. About 6.30 seconds after we restored the route, verification passed and HTTPS returned 200 again.

We used the v2.0.0 companion core and the original Claude Desktop Protection v1.1.0 relay on a separate test route without signing in to Claude. Timings are from one run. The UDP result is a local counter observation. No remote packet log was available.

**Before upgrading**, close sensitive apps. Run Setup once on v1.8.0 or earlier. Later versions can check for updates in the tray. Confirm the updated companion core and protection are ready before reopening apps. Basic app protection needs no echo URL. Strict mode requires a primary observer and an HTTPS IP echo on a different business domain. Both must report the expected IP twice in succession for temporary access. A missing business URL keeps the app isolated. Checks cannot cover other destinations or changes between probes. Whole-PC protection adds no public polling.

[Windows 11 x64 installer](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/releases/download/@TAG@/@SETUP@) · Available upon publication. The public dual-stack and reboot standby results for v1.9.0 apply only to that build.

**签名说明 · Signing**　Windows 安装器尚无 Authenticode 签名。程序更新使用项目签名清单。The installer lacks Authenticode signing. The project signs the update manifest. [签名政策 · Signing policy](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/blob/main/SIGNING.md)

<details>
<summary>高级说明 · Checksums and source archives</summary>

[SHA256SUMS.txt](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/releases/download/@TAG@/SHA256SUMS.txt) · [Project source](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/releases/download/@TAG@/@SOURCE@) · [Mihomo corresponding source](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/releases/download/@TAG@/@CORE_SOURCE@) · [Core catalog](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/releases/download/@TAG@/core-v1.json)

Installer SHA-256

`@SHA256@`

</details>
