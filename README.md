# Clash Kill Switch for Windows 11

**English** · [简体中文](README.zh-CN.md) · [Website](https://makelifeasier.github.io/Clash-Kill-Switch-SuperPower/) · [Quick start](#quick-start) · [Test report](docs/acceptance/v1.8.0.md) · [mklfesr@outlook.com](mailto:mklfesr@outlook.com) · [Guestbook](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/discussions/1)

**Protect the PC, verify individual app exits and control browser privacy from one Windows tray.** Keep split routing or use Global in Clash Verge Rev. Always-on works in both. During a switch, traffic stops until the original proxy, TUN and Windows Filtering Platform (WFP) rules are verified. Routine switches keep Verge and its core running.

Among the [12 tools we compared](#compare-12-tools), Clash Kill Switch offers an unusually broad set of controls for Windows 11 and Clash Verge Rev. It combines offline standby across reboots, TUN recovery, first-hop and exit checks for selected apps, and privacy settings for four browsers.

**Using Claude?** With [optional Claude Desktop Protection integration](#claude-desktop), the companion disconnects its relay if PC protection loses readiness. It rechecks the route before allowing reconnection. Either project also works on its own.

**[Download v1.8.0 for Windows 11 x64](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/releases/download/v1.8.0/Clash-Kill-Switch-v1.8.0-win-x64-Setup.exe)** · [Release notes and source](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/releases/tag/v1.8.0) · [Setup and recovery](installer/Recovery.md)

Official builds are free under [GPLv3](LICENSE). The Windows installer is unsigned. Download it from this project. Bring your own proxy. **Rule honors DIRECT**, so matching sites may see your direct IP. For a fixed upstream, use Global with upstream IP pinning and packet filtering enabled.

## Is this the right tool?

| Your priority | Consider | Trade-off |
| --- | --- | --- |
| Keep using Clash Verge Rev and switch between split routing and Global | **Clash Kill Switch** can follow both modes and stay offline between verified sessions | Rule needs the companion core. Switching closes old proxy connections and may interrupt remote access |
| Check the country or IP of your Clash exit when engaging protection | [clash-egress-guard](https://github.com/tweetyluckless/clash-egress-guard) checks the exit and tests a service stop | Our whole-PC modes do not verify the exit of each connection. Strict checks for selected apps require a dedicated proxy |
| Write Windows firewall rules or inspect connections by app | [simplewall](https://github.com/henrypp/simplewall) offers a WFP rule editor. [Portmaster](https://safing.io/) provides connection monitoring and app rules | Our diagnostics focus on protection state changes and keep a limited history |
| Use a VPN service with its own kill switch | [Mullvad VPN](https://mullvad.net/en/help/using-mullvad-vpn-app) offers a built-in kill switch and optional Lockdown mode | Clash Kill Switch supplies no VPN servers or subscriptions |

These are documented capabilities. There was no head-to-head benchmark. [Compare 12 implementations](#compare-12-tools)

## What changed since v1.5.4?

- **Always-on now works with Rule.** The previous stable version required Global for Always-on. With the matching core, protection can follow Rule and Global while keeping your proxy selection. A reboot or loss of control can leave the PC in offline standby. Restart-free mode switching already existed.
- **Recovery after a TUN failure.** If protection was ready and Verge still requests TUN, the tray can block traffic, try to restore TUN and verify the result. It respects an intentional shutdown. Recovery may restart Verge.
- **Separate browser and IPv6 controls.** Set WebRTC policy per browser and control QUIC, browser DoH and DNS prefetch independently. Review [IPv6 options and rollback](PRIVACY.md#english) before changing Windows settings.
- **Repair and retry removal.** Use **Repair or uninstall** in the tray. If files are busy, close the program holding them and retry. Restore the original core when prompted. [Changelog](CHANGELOG.md)

## What happens when something breaks?

### Windows 11 test results

[The v1.8.0 report](docs/acceptance/v1.8.0.md) covers 31 stages, 224 protocol checks and 21 browser samples. Across a reboot in offline standby, the independent receiver observed **zero outbound IP packets during 45,116 send attempts**. Communication worked again after standby. Two isolated VMs on one physical PC used live public IPv4 and IPv6 controls.

The first block was confirmed in 5.69 ms. No probe started a send during that short interval, so it remains unmeasured. **Wait for protection to become ready before starting a sensitive app.**

## Quick start

1. **Open Clash Verge Rev.** Check that your proxy works and turn on TUN. Choose Rule for split routing or select a fixed proxy for Global.
2. **Install Clash Kill Switch.** [Download Setup](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/releases/download/v1.8.0/Clash-Kill-Switch-v1.8.0-win-x64-Setup.exe), double-click it, approve the administrator prompt and keep the default folder.
3. **Turn on protection in the tray.** Protection starts off. On the Protection tab, choose Rule or Global to match Verge. Wait until it’s active before opening sensitive apps.

The app matches supported cores automatically. It may ask to restart Verge the first time. Turn on Always-on separately for protection across reboots.

<details>
<summary>Advanced · Verify the installer (SHA-256)</summary>

The Windows installer is unsigned. To check your download, open PowerShell in the download folder and run this command.

```powershell
Get-FileHash .\Clash-Kill-Switch-v1.8.0-win-x64-Setup.exe -Algorithm SHA256
```

Compare the result with the same filename in the [checksum list](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/releases/download/v1.8.0/SHA256SUMS.txt). If the values differ, do not run Setup.

</details>

<details>
<summary>Compatibility and recovery</summary>

The bundled core supports **Clash Verge Rev 2.6.0 / Mihomo v1.19.35**. If the PC stays offline, keep sensitive apps closed and check the proxy, TUN, companion core and Verge tray menu. During removal, use **Alt+Tab** if the restore prompt is behind another window. Releasing Always-on can immediately allow direct access. [Recovery](installer/Recovery.md) · [Signing policy](SIGNING.md)

</details>

<img src="docs/images/protection-en.png" width="540" alt="Protection tab with Rule, Global and Always-on controls">

*Preview with simulated status.* [Options](docs/images/options-en.png) · [Appearance](docs/images/appearance-en.png)

## Features and Claude Desktop Protection

| What to protect | What to use |
| --- | --- |
| Whole PC | Rule retains split routing. Global can pin the upstream. With optional Always-on, ending a session enters offline standby |
| A particular EXE or MSIX app | Set up a dedicated proxy and first hop in App Protection. Strict mode needs two matching exit checks to grant temporary access. The exit can change between checks |
| Chrome, Edge, Brave or Firefox | Choose browser policies under Options. WebRTC restrictions can affect calls and meetings |
| Claude Desktop, its helpers and a dedicated Firefox | Install [Claude Desktop Protection](https://github.com/makelifeasier/claude-desktop-protection/releases/latest) separately. Each tool works on its own and has its own settings and updates |

### Claude Desktop

**What happens during a switch?** If you switch from Rule to Global and the companion detects that PC protection is temporarily unavailable, it shuts down its relay and drops existing relay connections. Once protection is ready, it rechecks local rules, the original Cage process and the route. Connections can resume after verification. Manually stopping the relay cancels the wait. The integration never opens Claude or Firefox automatically.

1. **Install separately.** [Claude Desktop Protection](https://github.com/makelifeasier/claude-desktop-protection/releases/latest) handles Claude Desktop, helper processes and an optional dedicated Firefox. You can install it alone. Its [setup guide](https://github.com/makelifeasier/claude-desktop-protection/blob/v1.0.8/docs/setup.md) covers Claude Desktop MSIX, ClaudeCage, a dedicated Mihomo instance, Node.js and the expected exit.
2. **Show the launcher in Kill Switch.** Select **Options → Show Claude protection (separate app)**. On the Protection tab, click **Claude Protection** to open the panel or get the download link. This only shows a shortcut.
3. **Enable the readiness check in the companion.** Wait for Rule or Global protection to be ready. In the companion’s route wizard, open **持续校验** and check **启用与 Clash Kill Switch 的联动**. Save, enable protection and wait for exit verification before starting the app. Both switches default to off.

Whole-PC rules stay in force. Avoid managing the same app or port twice. If Global blocks Cage’s direct first hop, follow the [tunnel setup instructions](https://github.com/makelifeasier/claude-desktop-protection/blob/v1.0.8/docs/setup.md). The default Hysteria2 first hop needs a UDP-capable upstream. Linking never changes your proxy or grants a direct exception. [Readiness and recovery details](https://github.com/makelifeasier/claude-desktop-protection/blob/v1.0.8/docs/runtime.md#联动接口)

## Operating details

**Language.** Setup and the tray default to English on non-Chinese Windows installations. To switch manually, open **Appearance** (界面设置), select **English** under **Display language** (界面语言), then **Save appearance** (保存界面设置). The change takes effect on the next launch. There is no need to interrupt a protection session.

**TUN recovery in v1.8.0.** If Verge still requests TUN but the adapter or route remains unavailable, the tray can try to restore it under a traffic block. This requires an active, verified Rule or Global session with a compatible managed core. Global also requires a pinned upstream and packet filtering. Verge may restart during recovery. The tray checks the original mode, proxy selection and filters before lifting the block. It leaves a deliberately disabled TUN alone and limits automatic attempts to one per incident with a five-minute cooldown.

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

Use **Always-on** locally with upstream IP pinning and packet blocking enabled and direct LAN access disabled. Version 1.8.0 can enable Always-on with an existing verified Rule or Global session. Disabling the mode enters offline standby. Verify the selected mode again after a reboot. DNS or address assignment can be limited while offline.

**Automatic switching.** With the matching bundled core and TUN, changing between Rule and Global in Clash Verge Rev 2.6.0 also changes protection. The core requests a block first. The tray checks the saved mode, live mode, selected proxy and Windows filters before releasing traffic. Keep a fixed proxy selected in GLOBAL. The initial core upgrade restarts Verge once. Changing modes closes old connections without restarting Verge.

Global pins the upstream. Rule lets the verified Mihomo core route traffic. DIRECT destinations can see the direct address. Both always-on modes block physical IPv6. The Rule lease ends with the service and the Global lease ends with the tray session. A new network adapter may need a fresh handoff. Check **Diagnostics → Protection History** for the most recent 24 service state changes. Entries stay in memory and exclude addresses, sites and proxy names.

Close sensitive apps before restoring ordinary connectivity. Use the tray to disable the relevant protection. If the tray is unavailable, the **Release Resident Strict Protection** Start menu shortcut, when installed, removes the always-on block. This can immediately allow direct traffic. Other filters may still apply. [Detailed recovery instructions](installer/Recovery.md)

## Compare 12 tools

Our row covers v1.8.0. The other rows link to the source snapshots reviewed on December 16, 2026. Platforms and defaults differ. Consult each project for features outside this table.

| Project | Scope | Approach |
| --- | --- | --- |
| **Clash Kill Switch** | Clash Verge Rev, whole PC and selected apps | Requests a block before protected configuration changes. Grants temporary app access after exit checks. Supports Always-on in Rule and Global. |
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

The [v1.8.0 tag](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/tree/v1.8.0) and [source archive](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/releases/download/v1.8.0/mihomo-kill-switch-windows-v1.8.0-source.zip) match the tested installer inputs. See the [release notes and documentation corrections](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/releases/tag/v1.8.0).

Use a clean checkout, Windows PowerShell 5.1 and the .NET Framework 4.x compiler. Build the [managed core](core/MIHOMO-NOTICE.md) first, or supply a verified directory containing `verge-mihomo.exe` and `managed-core.sha256`.

```powershell
.\tests\Verify-Offline.ps1 -OutputDirectory "$PWD\build\offline" -ManagedCoreDirectory C:\build\managed-core
```

The offline checks build `payload-check.zip` and `setup-check.exe` and write `verify-offline.json`. They do not install the service or modify WFP. Official builds are free. Third parties may redistribute under [GPLv3](LICENSE). [Report an issue](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/issues) without posting private configuration or subscription URLs.

## Questions and feedback

[Leave a message](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/discussions/1) in English or Chinese, [ask a setup question](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/discussions/categories/q-a) or [report a bug](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/issues). Posts are public. Please keep subscription links, tokens, IP addresses and raw logs out of posts and screenshots.
