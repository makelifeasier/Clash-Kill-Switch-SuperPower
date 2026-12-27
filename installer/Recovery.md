# Clash Kill Switch for Windows 11 x64

[English README](../README.md) · [简体中文安装与应急恢复](使用与应急恢复.md) · [Release and SHA-256](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/releases/tag/v2.0.1)

## First installation

1. Close sensitive apps. In Clash Verge Rev, verify that your proxy works and turn on TUN. Choose Rule for split routing or a fixed GLOBAL proxy for Global.
2. Download the [installer](https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/releases/download/v2.0.1/Clash-Kill-Switch-v2.0.1-win-x64-Setup.exe), double-click it and approve the administrator prompt.
3. Run Setup, confirm the administrator prompt and keep the default installation folder. Pick the matching protection in the tray. Rule may need a one-time core change and Verge restart. Wait for readiness before opening sensitive apps.

Run Setup once to upgrade from v1.8.0 or earlier. For future upgrades choose **Check for Updates**. After consent the tray downloads, verifies and installs without switching off protection. When busy, choose **Install update** within 30 minutes. Verify protection again after upgrading.

## Maintenance in v2.0.1

After an app upgrade, the tray can update a verified older companion core even if Clash Verge Rev stays on 2.6.0. This requires both automatic core maintenance and permission for cross-version updates. The tray waits until protection is idle and keeps your settings. Replacing the core briefly interrupts connectivity and restarts Clash Verge Rev. Re-enable protection and verify its status before reopening sensitive apps.

Use **Alt+Tab** if the original core restoration prompt is hidden behind another window.

Reopen the installer to upgrade an older version or repair the same version. It reuses the registered folder and rebuilds the program, service and selected shortcuts while keeping configuration. The tray has **Repair or uninstall**. Windows Installed Apps also offers **Modify**. Opening the registered Uninstall.exe requests confirmation.

Close sensitive apps before removal. Active mode, resident, application or temporary protection can prevent removal. If prompted, confirm restoration of the original core in the tray. This can restart Verge and briefly block networking. Unverified recovery stops removal. A matching newer vendor core is kept.

Removal restores managed browser, UDP and IPv6 settings. Restart affected browsers and reboot after system changes. Personal settings, foreign tasks and Claude Desktop Protection are kept. Release file locks before retrying. Use the matching installer to repair a damaged installation.

## Tray startup in v2.0.1

Setup validates the new files in a temporary directory under Program Files and builds the tray window off screen. The first Windows security check can add time to installation. This check does not enable protection or change the logon task. A failed check leaves the existing tray and service running. Verify the package and review system script policy before retrying.

The two sign-in options stay disabled while Options reads the scheduled task. The tray distinguishes a disabled task or trigger, an invalid command, a conflicting task and a failed read. Reopen Options to retry a read. Check the path and owner of a conflicting or invalid task in Task Scheduler. The tray will leave it untouched. Saving requires a matching readback.

Auto-start launches the tray. If you also choose **Try protection at sign-in**, the tray waits up to 90 seconds for the current client mode, the Windows TUN route and the protection service. It keeps the proxy selection. With strict settings it first attempts a temporary block. If the wait expires, the automatic attempt stops and any established block stays in place. Check the client and TUN, then retry manually. To release the temporary block, close sensitive apps first and use the tray menu. Always-on standby has its own control.

Traffic may leave the PC before the task starts or while the first block is being established. Wait for confirmation of the selected protection mode before starting sensitive transfers.

## Local diagnosis and safe recovery in the development build

In Diagnostics, select **Local Diagnosis** for a read-only report of mode protection, always-on, core, TUN, upstream policy, app scope, DNS, IPv6 routes and browser management records. Pause sensitive traffic when a required check is unknown. A route cannot establish public connectivity. Check effective browser policies separately. **Copy Diagnostics** refreshes the local report and adds the tray snapshot, omitting proxy names, addresses, credentials and raw errors. WFP validation and the public probe remain separate actions.

If the tray is unavailable, run `.\Clash-Kill-Switch.ps1 -Diagnose` in ordinary Windows PowerShell from this build. Add `-Json` for structured output. The command reads the app service only. It looks in the default installation directory when the local service executable is absent. Custom client status may be unknown.

**Safe TUN Recovery** requires TUN to be configured on, an unconfirmed Windows route, verified mode protection and a managed core. After confirmation it blocks external traffic first, may restart Clash Verge, and rechecks proxy selection, mode, adapter and protection. Failed verification can leave traffic blocked. To release a protection layer, stop sensitive traffic first and confirm its separate switch. Direct traffic may expose your real IP. Always-on, app protection and other software can still limit connectivity.

## Advanced installer verification

Work locally and save your edits. Changing cores or switching modes can disconnect remote sessions. Back up your existing settings and keep a known installer. Close sensitive apps and their background processes. The official Windows installer is unsigned. Compare the SHA-256 for the exact filename with the published checksum before running it.

```powershell
Get-FileHash .\Clash-Kill-Switch-v2.0.1-win-x64-Setup.exe -Algorithm SHA256
```

Choose a dedicated folder under Program Files and keep the Start menu shortcuts for recovery. The default folder retains its historical name for upgrade compatibility. On first launch protection is off. [Choose a mode](../README.md#quick-start) and confirm the tray reports the expected state before launching protected apps.

## Switching cores and modes

- Select Rule in Clash Verge Rev, turn on TUN, then select Rule protection. Review any prompt to switch to the managed core. Keep active protection in place until you can stop sensitive transfers and safely perform the change locally. Core replacement requires Global, Rule and Always-on protection to be off.
- Core replacement backs up the original, holds network traffic and restarts Clash Verge Rev. If startup fails, the app attempts to restore the original. A switch started through Rule protection can leave traffic blocked if the handoff cannot be verified.
- With a supported managed core, switch between Rule and Global from the Protection tab. Global requires upstream pinning and packet blocking. Choose a fixed proxy for GLOBAL before switching in either direction. Clash Kill Switch uses the Verge 2.6.0 tray menu. Windows may briefly show hidden icons. The app, service and core stay running. The faster checks in v2.0.1 still require a brief network block and close existing proxy connections. If switching fails, keep the block in place, close any open menu and check the tray icon, TUN, the selected node and the managed core. Start Clash Verge Rev if needed. Use **Retry** or return to the previous mode. Wait for verification before resuming work.
- **Auto-maintain core** is optional. An upgrade to a different supported build requires explicit permission. If no approved match is available, wait for support. Avoid replacing the service executable manually.

## Always-on in v2.0.1

With the bundled core and TUN, a change between Rule and Global in Verge or Kill Switch starts a blocked handoff. In Rule the trusted core may use DIRECT, so a site can see the direct address. Both modes block physical IPv6. Turning off the current mode leaves the PC offline if Always-on is enabled. Check the saved mode, TUN and fixed proxy, then retry from the Protection tab. A service restart alone does not confirm recovery.

## If the PC stays offline

Leave sensitive apps closed. Check which protection is active. Global, Rule, Always-on and App Protection have separate controls. If you want ordinary connectivity back, turn off the relevant protections in the tray and verify the state. Stopping a service or deleting files can leave filters behind.

### Emergency release of Always-on

**Releasing this block can immediately restore direct internet access, including after reboot.** Use the **Release Resident Strict Protection** shortcut in the Clash Kill Switch Start menu folder. On older installations, look for **Mihomo Kill Switch**. Read the prompt carefully. The default answer is No.

If you did not install the shortcut, run the following locally in an administrator Windows PowerShell window. Adjust the path for a custom install.

```powershell
& "$env:ProgramFiles\Mihomo-Kill-Switch\Uninstall.exe" --emergency-release-resident
```

If the installed copy is damaged, use the matching installer with the same argument. This releases only Always-on. It leaves the installation, mode interlock, Global session and App Protection intact. If the result cannot be verified, keep sensitive apps closed.

### App Protection and mode recovery

Only if normal App Protection shutdown fails and you intend to remove its restrictions, run the installed recovery command from administrator PowerShell and inspect the result. This can restore direct access for selected apps.

```powershell
$guard = "$env:ProgramFiles\Mihomo-Kill-Switch\MihomoAppGuard.exe"
& $guard --emergency-remove
```

Mode protection has independent state. If that service can start and you have explicitly decided to turn off mode protection, use the tray or the following separate steps.

```powershell
$guard = "$env:ProgramFiles\Mihomo-Kill-Switch\MihomoAppGuard.exe"
Start-Service MihomoAppGuard
& $guard --mode-interlock-off
& $guard --mode-interlock-status
```

## Upgrading from older versions

1. Keep backups of the installer, configuration and browser profiles. Close protected programs, helper processes and any dedicated browser. For an upgrade with Always-on, leave it enabled in standby, stop Global and use a compatible in-place installer. Check protection again after the upgrade.
2. If you used the legacy link dispatcher, restore the usual HTTP and HTTPS browser in each affected Windows account. From the old installation, run `Manage-Dispatcher.ps1 -Action Remove` as the original user. Resolve any remaining associations before proceeding.
3. Disable legacy mode and session policies and retire old Claude, Cowork and dedicated Firefox policies. Record any ordinary app rules you intend to recreate. Keep the old dedicated browser closed after its protection is removed. Use the [separate desktop project](https://github.com/makelifeasier/claude-desktop-protection) for its migration steps.
4. Recheck the active mode, TUN, app identities and proxy ownership. Keep strict policies on a service version that understands them. If a policy or filter looks incomplete, stop and inspect the actual state.
5. To uninstall, first stop sensitive traffic and explicitly turn off Always-on and the other protections. Use **Installed apps** in Windows. Check filter, DNS and package cleanup before removing any remaining personal settings. Do not manually delete active filters, services or installation folders.

[Signing policy](../SIGNING.md) · [App Protection](../service/README.md) · [Chinese reference](使用与应急恢复.md)
