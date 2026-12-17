# Clash Kill Switch · Block direct fallback and verify the exit IP

**English** · [简体中文](README.zh-CN.md)　|　[Website](https://makelifeasier.github.io/Clash-Kill-Switch-SuperPower/) · [Setup & recovery](#quick-start) · [Compare 12 tools](#compare-12-tools) · [Leave a message](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/discussions/1) · [mklfesr@outlook.com](mailto:mklfesr@outlook.com)

**Protect the whole Windows 11 PC or just the apps you choose.** Keep split routing in Clash Verge Rev and switch to Global without restarting. For selected apps, strict mode grants access to a dedicated proxy only after two consecutive exit IP checks match.

[**12 switches. Same proxy every time.**](#windows-11-test-results) On one Windows 11 PC, the client, service and Mihomo core stayed running throughout. Switching briefly blocks traffic and closes existing proxy connections.

[**Download for Windows x64 · v1.5.4**](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/releases/download/v1.5.4/Clash-Kill-Switch-v1.5.4-win-x64-Setup.exe)　[SHA-256](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/releases/download/v1.5.4/SHA256SUMS.txt) · [Release notes & source](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/releases/tag/v1.5.4) · [GPLv3](LICENSE)

The installer is unsigned. Verify its SHA-256 before running it. Protection is off on first launch.

- **Block before switching modes.** The managed Mihomo core waits for Windows Filtering Platform (WFP) filters to block traffic. A Rule ↔ Global switch only releases that block after the mode, TUN and firewall checks pass.
- **Block direct fallback if TUN drops.** Global protection can pin the upstream IP and block direct IPv4 traffic at the packet layer. It also restricts public IPv6 and direct DNS to the LAN on physical adapters.
- **Catch an exit change while the proxy is still up.** Restrict selected executables or MSIX packages to a dedicated proxy. Strict mode requires two consecutive exit IP matches. On the first mismatch or timeout, the service tries to revoke access and stop the old proxy.
- **Start Windows offline.** Optional Always-on protection survives tray exits and reboots. It works with Global and cannot run alongside Rule protection.

[Automatic core maintenance after Verge updates](#keep-the-right-core-after-a-client-update) is optional.

**Why check both the tunnel and the exit?** The exit IP can change while TUN stays up. [clash-egress-guard](https://github.com/tweetyluckless/clash-egress-guard/blob/cb4cdca848523623bfc5a85c5452cea87353ea2e/README.md) pins the exit in protected mode, and [IpLeash](https://github.com/hosseinnarimanirad/IpLeash/blob/a66e231875060bf9ab0615cab5d90ffbc99b91b9/README.md) bases app access on the public IP of the PC. Clash Kill Switch can block traffic before a route change and check the exit through the dedicated app proxy. [Compare 12 tools](#compare-12-tools)

<img src="docs/images/protection-en.png" width="540" alt="English Clash Kill Switch panel showing Rule protection, TUN status and the Switch to Global button">

*Clash Kill Switch v1.5.4 with a simulated Rule session. The blue button shows which mode you can switch to.* [Options](docs/images/options-en.png) · [Appearance](docs/images/appearance-en.png) · [中文界面](docs/images/protection-zh.png)

## What happens when something breaks?

| Event | What Clash Kill Switch does | What you need |
| --- | --- | --- |
| A tunnel drops | **Global** restricts direct traffic over physical adapters and pins the proxy to its selected upstream. | TUN, a fixed proxy, upstream IP pinning and packet blocking. A stock core can work here. |
| You switch between Rule and Global | The [managed core](core/Mihomo-v1.19.35-interlock.patch) asks for a network block before protected changes. Traffic resumes after the saved mode, running core, TUN and Windows Filtering Platform (WFP) filters agree. | Set GLOBAL to a fixed proxy. Clash Kill Switch uses the Verge 2.6.0 tray menu. The app, service and core stay running. Existing proxy connections close, so remote sessions may disconnect. |
| The proxy stays up but its exit changes | **Strict app protection** grants temporary access after two consecutive successful checks. On the first mismatch or timeout the service attempts to revoke access and stop the old proxy. | Selected apps, service hosting, a dedicated proxy, a TCP first hop and an expected IP. [See the implementation](service/AppGuard.Strict.cs). |
| Windows restarts before your proxy is ready | **Always-on** can keep the PC offline across sign-ins, tray exits and reboots. | Local access for recovery. This is optional and cannot be combined with Rule protection. |

### Windows 11 test results

On one Windows 11 PC with Clash Verge Rev 2.6.0, both v1.5.4 candidates switched modes faster on average than the installed v1.5.3 baseline. Each cell averages two switches, timed from queuing the confirmed action until the temporary block lifted. The timer excludes the confirmation dialog, screen drawing, independent follow-up checks and public HTTPS requests.

| Switch | v1.5.3 | First candidate | Final candidate | Reduction vs. v1.5.3 |
| --- | ---: | ---: | ---: | ---: |
| Rule → Global | 4.809 s | 3.890 s | 4.068 s | 15.4% |
| Global → Rule | 4.272 s | 3.377 s | 3.277 s | 23.3% |

The first candidate avoided repeated hashing of the same open core file. The final candidate also lets the firewall inspection run alongside status checks. The second change gave mixed results across directions. With only two samples each, the figures cannot predict performance on another PC.

All 12 switches preserved the proxy selection and kept the client, service and core running. All 28 IPv4 HTTPS requests succeeded on the first try. Existing proxy connections still close during the brief network block. These tests ran on physical hardware only and did not cover public IPv6, QUIC or continuous packet capture. [Test results and limitations](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/releases/tag/v1.5.4) · [Separate guest test plan](tests/guest/README.md)

## Quick start

Use Windows 11 x64 and Windows PowerShell 5.1. The bundled service core targets **Clash Verge Rev 2.6.0 with Mihomo v1.19.35**. The approved 2.5.10 / v1.19.33 combination is available on demand.

1. Download the [installer](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/releases/download/v1.5.4/Clash-Kill-Switch-v1.5.4-win-x64-Setup.exe) and [checksums](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/releases/download/v1.5.4/SHA256SUMS.txt). Compare the output below with the matching filename. Stop if the values differ. [Signing policy](SIGNING.md)

   ```powershell
   Get-FileHash .\Clash-Kill-Switch-v1.5.4-win-x64-Setup.exe -Algorithm SHA256
   ```

2. Install in a dedicated folder under Program Files. Save your work and close sensitive apps. Work at the PC, since core changes can disconnect a remote session.
3. For split routing, select **Rule** in Clash Verge Rev and enable TUN. Choose **Select Rule Protection** in the tray. Review the prompt before changing the core. Replacing the core backs up the original and restarts Clash Verge Rev.
4. Wait for **Rule protection active**. Set GLOBAL to a fixed proxy, keep upstream pinning and packet blocking enabled, then choose **Switch to Global**. Use **Switch to Rule** to return. Both actions use the Verge tray menu and briefly block traffic. Windows may briefly show hidden tray icons.
5. If the switch fails, leave the block in place. Close open menus, check the Verge tray icon, TUN, the managed core and your fixed proxy, then retry or return to the previous mode.

**Language.** Setup and the tray default to English on non-Chinese Windows installations. To switch manually, open **Appearance** (界面设置), select **English** under **Display language** (界面语言), then **Save appearance** (保存界面设置). The change takes effect on the next launch. There is no need to interrupt a protection session.

### Keep the right core after a client update

**Options → Auto-maintain core** is off by default. With permission, the tray can restore a previously enabled managed core when protection is idle. It checks the signed catalog, client version and original and replacement file hashes. An unknown build, a failed check or a manual restore leaves the current core in place. Existing same-build permission requires a second opt-in for upgrades. [Update policy](SIGNING.md#companion-core-updates) · [Changelog](CHANGELOG.md)

### Protect a particular app

Quit the app and its background processes first. In **App Protection**, select the executable or package, configure the dedicated proxy, listener and allowed first hop, then apply. Select helpers outside the package separately. Existing connections can transmit during setup. Wait for readiness before launching the app. Optional system DNS protection affects the entire PC.

| Exit check | When the observer is contacted | What happens on a mismatch |
| --- | --- | --- |
| On demand (default) | With a configured URL, on explicit verification or safe launch | No automatic isolation. Safe launch still requires a match. |
| Scheduled | First check after about 20 seconds, then every 300 seconds by default | Records the result and keeps the current rules. |
| Strict | Aims for one check every two seconds through the service-managed proxy | Attempts to revoke temporary access and stop the proxy. Recovery needs two consecutive matches. |

Strict mode also checks the proxy process and first hop. Configure a trusted HTTPS observer and at least one expected exit IP. It sees the proxy exit and the request time. A successful observation is valid for six seconds. The exit can change between probes and a probe only represents its own route. After a service restart, verification begins again. If isolation fails or the state is unknown, close the app and inspect the rules. [Strict mode details](service/README.md#optional-strict-exit-protection) · [Tests](tests/service/StrictExitTests.cs)

Global and Rule protection do not require public IP probes. Without a confirmed core interlock, a Global session normally checks TUN about every three seconds and the controller every third cycle. Disabling pinning also disables IPv4 packet blocking and can allow direct connections. Global restricts public IPv6 over physical adapters and direct LAN DNS on TCP/UDP port 53. An IPv6-only upstream may be unreachable.

### Always-on and recovery

Use **Always-on** locally with upstream IP pinning and packet blocking enabled and direct LAN access disabled. Leave Rule protection first. With Always-on enabled, closing the tray or disabling Global leaves the PC offline. Re-establish Global after a reboot. DNS or address assignment can be limited while offline.

Close sensitive apps before restoring ordinary connectivity. Use the tray to disable the relevant protection. If the tray is unavailable, the **Release Resident Strict Protection** Start menu shortcut, when installed, removes the always-on block. This can immediately allow direct traffic. Other filters may still apply. [Detailed recovery instructions](installer/Recovery.md)

### Claude Desktop

With the optional integration enabled, the relay drops active connections if protection is unavailable during a mode switch. It checks the route again before allowing new connections.

[Claude Desktop Protection](https://github.com/makelifeasier/claude-desktop-protection/releases/latest) is a separate download. Enable its optional shortcut under **Options**. Migrate any legacy domain filters, browser associations and app policies before using it. Clash Kill Switch does not install Firefox. [Migration notes](installer/Recovery.md#upgrading-from-older-versions)

<a name="同类项目对比"></a>

## Compare 12 tools

A tunnel check can tell you when TUN disappears. An exit-IP check can catch a different failure while TUN is still up. The table compares the documented behavior of **v1.5.4** with twelve projects as reviewed on December 16, 2026. Each project links to the reviewed source snapshot. Omitted features are unknown. The projects have different defaults and platforms, and these are not head-to-head performance results.

| Project | Scope | Approach |
| --- | --- | --- |
| **Clash Kill Switch** | Clash Verge Rev, whole PC and selected apps | Blocks before protected route changes. Switches modes without a restart. Strict mode requires two exit checks. Boot-time blocking and the separate Claude integration are optional. |
| [clash-egress-guard](https://github.com/tweetyluckless/clash-egress-guard/blob/cb4cdca848523623bfc5a85c5452cea87353ea2e/README.md) | Clash Verge Rev, whole PC | Pins the exit and rejects UDP in protected mode. Checks the exit when protection resumes and tests a service stop. |
| [daemon-killer](https://github.com/zhousiru/daemon-killer/blob/6257425febfbe8de2dfa21661b4d819e3d1208e7/README.md) | Clash TUN and physical adapters | Rules survive daemon exit. Windows exempts the core by path and allows DIRECT routing. |
| [ProxyGauge](https://github.com/ValenLan/ProxyGauge/blob/84e08fe3155a8c98b944eeda3a7eabedec049dac/README.md) | Per Windows user, including ARM64 | Cross-checks multiple IP sources, supports a second exit for diagnostics and retains persistent rules after the UI closes. |
| [Tunnel Guard](https://github.com/ed1ct7/tunnel-guard/blob/79e724572f7f90be9263ae3e0e82a3b40f9b1941/README.md) | v2rayN and Mihomo | Manages firewall rules and split routing with Rule and TUN. Can manually block groups of processes. |
| [mihomo-service](https://github.com/virtuezo/mihomo-service/blob/65d69589f8b60f910c5f8513c6582bafcfeede3b/README.md) | Whole-PC TUN as a Windows service | Persistent filters apply at startup. Can try alternate nodes in sequence. |
| [Antlane](https://github.com/lprensoft/antlane/blob/c0489afee51fc5037ecb42b1d64e952053474711/README.md) | Per-app proxying and child processes | Inherits policy across child processes and supports persistent WFP blocks and a WSL 2 proxy entry point. |
| [Routa](https://github.com/c0010c/Routa/blob/462a61201f57223a84be15c4058250aa3106c7cf/README.md) | Apps and processes | Starts TUN on demand. Persistent blocks survive service exit. [Temporary permissions expire with the session](https://github.com/c0010c/Routa/blob/462a61201f57223a84be15c4058250aa3106c7cf/src-tauri/procsvc/src/wfp.rs#L3-L8). |
| [Velo](https://github.com/DustScarbJ/Velo/blob/266c02181da31fe3f629ad9e5c2f0919ed29fd37/README.md) | Node selection by app and region | Filters by IP, region or ASN. Can [close selected apps](https://github.com/DustScarbJ/Velo/blob/266c02181da31fe3f629ad9e5c2f0919ed29fd37/src/controller.py#L496-L514) if all target nodes fail. |
| [ExitLock](https://github.com/liuyun-c/ExitLock/blob/37c8af928dd30bdcbb27fa8974a9e43a28b189be/README.md) | Whole PC and selected AI services | Can pause selected services when an unfamiliar exit needs confirmation. |
| [KwikProxy](https://github.com/kanabicks/KwikProxy/blob/af49d2639746f1d9f28f25c0a4bf7fe496ece067/README.md) | Windows client with bundled Mihomo | Uses dynamic WFP sessions. Filters disappear when the owning process exits. |
| [Claude VPN Guard](https://github.com/tianhuojeff/claude-vpn-guard/blob/860452a04bd9d14416d18094ef6883f7922d0e0b/README.md) | Claude-specific protection | Uses persistent rules and can check the exit country, switch nodes and close Claude on a fault. |
| [IpLeash](https://github.com/hosseinnarimanirad/IpLeash/blob/a66e231875060bf9ab0615cab5d90ffbc99b91b9/README.md) | App access based on the public IP of the PC | Blocks on a mismatch or a failed lookup. A separately proxied app may use another exit. |

If keeping Clash Verge Rev matters, the combination to look for here is a core that waits for a network block, short-lived app permissions tied to exit checks and optional boot-time filtering. Each has its own prerequisites. For workflows that depend on automatic child-process inheritance, check the application identity rules before choosing. [Identity and enforcement](service/README.md)

## Build and verify

Use a clean checkout, Windows PowerShell 5.1 and the .NET Framework 4.x compiler. Build the [managed core](core/MIHOMO-NOTICE.md) first, or supply a verified directory containing `verge-mihomo.exe` and `managed-core.sha256`.

```powershell
.\tests\Verify-Offline.ps1 -OutputDirectory "$PWD\build\offline" -ManagedCoreDirectory C:\build\managed-core
```

The offline checks build `payload-check.zip` and `setup-check.exe` and write `verify-offline.json`. They do not install the service or modify WFP. Official builds are free. Third parties may redistribute under [GPLv3](LICENSE).

## Questions and feedback

[Leave a message](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/discussions/1) in English or Chinese, [ask a setup question](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/discussions/categories/q-a) or [report a bug](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/issues). Posts are public. Please keep subscription links, tokens, IP addresses and raw logs out of posts and screenshots.
