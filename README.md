# Clash Kill Switch SuperPower

**English** · [简体中文](README.zh-CN.md) · [Website](https://makelifeasier.github.io/Clash-Kill-Switch-SuperPower/) · [Quick start](#quick-start) · [Compare 12 tools](#compare-12-tools) · [Guestbook](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/discussions/1) · [mklfesr@outlook.com](mailto:mklfesr@outlook.com)

**Windows 11 WFP leak protection for Clash Verge Rev.** Keep split routing for everyday browsing while locking sensitive apps to a verified proxy—and block unintended direct fallback at the Windows network layer when anything drops.

**[Download v2.0.1 (Windows 11 x64)](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/releases/download/v2.0.1/Clash-Kill-Switch-v2.0.1-win-x64-Setup.exe)** · [Release notes & source](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/releases/tag/v2.0.1) · [Setup & recovery](installer/Recovery.md)

Free and open source under [GPLv3](LICENSE). Protection starts **off** on first launch, backs up your original core before changes, and supports one-click recovery and uninstall. *(Unsigned Windows installer—[verify SHA-256](#quick-start) before running.)*

<p align="center">
  <img src="docs/images/protection-en.png" width="540" alt="Protection tab with Rule, Global and Always-on controls">
  <br>
  <em>Preview with simulated status · <a href="docs/images/options-en.png">Options</a> · <a href="docs/images/appearance-en.png">Appearance</a></em>
</p>

## Why Clash Kill Switch SuperPower?

- **Keep split routing—and stay protected across reboots.** Switch between **Rule** and **Global** modes without restarting Clash Verge Rev. SuperPower blocks traffic at the Windows Filtering Platform (WFP) layer until the proxy, TUN, and filters are verified. Optional **Always-on** now works with both Rule and Global to keep the PC offline across reboots until protection is ready.
- **Stop silent UDP, DNS, and WebRTC leaks.** Restrict WebRTC and system DNS directly from Options. In Rule mode, if an app or call hits a proxy that cannot carry UDP, the companion Mihomo core refuses the UDP packet instead of silently falling back to `DIRECT`.
- **Lock individual apps to a verified exit IP.** Bind specific EXE or MSIX apps to a dedicated proxy. Strict mode checks the exit IP against two sites and revokes temporary access on a mismatch—with optional dedicated local Windows account isolation.
- **Diagnose blocks and recover safely.** Can’t open a page or join a call? Open **Diagnostics → Blocks and Protection History** for recent WFP blocks, UDP refusals, and troubleshooting tips. Built-in **Safe TUN Recovery** can restore a dropped TUN adapter under a traffic block.
- **Safe one-click updates.** Check for updates right from the tray with signed manifest verification—updates never disable active protection and roll back automatically if replacement is interrupted.

> **Using Claude Desktop?** Link the standalone [Claude Desktop Protection](#claude-desktop) companion to shut down its relay automatically if PC protection drops, and re-verify the route before resuming.

**One of the most thorough open-source leak-protection setups for Clash on Windows 11.** [Compare 12 alternatives](#compare-12-tools) · [See failure tests](#what-happens-when-something-breaks)

## Quick start

> Use your own proxy. In **Rule** mode, sites matching `DIRECT` still see your direct IP. To pin a fixed upstream for the whole PC, use **Global** with upstream IP pinning and packet filtering enabled.

1. **Open Clash Verge Rev.** Confirm your proxy works and turn on **TUN**. Choose **Rule** for split routing or select a fixed proxy for **Global**.
2. **Install Clash Kill Switch SuperPower.** [Download v2.0.1 Setup](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/releases/download/v2.0.1/Clash-Kill-Switch-v2.0.1-win-x64-Setup.exe), run it, approve the administrator prompt, and keep the default folder.
3. **Enable protection in the tray.** Protection starts off. On the **Protection** tab, select **Rule** or **Global** to match Verge, and wait until status shows active before opening sensitive apps.

The app matches supported cores automatically (it may ask to restart Verge once on first setup). Turn on **Always-on** separately if you want offline protection across reboots.

<details>
<summary>Verify the unsigned installer (SHA-256)</summary>

Open PowerShell in your download folder and run:

```powershell
Get-FileHash .\Clash-Kill-Switch-v2.0.1-win-x64-Setup.exe -Algorithm SHA256
```

Compare the output with the matching filename in the [checksum list](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/releases/download/v2.0.1/SHA256SUMS.txt). If the values differ, do not run Setup.

</details>

<details>
<summary>Compatibility, recovery, and safe uninstall</summary>

- **Supported bundle:** Bundled companion core targets **Clash Verge Rev 2.6.0 / Mihomo v1.19.35**.
- **If the PC stays offline:** Keep sensitive apps closed and check your proxy, TUN, companion core, and Verge tray menu.
- **Uninstalling or releasing blocks:** During removal, press **Alt+Tab** if the restore prompt appears behind another window. If the tray is unavailable, use the **Release Resident Strict Protection** Start menu shortcut (when installed) to remove the Always-on block. Releasing Always-on can immediately allow direct access—close sensitive apps first.
- See [Setup and recovery](installer/Recovery.md) and [Signing policy](SIGNING.md).

</details>

## What can it protect?

| Target | Recommended mode |
| --- | --- |
| **Whole PC** | **Rule** retains split routing; **Global** pins the upstream. With optional **Always-on**, ending a session enters offline standby |
| **A specific EXE or MSIX app** | Configure a dedicated proxy and first hop in **App Protection**. Strict mode requires two matching exit checks to grant temporary access (the exit can still change between checks) |
| **Chrome, Edge, Brave, or Firefox** | Apply browser policies under **Options** (note: WebRTC restrictions can affect voice/video calls) |
| **Claude Desktop, helpers, & dedicated Firefox** | Install [Claude Desktop Protection](https://github.com/makelifeasier/claude-desktop-protection/releases/latest) separately and link it in the tray |

## Is this the right tool?

| Your priority | Consider | Trade-off |
| --- | --- | --- |
| Keep using Clash Verge Rev and switch between split routing and Global | **Clash Kill Switch SuperPower** follows both modes and can stay offline between verified sessions | Rule mode needs the companion core; switching closes existing proxy connections and may interrupt remote sessions |
| Check the country or IP of your Clash exit when engaging whole-PC protection | [clash-egress-guard](https://github.com/tweetyluckless/clash-egress-guard) checks the exit and tests a service stop | Our whole-PC modes do not verify the exit of each connection; strict exit checks require per-app protection with a dedicated proxy |
| Write custom Windows firewall rules or inspect connections per app | [simplewall](https://github.com/henrypp/simplewall) (WFP rule editor) or [Portmaster](https://safing.io/) (connection monitoring & app rules) | Our diagnostics focus on protection state changes and keep a bounded local history |
| Use a VPN service with its own built-in kill switch | [Mullvad VPN](https://mullvad.net/en/help/using-mullvad-vpn-app) offers a built-in kill switch and Lockdown mode | Clash Kill Switch SuperPower supplies no VPN servers or subscriptions |

## Compare 12 tools

The table compares protection across the PC, apps, and browsers—including outages, switching, and recovery. Our entry reflects **v2.0.1**; the other 12 entries reflect public documentation reviewed on December 16, 2026.

| Project | Scope | Approach |
| --- | --- | --- |
| **Clash Kill Switch SuperPower** | Windows 11 · Clash Verge Rev | Always-on in Rule and Global, blocking before mode changes, and refusal of unsupported UDP. Optional dedicated-account isolation, two-site exit checks, WebRTC and DNS controls. Checks cover only what those two sites see. |
| [clash-egress-guard](https://github.com/tweetyluckless/clash-egress-guard/blob/cb4cdca848523623bfc5a85c5452cea87353ea2e/README.md) | Clash Verge Rev, whole PC | Pins the exit and rejects UDP in protected mode. Checks the exit when protection resumes and tests a service stop. |
| [daemon-killer](https://github.com/zhousiru/daemon-killer/blob/6257425febfbe8de2dfa21661b4d819e3d1208e7/README.md) | Clash TUN and physical adapters | Rules survive daemon exit. Windows exempts the core by path and allows DIRECT routing. |
| [ProxyGauge](https://github.com/ValenLan/ProxyGauge/blob/84e08fe3155a8c98b944eeda3a7eabedec049dac/README.md) | Per Windows user, including ARM64 | Cross-checks multiple IP sources, supports a second exit for diagnostics, and retains persistent rules after the UI closes. |
| [Tunnel Guard](https://github.com/ed1ct7/tunnel-guard/blob/79e724572f7f90be9263ae3e0e82a3b40f9b1941/README.md) | v2rayN and Mihomo | Manages firewall rules and split routing with Rule and TUN. Can manually block groups of processes. |
| [mihomo-service](https://github.com/virtuezo/mihomo-service/blob/65d69589f8b60f910c5f8513c6582bafcfeede3b/README.md) | Whole-PC TUN as a Windows service | Persistent filters apply at startup. Can try alternate nodes in sequence. |
| [Antlane](https://github.com/lprensoft/antlane/blob/c0489afee51fc5037ecb42b1d64e952053474711/README.md) | Per-app proxying and child processes | Inherits policy across child processes and supports persistent WFP blocks and a WSL 2 proxy entry point. |
| [Routa](https://github.com/c0010c/Routa/blob/462a61201f57223a84be15c4058250aa3106c7cf/README.md) | Apps and processes | Starts TUN on demand. Persistent blocks survive service exit. [Temporary permissions expire with the session](https://github.com/c0010c/Routa/blob/462a61201f57223a84be15c4058250aa3106c7cf/src-tauri/procsvc/src/wfp.rs#L3-L8). |
| [Velo](https://github.com/DustScarbJ/Velo/blob/266c02181da31fe3f629ad9e5c2f0919ed29fd37/README.md) | Node selection by app and region | Filters by IP, region, or ASN. Can [close selected apps](https://github.com/DustScarbJ/Velo/blob/266c02181da31fe3f629ad9e5c2f0919ed29fd37/src/controller.py#L496-L514) if all target nodes fail. |
| [ExitLock](https://github.com/liuyun-c/ExitLock/blob/37c8af928dd30bdcbb27fa8974a9e43a28b189be/README.md) | Whole PC and selected AI services | Can pause selected services when an unfamiliar exit needs confirmation. |
| [KwikProxy](https://github.com/kanabicks/KwikProxy/blob/af49d2639746f1d9f28f25c0a4bf7fe496ece067/README.md) | Windows client with bundled Mihomo | Uses dynamic WFP sessions. Filters disappear when the owning process exits. |
| [Claude VPN Guard](https://github.com/tianhuojeff/claude-vpn-guard/blob/860452a04bd9d14416d18094ef6883f7922d0e0b/README.md) | Claude-specific protection | Uses persistent rules and can check the exit country, switch nodes, and close Claude on a fault. |
| [IpLeash](https://github.com/hosseinnarimanirad/IpLeash/blob/a66e231875060bf9ab0615cab5d90ffbc99b91b9/README.md) | App access based on the public IP of the PC | Blocks on a mismatch or a failed lookup. A separately proxied app may use another exit. |

If keeping Clash Verge Rev matters, the key combination here is a core that waits for a WFP network block before switching, short-lived app permissions tied to exit checks, and optional boot-time filtering. For workflows requiring automatic child-process inheritance, review [Identity and enforcement](service/README.md) before choosing.

## Claude Desktop

If you switch between Rule and Global—or PC protection becomes temporarily unavailable—the linked [Claude Desktop Protection](https://github.com/makelifeasier/claude-desktop-protection/releases/latest) companion shuts down its relay and drops existing relay connections. Once PC protection is ready, it rechecks local rules, the original Cage process, and the route before resuming. Manually stopping the relay cancels the wait, and the integration never launches Claude or Firefox automatically.

<details>
<summary>How to link Claude Desktop Protection (3 steps)</summary>

1. **Install separately.** [Claude Desktop Protection](https://github.com/makelifeasier/claude-desktop-protection/releases/latest) handles Claude Desktop, helper processes, and an optional dedicated Firefox. It runs independently with its own settings and updates. Its [setup guide](https://github.com/makelifeasier/claude-desktop-protection/blob/v1.0.8/docs/setup.md) covers Claude Desktop MSIX, ClaudeCage, a dedicated Mihomo instance, Node.js, and the expected exit.
2. **Show the launcher in Kill Switch.** Select **Options → Show Claude shortcut and diagnostics (separate app)**. On the **Protection** tab, click **Claude Protection** to open the panel or get the download link. Open **Diagnostics → Blocks and Protection History → Claude** for a local snapshot of system holds, the relay, linking, and exit checks. *(Only opening or refreshing this report reads the companion status; it cannot attribute individual requests, stays out of copied reports, and never starts a relay or enables linking.)*
3. **Enable the readiness check in the companion.** Wait for Rule or Global protection to be ready. In the companion’s route wizard, open **持续校验** and check **启用与 Clash Kill Switch 的联动**. Save, enable protection, and wait for exit verification before starting the app. Both switches default to off.

Whole-PC rules stay in force. Avoid managing the same app or port twice. If Global blocks Cage’s direct first hop, follow the [tunnel setup instructions](https://github.com/makelifeasier/claude-desktop-protection/blob/v1.0.8/docs/setup.md). The default Hysteria2 first hop requires a UDP-capable upstream. Linking never changes your proxy or grants a direct exception. See [Readiness and recovery details](https://github.com/makelifeasier/claude-desktop-protection/blob/v1.0.8/docs/runtime.md#联动接口).

</details>

## What happens when something breaks?

- **Unsupported UDP (v2.0.0 test):** With a TCP-only upstream, the v2.0.0 companion core recorded one UDP refusal while an HTTPS request through the same upstream returned `200`. *(The local counter records the core’s decision; confirming delivery requires a receiver log.)*
- **Upstream outage (v2.0.0 test):** On a separate public test route, the Claude Desktop Protection relay isolated traffic **~3.27 s** after new upstream connections were blocked (closing the old connection and refusing new ones). **~6.30 s** after restoring the route, verification passed and HTTPS returned `200` again.
- **Earlier Windows 11 acceptance results:** [Read the v1.9.0 report](docs/acceptance/v1.9.0.md) for cross-version upgrades, rollback with a locked file, public IPv4/IPv6 controls, reboot standby, and limitations.

> **Important:** A short interval remains between requesting protection and confirming the first block. **Always wait for protection to show ready before starting sensitive apps.**

<details>
<summary>Test methodology and current v2.0.1 verification scope</summary>

- Testing of the same v2.0.1 installer on two machines over public IPv4 and IPv6, the 72-hour run, and full RC acceptance are still incomplete.
- The v2.0.0 component timings above are from a single run using a separately running companion core, the unmodified Claude Desktop Protection v1.1.0 relay, and temporary test ports without signing in to Claude. In a separate test, interrupting the status reader caused the relay to restart and pass verification after recovery.

</details>

## Advanced & operating details

<details>
<summary>One-click updates &amp; fixes in v2.0.1</summary>

- **First upgrade:** From v1.8.0 or earlier, download and run Setup once. Close sensitive apps first, follow Setup’s prompts to stop mode protection or put Always-on in standby, and verify protection again after upgrading.
- **Future upgrades:** Choose **Check for Updates** in the tray or Diagnostics and confirm. The app verifies the signed update manifest and installer, preserves settings, and reopens the tray. You can view progress or cancel the download.
- **Protection takes priority:** The updater never disables protection. A verified download can wait in memory for up to 30 minutes until you choose **Install update**. Setup attempts to restore the previous version if a file lock interrupts replacement.
- **Separate updates:** Automatic core maintenance covers Clash Verge compatibility. Claude Desktop Protection has its own installer and update cycle. See [Changelog](CHANGELOG.md).

**Fixes in v2.0.1:**
Minimizing to the tray no longer leaves a white bar on the desktop. After an app upgrade, the tray can update a verified older companion core even if Clash Verge Rev stays on 2.6.0 (requires both automatic core maintenance and permission for cross-version updates). The tray waits until protection is idle and keeps your settings. Replacing the core briefly interrupts connectivity and restarts Clash Verge Rev—re-enable protection and verify its status before reopening sensitive apps.

</details>

<details>
<summary>Optional dedicated account isolation</summary>

Select one Win32 executable in **Application Protection**, enable service hosting and strict verification on both sites, and open the dedicated account settings. Supply the SID of a separate local standard user and an independently verified SHA-256. That account's other programs lose direct network access, and the selected path is restricted for other users.

Run `MihomoAppGuard.exe --launch-isolated` under that account and configure the app to use its dedicated local proxy. The service holds a read lock during authorization. Exit all related processes before disabling. Keep shared accounts, system services, and the independent Claude Desktop Protection separate. The virtual network module is a separate source component and is never automatically enabled.

</details>

<details>
<summary>Per-app protection, strict exit checks, &amp; UDP in Rule mode</summary>

Quit the target app and its background processes first. In **App Protection**, select the executable or package, configure the dedicated proxy, listener, and allowed first hop, then apply. Select helpers outside the package separately. Existing connections can transmit during setup—wait for readiness before launching the app. Optional system DNS protection affects the entire PC.

| Exit check | When the observer is contacted | What happens on a mismatch |
| --- | --- | --- |
| **On demand (default)** | With a configured URL, on explicit verification or safe launch | No automatic isolation. Safe launch still requires a match. |
| **Scheduled** | First check after ~20 s, then every 300 s by default | Records the result and keeps the current rules. |
| **Strict** | Targets 1 check/s while access is granted and 1 check every 2 s while isolated | Attempts to revoke temporary access and stop the proxy. Recovery needs two consecutive matches. |

Strict mode also checks the proxy process and first hop. Configure a trusted HTTPS observer and at least one expected exit IP (it sees the proxy exit and request time). Active access expires 3 seconds from the start of the last successful round. Strict mode also requires an HTTPS source-IP echo on the actual business host (enter the business URL for older policies, including those with a generic second observer; access stays blocked until configured). Both hosts must report the same expected IP within one shared 3-second budget. Traffic may pass before a change is detected and isolation completes. An upstream can still send both checks through A while routing other requests through B—only the upstream can enforce the same final exit across destinations. After a service restart, verification begins again. If isolation fails or the state is unknown, close the app and inspect the rules. See [Strict mode details](service/README.md#optional-strict-exit-protection) and [Tests](tests/service/StrictExitTests.cs).

Global and Rule protection do not require public IP probes. Without a confirmed core interlock, a Global session normally checks TUN about every 3 seconds and the controller every third cycle. Disabling pinning also disables IPv4 packet blocking and can allow direct connections. Global restricts public IPv6 over physical adapters and direct LAN DNS on TCP/UDP port 53 (an IPv6-only upstream may be unreachable).

**UDP in Rule mode:** If a rule selects an outbound that lacks UDP support, the bundled Mihomo v1.19.35 companion core rejects the UDP traffic without trying any later rule, including `DIRECT`. Explicit `DIRECT` matches and UDP-capable proxies work as before. Older builds need a core update for this behavior.

</details>

<details>
<summary>Always-on, automatic switching, &amp; Safe TUN Recovery</summary>

- **Always-on:** Use Always-on locally with upstream IP pinning and packet blocking enabled and direct LAN access disabled. Version 2.0.1 supports Always-on with an existing verified Rule or Global session. Disabling the mode enters offline standby; verify the selected mode again after a reboot. DNS or address assignment can be limited while offline. Both Always-on modes block physical IPv6. The Rule lease ends with the service and the Global lease ends with the tray session. A new network adapter may need a fresh handoff.
- **Automatic switching:** With the matching bundled core and TUN, switching between Rule and Global in Clash Verge Rev 2.6.0 updates protection automatically. The core requests a block first; the tray verifies saved mode, live mode, selected proxy, and Windows filters before releasing traffic. Keep a fixed proxy selected in `GLOBAL`. The initial core upgrade restarts Verge once; subsequent mode changes close old connections without restarting Verge.
- **Safe TUN Recovery (v2.0.1):** If Verge still requests TUN but the adapter or route remains unavailable, the tray can attempt to restore it under a traffic block. Requires an active, verified Rule or Global session with a compatible managed core (Global also requires a pinned upstream and packet filtering). Verge may restart during recovery; the tray rechecks the original mode, proxy selection, and filters before lifting the block. Failed verification can leave traffic blocked. It ignores a deliberately disabled TUN and limits automatic attempts to one per incident with a 5-minute cooldown.
- **Auto-maintain core:** **Options → Auto-maintain core** is off by default. With permission, the tray restores a previously enabled managed core when protection is idle, checking the signed catalog, client version, and original/replacement hashes. Unknown builds, failed checks, or manual restores leave the current core untouched. Existing same-build permission requires a second opt-in for upgrades. See [Update policy](SIGNING.md#companion-core-updates) · [Changelog](CHANGELOG.md).

</details>

<details>
<summary>Local diagnosis, block history, &amp; language switching</summary>

- **Local Diagnosis:** In Diagnostics, select **Local Diagnosis** for a read-only report of mode protection, always-on, core, TUN, upstream policy, app scope, DNS, IPv6 routes, and browser management records. Pause sensitive traffic when a required check is unknown. **Copy Diagnostics** refreshes the report and adds the tray snapshot while omitting proxy names, addresses, credentials, and raw errors. WFP validation and the public probe remain separate actions.
- **CLI diagnosis:** If the tray is unavailable, run `.\Clash-Kill-Switch.ps1 -Diagnose` in ordinary Windows PowerShell from this build (add `-Json` for structured output). It reads the app service only and looks in the default installation directory when the local service executable is absent.
- **Block History:** Open **Diagnostics → Block History** and refresh after reproducing the issue. Start with the cause and timestamp, then compare the local program, protocol, and remote port if supplied by Windows. The report reads up to 1,024 Windows network events from the last 15 minutes and only attributes drops to identifiable product filters. The bundled core separately reports the UDP fallback refusal count and latest time since startup. History retains up to 24 mode changes and 24 strict grant revocation triggers in memory (reset on process restart). Reports are read on demand without changing audit settings or writing browsing logs; **Copy redacted report** strips program names, paths, event ports, sites, IPs, and nodes.
- **Language:** Setup and the tray default to English on non-Chinese Windows installations. To switch manually, open **Appearance** (界面设置), select **English** under **Display language** (界面语言), and click **Save appearance** (保存界面设置). Takes effect on the next launch without interrupting protection.
- **Releasing protection:** Stop sensitive traffic first and disable each layer separately from the tray. If the tray is unavailable, use the **Release Resident Strict Protection** Start menu shortcut (when installed). See [Detailed recovery instructions](installer/Recovery.md).

</details>

<details>
<summary>Build and verify from source</summary>

After publication, compare the [v2.0.1 tag](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/tree/v2.0.1) and [source archive](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/releases/download/v2.0.1/mihomo-kill-switch-windows-v2.0.1-source.zip) with your installer build record (see [release notes](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/releases/tag/v2.0.1)).

Build from a clean Windows x64 checkout with Windows PowerShell 5.1, .NET Framework 4.x, and the x64 .NET SDK 10.0.301 (runtime 10.0.9) in Program Files (only builders need the SDK). Build the [managed core](core/MIHOMO-NOTICE.md) first, or supply a verified directory containing `verge-mihomo.exe` and `managed-core.sha256`:

```powershell
.\tests\Verify-Offline.ps1 -OutputDirectory "$PWD\build\offline" -ManagedCoreDirectory C:\build\managed-core
```

Offline checks build `payload-check.zip` and `setup-check.exe` and write `verify-offline.json` without installing the service or modifying WFP. Official builds are free; third parties may redistribute under [GPLv3](LICENSE). [Report an issue](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/issues) without posting private configuration or subscription URLs.

</details>

## Questions and feedback

[Leave a message](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/discussions/1) in English or Chinese, [ask a setup question](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/discussions/categories/q-a), or [report a bug](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/issues). Posts are public—please keep subscription links, tokens, IP addresses, and raw logs out of posts and screenshots.
