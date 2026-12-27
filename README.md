# Clash Kill Switch SuperPower

**English** · [简体中文](README.zh-CN.md) · [Website](https://makelifeasier.github.io/Clash-Kill-Switch-SuperPower/) · [Quick start](#quick-start) · [mklfesr@outlook.com](mailto:mklfesr@outlook.com) · [Guestbook](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/discussions/1)

**Clash Kill Switch SuperPower** is an open-source leak protection tool for Clash Verge Rev on Windows 11. You choose which sites can connect directly and which apps must use a proxy.

Your browser follows your usual routing rules while your work apps use the proxy you picked. If it drops, SuperPower blocks those apps from reconnecting directly at the Windows network layer.

**[Download v2.0.1 for Windows 11 x64](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/releases/download/v2.0.1/Clash-Kill-Switch-v2.0.1-win-x64-Setup.exe)** · [Release notes and source](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/releases/tag/v2.0.1) · [Setup and recovery](installer/Recovery.md)

Free and open source under [GPLv3](LICENSE). Download the unsigned Windows installer from this project when v2.0.1 ships.

## Keep your routing rules. Block unintended direct connections.

- **Protect the whole PC.** Switch between Rule and Global modes. SuperPower pauses traffic until the proxy, TUN and Windows filters are ready. Turn on Always-on to keep the PC offline across reboots until protection is ready.
- **Protect individual apps.** Check an app’s exit IP against two sites or run the app under a dedicated account.
- **Control WebRTC, DNS and UDP.** Choose how to restrict WebRTC and system DNS. If a video call uses a proxy that can’t carry UDP, the updated core blocks that request before it can fall back to a direct connection.
- **Find out why a connection failed.** Can’t open a page or join a call? Open Diagnostics → Blocks and Protection History for recent blocks and troubleshooting tips.

**Use Claude Desktop?** [Claude Desktop Protection](#claude-desktop) runs independently. Link it to disconnect the relay if PC protection drops and check the route again when it returns. You can also check its status from the tray.

**SuperPower is one of the strongest open-source tools for Clash leak protection, both in what it covers and how it blocks unintended connections during outages.** [Compare 12 alternatives](#compare-12-tools) · [See failure tests](#what-happens-when-something-breaks)

## Optional dedicated account isolation

Select one Win32 executable in Application Protection, enable service hosting and strict verification on both sites, and open the dedicated account settings. Supply the SID of a separate local standard user and an independently verified SHA-256. The account's other programs lose direct network access. The selected path is also restricted for other users.

Run MihomoAppGuard.exe --launch-isolated under that account. Configure the app to use its dedicated local proxy. The service holds a read lock during authorization. Exit all related processes before disabling. Keep shared accounts, system services and the independent Claude desktop protection separate. The virtual network module is a separate source component and is never automatically enabled.

## Is this the right tool?

| Your priority | Consider | Trade-off |
| --- | --- | --- |
| Keep using Clash Verge Rev and switch between split routing and Global | **Clash Kill Switch** can follow both modes and stay offline between verified sessions | Rule needs the companion core. Switching closes old proxy connections and may interrupt remote access |
| Check the country or IP of your Clash exit when engaging protection | [clash-egress-guard](https://github.com/tweetyluckless/clash-egress-guard) checks the exit and tests a service stop | Our whole-PC modes do not verify the exit of each connection. Strict checks for selected apps require a dedicated proxy |
| Write Windows firewall rules or inspect connections by app | [simplewall](https://github.com/henrypp/simplewall) offers a WFP rule editor. [Portmaster](https://safing.io/) provides connection monitoring and app rules | Our diagnostics focus on protection state changes and keep a limited history |
| Use a VPN service with its own kill switch | [Mullvad VPN](https://mullvad.net/en/help/using-mullvad-vpn-app) offers a built-in kill switch and optional Lockdown mode | Clash Kill Switch supplies no VPN servers or subscriptions |

[Compare 12 implementations](#compare-12-tools)

## One-click updates

- **First upgrade.** From v1.8.0 or earlier, download and run Setup once. Close sensitive apps first. Follow Setup’s prompts to stop mode protection or put Always-on in standby. Verify protection again after upgrading.
- **Future upgrades.** Choose **Check for Updates** in the tray or Diagnostics and confirm. The app verifies the signed update manifest and installer, preserves settings and reopens the tray. You can see progress or cancel the download.
- **Protection takes priority.** The updater never turns it off. A verified download can wait in memory for up to 30 minutes. Choose **Install update** when ready. Setup attempts to restore the previous version if a file lock interrupts replacement.
- **Separate updates.** Automatic core maintenance covers Clash Verge compatibility. Claude Desktop Protection has its own installer and update cycle. [Changelog](CHANGELOG.md)

**Fixes in v2.0.1**　Minimizing to the tray no longer leaves a white bar on the desktop. After an app upgrade, the tray can update a verified older companion core even if Clash Verge Rev stays on 2.6.0. This requires both automatic core maintenance and permission for cross-version updates. The tray waits until protection is idle and keeps your settings. Replacing the core briefly interrupts connectivity and restarts Clash Verge Rev. Re-enable protection and verify its status before reopening sensitive apps.

## What happens when something breaks?

Testing of the same v2.0.1 installer on two machines over public IPv4 and IPv6, the 72-hour run and full RC acceptance are still incomplete.

### v2.0.0 component tests

- **Unsupported UDP.** With a TCP-only upstream, the v2.0.0 companion core recorded one UDP refusal while an HTTPS request through the same upstream returned 200. The local counter records the core’s decision. Confirming delivery requires a receiver log.
- **Upstream outage.** On a separate public test route, the Claude Desktop Protection relay isolated traffic about 3.27 seconds after we blocked new upstream connections. The old connection closed and a new one was refused. About 6.30 seconds after we restored the route, verification passed and HTTPS returned 200 again.

We used a separately running companion core, the unmodified Claude Desktop Protection v1.1.0 relay and temporary test ports, without signing in to Claude. Timings are from one run. In a separate test we interrupted the status reader. After it recovered, the relay restarted and passed verification.

### Earlier Windows 11 results

[Read the v1.9.0 report](docs/acceptance/v1.9.0.md) for cross-version upgrades, rollback with a locked file, public IPv4 and IPv6 controls, reboot standby and limitations.

A short interval remains between requesting protection and confirming the first block. **Wait for protection to become ready before starting a sensitive app.**

## Quick start

Use your own proxy. In Rule mode, sites that match DIRECT can see your direct IP. To use a fixed upstream, choose Global and keep upstream IP pinning and packet filtering on.

1. **Open Clash Verge Rev.** Check that your proxy works and turn on TUN. Choose Rule for split routing or select a fixed proxy for Global.
2. **Install Clash Kill Switch.** [Download Setup](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/releases/download/v2.0.1/Clash-Kill-Switch-v2.0.1-win-x64-Setup.exe), double-click it, approve the administrator prompt and keep the default folder.
3. **Turn on protection in the tray.** Protection starts off. On the Protection tab, choose Rule or Global to match Verge. Wait until it’s active before opening sensitive apps.

The app matches supported cores automatically. It may ask to restart Verge the first time. Turn on Always-on separately for protection across reboots.

<details>
<summary>Advanced · Verify the installer (SHA-256)</summary>

The Windows installer is unsigned. To check your download, open PowerShell in the download folder and run this command.

```powershell
Get-FileHash .\Clash-Kill-Switch-v2.0.1-win-x64-Setup.exe -Algorithm SHA256
```

Compare the result with the same filename in the [checksum list](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/releases/download/v2.0.1/SHA256SUMS.txt). If the values differ, do not run Setup.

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
2. **Show the launcher in Kill Switch.** Select **Options → Show Claude shortcut and diagnostics (separate app)**. On the Protection tab, click **Claude Protection** to open the panel or get the download link. Open **Diagnostics → Blocks and Protection History → Claude** for a local snapshot of system holds, the relay, linking and exit checks. Only opening or refreshing this report reads the companion status. The snapshot cannot attribute individual requests. It stays out of copied reports and never starts a relay or enables linking.
3. **Enable the readiness check in the companion.** Wait for Rule or Global protection to be ready. In the companion’s route wizard, open **持续校验** and check **启用与 Clash Kill Switch 的联动**. Save, enable protection and wait for exit verification before starting the app. Both switches default to off.

Whole-PC rules stay in force. Avoid managing the same app or port twice. If Global blocks Cage’s direct first hop, follow the [tunnel setup instructions](https://github.com/makelifeasier/claude-desktop-protection/blob/v1.0.8/docs/setup.md). The default Hysteria2 first hop needs a UDP-capable upstream. Linking never changes your proxy or grants a direct exception. [Readiness and recovery details](https://github.com/makelifeasier/claude-desktop-protection/blob/v1.0.8/docs/runtime.md#联动接口)

## Operating details

### Local diagnosis and safe recovery

In Diagnostics, select **Local Diagnosis** for a read-only report of mode protection, always-on, core, TUN, upstream policy, app scope, DNS, IPv6 routes and browser management records. Pause sensitive traffic when a required check is unknown. A route cannot establish public connectivity. Check effective browser policies separately. **Copy Diagnostics** refreshes the local report and adds the tray snapshot, omitting proxy names, addresses, credentials and raw errors. WFP validation and the public probe remain separate actions.

If the tray is unavailable, run `.\Clash-Kill-Switch.ps1 -Diagnose` in ordinary Windows PowerShell from this build. Add `-Json` for structured output. The command reads the app service only. It looks in the default installation directory when the local service executable is absent. Custom client status may be unknown.

**Safe TUN Recovery** requires TUN to be configured on, an unconfirmed Windows route, verified mode protection and a managed core. After confirmation it blocks external traffic first, may restart Clash Verge, and rechecks proxy selection, mode, adapter and protection. Failed verification can leave traffic blocked. To release a protection layer, stop sensitive traffic first and confirm its separate switch. Direct traffic may expose your real IP. Always-on, app protection and other software can still limit connectivity.

**Language.** Setup and the tray default to English on non-Chinese Windows installations. To switch manually, open **Appearance** (界面设置), select **English** under **Display language** (界面语言), then **Save appearance** (保存界面设置). The change takes effect on the next launch. There is no need to interrupt a protection session.

**TUN recovery in v2.0.1.** If Verge still requests TUN but the adapter or route remains unavailable, the tray can try to restore it under a traffic block. This requires an active, verified Rule or Global session with a compatible managed core. Global also requires a pinned upstream and packet filtering. Verge may restart during recovery. The tray checks the original mode, proxy selection and filters before lifting the block. It leaves a deliberately disabled TUN alone and limits automatic attempts to one per incident with a five-minute cooldown.

### Keep the right core after a client update

**Options → Auto-maintain core** is off by default. With permission, the tray can restore a previously enabled managed core when protection is idle. It checks the signed catalog, client version and original and replacement file hashes. An unknown build, a failed check or a manual restore leaves the current core in place. Existing same-build permission requires a second opt-in for upgrades. [Update policy](SIGNING.md#companion-core-updates) · [Changelog](CHANGELOG.md)

### Protect a particular app

Quit the app and its background processes first. In **App Protection**, select the executable or package, configure the dedicated proxy, listener and allowed first hop, then apply. Select helpers outside the package separately. Existing connections can transmit during setup. Wait for readiness before launching the app. Optional system DNS protection affects the entire PC.

| Exit check | When the observer is contacted | What happens on a mismatch |
| --- | --- | --- |
| On demand (default) | With a configured URL, on explicit verification or safe launch | No automatic isolation. Safe launch still requires a match. |
| Scheduled | First check after about 20 seconds, then every 300 seconds by default | Records the result and keeps the current rules. |
| Strict | Targets one check per second while access is granted and one every two seconds while isolated | Attempts to revoke temporary access and stop the proxy. Recovery needs two consecutive matches. |

Strict mode also checks the proxy process and first hop. Configure a trusted HTTPS observer and at least one expected exit IP. It sees the proxy exit and the request time. Active access expires three seconds from the start of the last successful round. Strict mode also requires an HTTPS source-IP echo on the actual business host. Enter the business URL for older policies, including those with a generic second observer. Access stays blocked until configured. Both hosts must report the same expected IP within one shared three-second budget. Each configured host receives checks at the stated rate. Traffic may pass before a change is detected and isolation completes. An upstream can still send both checks through A while routing other requests through B. Only the upstream can enforce the same final exit across destinations. After a service restart, verification begins again. If isolation fails or the state is unknown, close the app and inspect the rules. [Strict mode details](service/README.md#optional-strict-exit-protection) · [Tests](tests/service/StrictExitTests.cs)

Global and Rule protection do not require public IP probes. Without a confirmed core interlock, a Global session normally checks TUN about every three seconds and the controller every third cycle. Disabling pinning also disables IPv4 packet blocking and can allow direct connections. Global restricts public IPv6 over physical adapters and direct LAN DNS on TCP/UDP port 53. An IPv6-only upstream may be unreachable.

**UDP in Rule mode.** If a rule selects an outbound that lacks UDP support, the Mihomo v1.19.35 companion core bundled with this release rejects the UDP traffic without trying any later rule, including `DIRECT`. Explicit `DIRECT` matches and UDP-capable proxies work as before. Older builds need a core update for this behavior.

### Always-on and recovery

Use **Always-on** locally with upstream IP pinning and packet blocking enabled and direct LAN access disabled. Version 2.0.1 can enable Always-on with an existing verified Rule or Global session. Disabling the mode enters offline standby. Verify the selected mode again after a reboot. DNS or address assignment can be limited while offline.

**Automatic switching.** With the matching bundled core and TUN, changing between Rule and Global in Clash Verge Rev 2.6.0 also changes protection. The core requests a block first. The tray checks the saved mode, live mode, selected proxy and Windows filters before releasing traffic. Keep a fixed proxy selected in GLOBAL. The initial core upgrade restarts Verge once. Changing modes closes old connections without restarting Verge.

Global pins the upstream. Rule lets the verified Mihomo core route traffic. DIRECT destinations can see the direct address. Both always-on modes block physical IPv6. The Rule lease ends with the service and the Global lease ends with the tray session. A new network adapter may need a fresh handoff.

### Diagnosing blocked connections

Open **Diagnostics → Block History** and refresh after reproducing the issue. Start with the cause and timestamp, then compare the local program, protocol and remote port if supplied by Windows. The report reads up to 1,024 Windows network events from the last 15 minutes and only attributes drops to identifiable product filters. Missing permissions, disabled collection, retired filters and scan limits can leave gaps. A request may produce several events or none.

The new bundled core separately reports the UDP fallback refusal count and latest time since startup. Settings show potential browser, DNS and app restrictions. Browser policies can prevent traffic before it reaches the network. History shows up to 24 mode changes and 24 strict grant revocation triggers in memory, reset on the respective process restart.

Reports are read on demand. They do not change audit settings or write a browsing log. **Copy redacted report** excludes program names, paths, event ports, sites, IPs and nodes.

Close sensitive apps before restoring ordinary connectivity. Use the tray to disable the relevant protection. If the tray is unavailable, the **Release Resident Strict Protection** Start menu shortcut, when installed, removes the always-on block. This can immediately allow direct traffic. Other filters may still apply. [Detailed recovery instructions](installer/Recovery.md)

## Compare 12 tools

The table compares protection across the PC, apps and browsers, including how each tool handles outages, switching and recovery. Our entry covers v2.0.1. The other 12 entries reflect public documentation reviewed on December 16, 2026.

| Project | Scope | Approach |
| --- | --- | --- |
| **Clash Kill Switch SuperPower** | Windows 11 · Clash Verge Rev | Always-on in Rule and Global, blocking before mode changes and refusal of unsupported UDP. Optional dedicated-account isolation, two-site exit checks, WebRTC and DNS controls. Checks cover only what those two sites see. |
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

After publication, compare the [v2.0.1 tag](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/tree/v2.0.1) and [source archive](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/releases/download/v2.0.1/mihomo-kill-switch-windows-v2.0.1-source.zip) with your installer build record. See the [release notes](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/releases/tag/v2.0.1).

Build from a clean Windows x64 checkout with Windows PowerShell 5.1, .NET Framework 4.x and the x64 .NET SDK 10.0.301 (runtime 10.0.9) in Program Files. Only builders need the SDK. Build the [managed core](core/MIHOMO-NOTICE.md) first, or supply a verified directory containing `verge-mihomo.exe` and `managed-core.sha256`.

```powershell
.\tests\Verify-Offline.ps1 -OutputDirectory "$PWD\build\offline" -ManagedCoreDirectory C:\build\managed-core
```

The offline checks build `payload-check.zip` and `setup-check.exe` and write `verify-offline.json`. They do not install the service or modify WFP. Official builds are free. Third parties may redistribute under [GPLv3](LICENSE). [Report an issue](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/issues) without posting private configuration or subscription URLs.

## Questions and feedback

[Leave a message](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/discussions/1) in English or Chinese, [ask a setup question](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/discussions/categories/q-a) or [report a bug](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/issues). Posts are public. Please keep subscription links, tokens, IP addresses and raw logs out of posts and screenshots.
