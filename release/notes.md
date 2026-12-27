### Clash Kill Switch SuperPower @TAG@ · 按你的规则分流，拦住意外直连。

Clash Kill Switch SuperPower 是为 Clash Verge Rev 打造的 Windows 11 开源防泄漏工具。

**v2.0.1 修复**　最小化到托盘后，桌面不再残留白条。升级程序后，即使 Clash Verge Rev 仍为 2.6.0，托盘也能在防护空闲时自动更新已核验的旧版配套联锁核心。仅限已同时授权自动维护和跨版本更新的用户，无需重新设置。换核会短暂断网并重启 Clash Verge Rev。请自行恢复保护，确认就绪后再打开敏感应用。

v2.0.1 尚未使用同一安装包完成双机公网双栈测试、72 小时连续运行测试和完整 RC 验收。

v2.0.0 支持用独立账户隔离应用。遇到不支持 UDP 的代理，新版核心会拦住这条请求，防止它转为直连。想知道连接为什么被拦，打开托盘里的「拦截与保护记录」就能查看。

- **给应用一个专用账户。** 选定程序后，SuperPower 会核对账户、程序路径、SHA-256 和出口 IP。核验通过，程序才能连接专用代理。该账户下的其他程序也会受到联网限制。
- **代理不支持 UDP 时，拦住意外直连。** 规则选中的代理或代理组不支持 UDP，新版 Mihomo v1.19.35 配套核心就会拒绝这条请求。你明确指定的 DIRECT 规则照常生效。
- **查清连接为什么被拦。** 在「诊断 → 拦截与保护记录」里，可以查看近 15 分钟能匹配到的 Windows 拦截记录、UDP 拦截次数和严格模式暂停放行的原因。
- **按需保护浏览器和 DNS。** 你可以分别限制 WebRTC、浏览器 UDP 直连和系统 DNS。开启前先看看对通话、局域网和域名解析的影响。
- **与 Claude Desktop Protection 联动。** 打开「防护选项」中的 Claude 入口，就能查看状态。两款软件各自独立。在 Claude Desktop Protection 里开启联动后，整机保护中断时中继会断开，恢复后重新核验线路。

**虚拟机隔离**　跨账户阻断会中断系统 DNS 和远程管理，只在能从本地控制台恢复的专用虚拟机中开启。独立的 Hyper-V 宿主模块尚待验证真实来宾流量。

**论防护覆盖面和拦截能力，SuperPower 是最强的开源 Clash 防泄漏工具之一。** [与 12 款工具对比](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/blob/@TAG@/README.zh-CN.md#同类项目对比)

**代理掉线或不支持 UDP 时，会发生什么？**

测试线路只支持 TCP 时，v2.0.0 配套核心拒绝了 1 次 UDP 请求。同一线路上的 HTTPS 请求仍返回 200。

在独立公网测试链上，停止接受新的上游连接后，Claude Desktop Protection 中继约 3.27 秒进入隔离，旧连接关闭，新连接被拒绝。恢复上游后约 6.30 秒重新核验通过，HTTPS 再次返回 200。

独立测试链使用 v2.0.0 配套核心和 Claude Desktop Protection v1.1.0 原版中继，未登录 Claude。耗时为单次观测。UDP 数据来自本地核心计数，未取得远端收包日志。

**升级前**请退出敏感应用。v1.8.0 及更早版本需手动运行安装器一次，后续版本可在托盘检查更新。升级后确认新版配套核心和保护均已就绪。

**严格模式设置**　普通应用保护无需回显地址。开启严格模式时，请配置不同域名的主站和业务 HTTPS 来源 IP 回显，两站连续两轮均符合预期才临时放行。缺少业务地址时保持隔离。核验无法覆盖其他目标或两轮之间的出口变化。整机保护不增加公网轮询。

[Windows 11 x64 安装器](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/releases/download/@TAG@/@SETUP@) · 发布后可下载。v1.9.0 的公网双栈及重启待命结果仅适用于原测试包。

### Clash Kill Switch SuperPower @TAG@ · Keep your routing rules. Block unintended direct connections.

Clash Kill Switch SuperPower is an open-source leak protection tool for Clash Verge Rev on Windows 11.

**Fixes in v2.0.1**　Minimizing to the tray no longer leaves a white bar on the desktop. After an app upgrade, the tray can update a verified older companion core even if Clash Verge Rev stays on 2.6.0. This requires both automatic core maintenance and permission for cross-version updates. The tray waits until protection is idle and keeps your settings. Replacing the core briefly interrupts connectivity and restarts Clash Verge Rev. Re-enable protection and verify its status before reopening sensitive apps.

Testing of the same v2.0.1 installer on two machines over public IPv4 and IPv6, the 72-hour run and full RC acceptance are still incomplete.

In v2.0.0, you can isolate an app under its own account. If a proxy can’t handle UDP, the updated core blocks the request before it can fall back to a direct connection. Open Blocks and Protection History in the tray to see why a connection was blocked.

- **Give an app its own account.** SuperPower checks the account, executable path, SHA-256 and exit IP before letting the app reach its dedicated proxy. Network restrictions apply to the whole account.
- **Stop UDP fallback.** If a rule selects a proxy or group without UDP support, the updated Mihomo v1.19.35 companion core rejects the request. Explicit DIRECT rules still work as configured.
- **See why a connection stopped.** Open Diagnostics → Blocks and Protection History for matching Windows events from the last 15 minutes, UDP fallback counts and the reasons strict mode paused access.
- **Choose browser and DNS controls.** Restrict WebRTC, direct browser UDP and system DNS individually. Check how each setting affects calls, local network access and name resolution.
- **Link Claude Desktop Protection.** Turn on the Claude shortcut in Options to check its status. The two apps run independently. Enable linking in Claude Desktop Protection to disconnect the relay if PC protection drops and verify the route again when it returns.

**VM isolation**　Cross-account blocking interrupts system DNS and remote administration. Use it only in a dedicated VM with local console recovery. The separate Hyper-V host module still needs testing with live guest traffic.

**SuperPower is one of the strongest open-source tools for Clash leak protection, both in what it covers and how it blocks unintended connections during outages.** [Compare 12 alternatives](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/blob/@TAG@/README.md#compare-12-tools)

**What happens if a proxy drops or can’t handle UDP?**

With a TCP-only upstream, the v2.0.0 companion core recorded one UDP refusal while an HTTPS request through the same upstream returned 200.

On a separate public test route, the Claude Desktop Protection relay isolated traffic about 3.27 seconds after we blocked new upstream connections. The old connection closed and a new one was refused. About 6.30 seconds after we restored the route, verification passed and HTTPS returned 200 again.

We used the v2.0.0 companion core and the original Claude Desktop Protection v1.1.0 relay on a separate test route without signing in to Claude. Timings are from one run. The UDP result is a local counter observation. No remote packet log was available.

**Before upgrading**, close sensitive apps. Run Setup once on v1.8.0 or earlier. Later versions can check for updates in the tray. Confirm the updated companion core and protection are ready before reopening apps.

**Strict mode settings**　Basic app protection needs no echo URL. Strict mode requires a primary observer and an HTTPS IP echo on a different business domain. Both must report the expected IP twice in succession for temporary access. A missing business URL keeps the app isolated. Checks cannot cover other destinations or changes between probes. Whole-PC protection adds no public polling.

[Windows 11 x64 installer](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/releases/download/@TAG@/@SETUP@) · Available upon publication. The public dual-stack and reboot standby results for v1.9.0 apply only to that build.

**签名说明 · Signing**　Windows 安装器尚无 Authenticode 签名。程序更新使用项目签名清单。The installer lacks Authenticode signing. The project signs the update manifest. [签名政策 · Signing policy](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/blob/main/SIGNING.md)

<details>
<summary>高级说明 · Checksums and source archives</summary>

[SHA256SUMS.txt](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/releases/download/@TAG@/SHA256SUMS.txt) · [Project source](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/releases/download/@TAG@/@SOURCE@) · [Mihomo corresponding source](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/releases/download/@TAG@/@CORE_SOURCE@) · [Core catalog](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/releases/download/@TAG@/core-v1.json)

Installer SHA-256

`@SHA256@`

</details>
