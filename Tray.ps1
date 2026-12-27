param(
    [switch]$AutoEnable,
    [switch]$CheckInstallation
)

if ($CheckInstallation -and $AutoEnable) { throw 'Cannot activate in installation check.' }
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
if (!('MihomoTrayDisplay' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class MihomoTrayDisplay {
    [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
    [DllImport("dwmapi.dll")]
    public static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int value, int size);
}
'@
}
[void][MihomoTrayDisplay]::SetProcessDPIAware()
[Windows.Forms.Application]::EnableVisualStyles()
[Windows.Forms.Application]::SetCompatibleTextRenderingDefault($false)

$appearanceKey = 'HKCU:\Software\MihomoKillSwitch\Appearance'
$languageChoices = @('system', 'zh-CN', 'en-US')
$installedFonts = [Drawing.Text.InstalledFontCollection]::new()
try {
    $fontNames = foreach ($fontFamily in $installedFonts.Families) {
        try { $fontFamily.Name } finally { $fontFamily.Dispose() }
    }
    $fontChoices = @('system') + @($fontNames | Where-Object { $_ -and $_ -ne 'system' } | Sort-Object -Unique)
} finally {
    $installedFonts.Dispose()
}
$fontSizes = @(9, 10, 11)
$appearance = @{ Language = 'system'; Font = 'system'; Size = 10 }
try {
    $savedAppearance = (Get-ItemPropertyValue -LiteralPath $appearanceKey -Name 'Preferences' -ErrorAction Stop) | ConvertFrom-Json
    if ($savedAppearance.Language -in $languageChoices) { $appearance.Language = $savedAppearance.Language }
    $installedName = $fontChoices | Where-Object { $_ -eq $savedAppearance.Font } | Select-Object -First 1
    if ($installedName) { $appearance.Font = $installedName }
    if ($savedAppearance.Size -in $fontSizes) { $appearance.Size = [int]$savedAppearance.Size }
} catch { }
$systemIsZh = [Globalization.CultureInfo]::CurrentUICulture.Name.StartsWith('zh', [StringComparison]::OrdinalIgnoreCase)
$script:IsZh = $appearance.Language -eq 'zh-CN' -or ($appearance.Language -eq 'system' -and $systemIsZh)
function T([string]$zh, [string]$en) { if ($script:IsZh) { return $zh } else { return $en } }

function Format-TrayUpstream([string]$summary) {
    if ($script:IsZh) {
        if ($summary -match '^Locked (\d+) host\(s\) -> (\d+) IPv4 / (\d+) IPv6 \(IPs not logged\)$') {
            return "已锁定 $($Matches[1]) 个主机 → $($Matches[2]) 个 IPv4 / $($Matches[3]) 个 IPv6（不记录 IP）"
        }
        if ($summary -eq 'Unpinned (all proxy core destinations allowed)') {
            return '未锁定（允许代理核心访问任意目标）'
        }
    }
    return $summary
}

function New-AppearanceFont([string]$family, [single]$size, [bool]$useChinese, [Drawing.FontStyle]$style = 'Regular') {
    if ($family -eq 'system') { $family = if ($useChinese) { 'Microsoft YaHei UI' } else { 'Segoe UI' } }
    try {
        $typeface = [Drawing.FontFamily]::new($family)
        try {
            foreach ($candidate in @($style, [Drawing.FontStyle]::Regular, [Drawing.FontStyle]::Bold, [Drawing.FontStyle]::Italic, 'Bold, Italic')) {
                if ($typeface.IsStyleAvailable([Drawing.FontStyle]$candidate)) {
                    return [Drawing.Font]::new($family, $size, [Drawing.FontStyle]$candidate)
                }
            }
        } finally { $typeface.Dispose() }
    } catch [System.ArgumentException] { }
    return [Drawing.Font]::new([Drawing.SystemFonts]::MessageBoxFont.FontFamily.Name, $size)
}
$savedSettings = if ($CheckInstallation) { Get-DefaultKillSwitchSettings } else { Get-KillSwitchSettings }
$state = @{
    Session               = $null
    Exiting               = $false
    ActiveSettings        = $null
    TunIfIndex            = [uint32]0
    TunChanged            = $false
    UpstreamFingerprint   = ''
    ControllerDrift       = $false
    ControllerDriftReason = ''
    ControllerCheckTick   = 0
    SessionGeneration     = 0
    ModeProtection        = $null
    ClientMode            = $null
    ModeUnavailable       = $false
    CoreCompatibility     = 'Unavailable'
    CoreRecoveryHold      = $false
    MaintenanceAttempted  = $false
    RefreshCore           = $false
    CorePromptOpen        = $false
    PreparedActivation    = $null
    ActivationHold        = $null
    Standby               = $false
    ModeTransitionHold    = $null
    LastResult            = (T '尚无操作记录' 'No actions yet')
    UpstreamSummary       = (T '点击开启或校验时解析当前固定节点' 'Resolved when protection is enabled or validated')
    AuditSummary          = if ($CheckInstallation) { '' } else { (Get-SublayerAuditSummary -Chinese:$script:IsZh).Summary }
}

$appName = 'Clash Kill Switch'
$appVersion = '2.0.0'
. (Join-Path $PSScriptRoot 'TrayView.ps1')
if ($CheckInstallation) {
    # No window, tray icon, timers, service requests or scheduled-task changes in setup.
    try {
        $form.ResumeLayout($true)
        if ($form.Visible -or !$form.Controls.Contains($tabs) -or !$tabs.TabPages.Contains($homePage) -or
            !$tabs.TabPages.Contains($optionsPage) -or !$networkPage.Controls.Contains($toggleBtn) -or
            !$startupCard.Controls.Contains($chkAutoStart)) { throw 'Incomplete tray view.' }
    } finally {
        $detailsTip.Dispose()
        $form.Dispose()
        if ($appIcon) { $appIcon.Dispose() }
    }
    [Console]::Out.WriteLine('CLASHKILL_TRAY_OK')
    return
}

function Show-ActionStage([string]$message) {
    $progressLabel.Text = $message
    $detailsTip.SetToolTip($progressLabel, $message)
    $progressLabel.Refresh()
    if ($progressRing.Visible) { $progressRing.Refresh() }
}
$detailsTip.SetToolTip($hideBtn, (T '收起后，已开启的保护继续运行。' 'Protection continues when you hide the window.'))
$detailsTip.SetToolTip($validateBtn, (T '让 Windows 校验规则并回滚验证事务。' 'Ask Windows to validate the rules and roll back the test transaction.'))
$detailsTip.SetToolTip($probeBtn, (T '请求 Cloudflare 测试页，检查当前连接。' 'Request a Cloudflare test page to check the current connection.'))
$detailsTip.SetToolTip($diagnoseBtn, (T '只读检查本机，不测试公网或写入规则。' 'Read local status without public probes or filter changes.'))
$detailsTip.SetToolTip($recoverBtn, (T '先检查恢复条件。仅在确认后尝试恢复原有 TUN。' 'Check eligibility first. Restore the existing TUN only after confirmation.'))
$detailsTip.SetToolTip($copyBtn, (T '重新读取并复制脱敏状态，不含节点、地址和原始报错。' 'Read and copy a redacted report without nodes, addresses or raw errors.'))

# --- Tray icon & context menu ---
$menu = [Windows.Forms.ContextMenuStrip]::new()
$menu.ShowItemToolTips = $true
$openItem = $menu.Items.Add((T '打开控制面板' 'Open Control Panel'))
$toggleItem = $menu.Items.Add((T '开启全局保护' 'Enable Global'))
$armItem = $menu.Items.Add((T '断网待命（本次托盘有效）' 'Offline standby for this tray session'))
$applyItem = $menu.Items.Add((T '应用 / 刷新节点' 'Apply / Refresh'))
$probeItem = $menu.Items.Add((T '探活测试' 'Probe Connection'))
[void]$menu.Items.Add([Windows.Forms.ToolStripSeparator]::new())
$updateItem = $menu.Items.Add((T '检查更新' 'Check for Updates'))
$maintenanceExe = Join-Path $PSScriptRoot 'Uninstall.exe'
$maintenanceItem = $menu.Items.Add((T '修复或卸载…' 'Repair or uninstall...'))
$maintenanceItem.Visible = (Test-Path -LiteralPath $maintenanceExe -PathType Leaf) -and
    (Test-Path -LiteralPath (Join-Path $PSScriptRoot 'install-manifest.txt') -PathType Leaf)
$maintenanceItem.Add_Click({
    try {
        $registered = Get-ItemPropertyValue -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\MihomoKillSwitch' -Name InstallLocation -ErrorAction Stop
        if ($registered -ine $PSScriptRoot -or !(Test-ProtectedExecutablePath $maintenanceExe -RequireTrustedAncestors)) {
            throw (T '请使用原安装包修复。' 'Use the original installer to repair the app.')
        }
        Start-Process -FilePath $maintenanceExe -ArgumentList '--maintenance' -WorkingDirectory $env:ProgramFiles -WindowStyle Normal
    } catch { [void][Windows.Forms.MessageBox]::Show($_.Exception.Message, $appName, 'OK', 'Warning') }
})
$restartItem = $menu.Items.Add((T '重启托盘' 'Restart Tray'))
$restartItem.AutoToolTip = $false
$exitItem = $menu.Items.Add((T '退出' 'Exit'))

$trayIcon = [Windows.Forms.NotifyIcon]::new()
$trayIcon.Icon = $form.Icon
$trayIcon.ContextMenuStrip = $menu
$pendingAction = @{ Pipeline = $null; Async = $null; Kind = $null; Settings = $null }

function Get-UiSelectedSettings {
    $extra = @($extraBox.Text -split '[,;\s]+' | ForEach-Object { $_.Trim() } | Where-Object { $_ } | Select-Object -Unique)
    [ordered]@{
        AutoMaintainCore  = $chkAutoMaintainCore.Checked
        AllowCoreUpdates  = ($chkAutoMaintainCore.Checked -and $script:allowCoreUpdates)
        PinUpstreamIps    = $chkPinUpstream.Checked
        PacketLayerLock   = ($chkPacketLayer.Checked -and $chkPinUpstream.Checked)
        BlockPhysicalIpv6 = $true
        AllowLan          = $chkAllowLan.Checked
        BlockLanDns53     = $true
        ExtraAllowedIps   = $extra
    }
}

function Test-SettingsEqual([hashtable]$A, [hashtable]$B) {
    if ($null -eq $A -or $null -eq $B) { return $false }
    if ($A.PinUpstreamIps -ne $B.PinUpstreamIps) { return $false }
    if ($A.PacketLayerLock -ne $B.PacketLayerLock) { return $false }
    if ($A.BlockPhysicalIpv6 -ne $B.BlockPhysicalIpv6) { return $false }
    if ($A.AllowLan -ne $B.AllowLan) { return $false }
    if (($A.ExtraAllowedIps -join ',') -ne ($B.ExtraAllowedIps -join ',')) { return $false }
    return $true
}

function Update-UiDependencies {
    if (!$chkPinUpstream.Checked) {
        $chkPacketLayer.Checked = $false
        $chkPacketLayer.Enabled = $false
        $extraBox.Enabled = $false
        $packetHint.ForeColor = $warnAmber
        $packetHint.Text = T '未锁定上游，IPv4 包层拦截停用。核心和已有连接仍可直连。' 'IPv4 packet lock off. Core and existing traffic may go direct.'
        $detailsTip.SetToolTip($packetHint, $packetHint.Text)
    } else {
        $chkPacketLayer.Enabled = $true
        $extraBox.Enabled = $true
        $packetHint.ForeColor = $textMuted
        $packetHint.Text = T '传输层和 IP 包层拦截需要锁定上游 IP。' 'Transport & IP packet blocking requires upstream IP pinning.'
        $detailsTip.SetToolTip($packetHint, $packetHint.Text)
    }
}

function Get-ClientModeText($view) {
    if (!$view -or $view.Mode -eq 'unknown') { return (T '模式待确认' 'Mode unavailable') }
    $mode = switch ($view.Mode) {
        'rule' { T '规则模式' 'Rule' }
        'global' { T '全局模式' 'Global' }
        'direct' { T '直连模式' 'Direct' }
    }
    $tun = if ($view.TunUnverified) { T 'TUN 未就绪' 'TUN unavailable' }
        elseif ($view.Tun) { T 'TUN 已开启' 'TUN on' } else { T 'TUN 已关闭' 'TUN off' }
    return "$mode · $tun"
}

function Get-TrayDiagnosticSummary($snapshot, $version) {
    # Only render values from the fixed vocabulary below. Error messages,
    # UI captions and controller responses can include personal information.
    $unknown = T '未知' 'Unknown'
    function Format-DiagnosticFlag($value) {
        if ($value -isnot [bool]) { return $unknown }
        if ($value) { return (T '是' 'Yes') }
        return (T '否' 'No')
    }
    $build = if ($version -is [string] -and $version -cmatch '\A[0-9]{1,5}\.[0-9]{1,5}\.[0-9]{1,5}\z') { "v$version" } else { $unknown }
    $client = $snapshot.ClientMode
    $routing = $unknown
    if ($client.Mode -is [string]) {
        $routing = switch -CaseSensitive ($client.Mode) {
            'rule'   { T '规则' 'Rule' }
            'global' { T '全局' 'Global' }
            'direct' { T '直连' 'Direct' }
            default  { $unknown }
        }
    }
    $tun = if ($routing -eq $unknown -or $client.TunUnverified) { $unknown } else { Format-DiagnosticFlag $client.Tun }
    $policy = if ($snapshot.ModeUnavailable -is [bool] -and !$snapshot.ModeUnavailable) { $snapshot.ModeProtection }
    $mode = $unknown
    if ($policy.Mode -is [string]) {
        $mode = switch -CaseSensitive ($policy.Mode) {
            'rule'   { T '规则' 'Rule' }
            'global' { T '全局' 'Global' }
            'off'    { T '关闭' 'Off' }
            default  { $unknown }
        }
    }
    $active = if ($null -ne $snapshot.Session) { $snapshot.ActiveSettings }
    $lines = @(
        "Clash Kill Switch $build"
        (T '托盘状态快照（未重新检测）' 'Tray snapshot (not rechecked)')
        (T "客户端模式 = $routing" "Client mode = $routing")
        "TUN = $tun"
        ((T '服务模式' 'Service mode') + ' = ' + $mode)
        ((T '服务保持阻断' 'Service hold') + ' = ' + (Format-DiagnosticFlag $policy.Held))
        ((T '常驻严格保护' 'Always-on') + ' = ' + (Format-DiagnosticFlag $policy.Resident))
        ((T '托盘全局会话' 'Tray global session') + ' = ' + (Format-DiagnosticFlag ($null -ne $snapshot.Session)))
        ((T '会话锁定上游' 'Session upstream pinning') + ' = ' + (Format-DiagnosticFlag $active.PinUpstreamIps))
        ((T '会话包层拦截' 'Session packet lock') + ' = ' + (Format-DiagnosticFlag $active.PacketLayerLock))
    )
    return ($lines -join [Environment]::NewLine)
}

function Get-RuleDisplay($policy, $client) {
    $label = T '规则保护待确认' 'Rule protection unverified'
    $hint = T '等待服务确认网络规则。' 'Waiting for the service to verify the network filters.'
    $level = 'warning'
    if ($policy.Held) { $label = T '规则保护 · 已断网' 'Rule protection blocked'; $level = 'blocked' }
    if ($policy.LegacySpecializedPolicy -or $policy.Claude) {
        $hint = T '仍有旧版域名拦截。请先退出受保护程序，关闭模式保护后再迁移。' 'Legacy domain filters remain. Quit protected apps and disable mode protection before migration.'
    } elseif (!$client -or $client.Mode -eq 'unknown') {
        $hint = T '未能读取运行核心。请检查代理客户端和本地控制器。' 'Cannot read the active core. Check the client and its local controller.'
    } elseif ($client.Mode -ne 'rule') {
        $hint = T '请在代理客户端选择规则模式，并开启 TUN。' 'Select Rule and enable TUN in your proxy client.'
    } elseif ($client.TunUnverified) {
        $hint = T 'TUN 网卡或路由未就绪。请在代理客户端检查 TUN，恢复后会自动复查。' 'TUN adapter or route unavailable. Check TUN in the client. The tray will recheck.'
    } elseif (!$client.Tun) {
        $hint = T '已检测到规则模式。请在代理客户端开启 TUN。' 'Rule detected. Enable TUN in the proxy client.'
    } elseif (!$client.Interlock) {
        $hint = T '已检测到规则模式和 TUN，但当前核心未提供联锁。请运行配套核心。' 'Rule and TUN detected. The running core lacks the interlock. Start the bundled core.'
    } elseif (!$policy.Held -and $policy.RuleBoundary -eq $true -and $policy.ProtectionReady -eq $true) {
        $label = T '规则保护已开启' 'Rule protection active'
        $hint = T '规则模式、TUN 和防火墙规则均已确认。' 'Rule mode, TUN and firewall filters verified.'
        $level = 'ready'
    } else {
        $hint = T '规则模式和 TUN 已开启。正在等待受信核心和服务确认防火墙规则。' 'Rule and TUN are on. Waiting for core and service confirmation.'
    }
    return @{ Label=$label; Hint=$hint; Level=$level }
}

function Sync-GlobalSession {
    # A worker can install WFP successfully and then fail to confirm a controller action.
    # Use its committed session and effective settings even in that case.
    $started = $workerState.Started
    $changed = ![object]::ReferenceEquals($state.Session, $workerState.Session)
    $state.Session = $workerState.Session
    if (!$changed) { return }
    $state.SessionGeneration++
    $state.TunChanged = $false
    $state.ControllerDrift = $false
    $state.ControllerDriftReason = ''
    $state.ControllerCheckTick = 0
    $state.ActiveSettings = $null
    $state.TunIfIndex = [uint32]0
    $state.UpstreamFingerprint = ''
    $state.UpstreamSummary = T '尚未确认' 'Unconfirmed'
    if (!$state.Session -or !$started -or ![object]::ReferenceEquals($started.Session, $state.Session)) { return }
    $state.ActiveSettings = $started.Effective
    $state.TunIfIndex = $started.TunIfIndex
    $state.UpstreamFingerprint = [string]$started.UpstreamFingerprint
    $state.UpstreamSummary = Format-TrayUpstream $started.UpstreamSummary
}

function Get-CompletedTrayAction($pipeline, $async) {
    # PS 5.1 sets HadErrors even for exceptions caught by the compatibility fallback.
    # EndInvoke still throws on termination. Only unhandled error records are failures here.
    $items = $pipeline.EndInvoke($async)
    if ($pipeline.Streams.Error.Count) { throw [string]$pipeline.Streams.Error[0] }
    if (!$items.Count -or $items[-1] -isnot [Collections.IDictionary] -or !$items[-1].Contains('Started')) {
        throw (T '操作未返回可验证的结果。' 'No verifiable result was returned.')
    }
    return $items[-1]
}

function Get-ResidentView($policy, [bool]$unavailable) {
    if ($unavailable -or !$policy -or $policy.Ok -isnot [bool] -or !$policy.Ok -or
        $policy.Resident -isnot [bool] -or $policy.ResidentVerified -isnot [bool] -or
        $policy.ResidentActive -isnot [bool]) { return 'Unknown' }
    if (!$policy.Resident) {
        if ($policy.ResidentVerified -or $policy.ResidentActive) { return 'Unknown' }
        return 'Off'
    }
    if (!$policy.ResidentVerified) { return 'Incomplete' }
    if ($policy.ResidentActive) { return 'Active' }
    return 'Standby'
}
function Test-ResidentSettings($settings) {
    return ($settings.PinUpstreamIps -and $settings.PacketLayerLock -and $settings.BlockPhysicalIpv6 -and !$settings.AllowLan)
}

function Save-UiPreferences {
    try {
        Save-KillSwitchSettings (Get-UiSelectedSettings)
    } catch {
        $progressLabel.ForeColor = [Drawing.Color]::Firebrick
        Show-ActionStage (T "设置未保存：$($_.Exception.Message)" "Settings could not be saved: $($_.Exception.Message)")
    }
}

$script:SuppressUiEvents = $false
$script:LastPinUpstreamChecked = $chkPinUpstream.Checked
$onOptionChanged = {
    if ($script:SuppressUiEvents) { return }
    $script:SuppressUiEvents = $true
    try {
        $pinChanged = ($chkPinUpstream.Checked -ne $script:LastPinUpstreamChecked)
        $script:LastPinUpstreamChecked = $chkPinUpstream.Checked
        Update-UiDependencies
        Save-UiPreferences
        Update-TrayState
        if ($pinChanged -and !$chkPinUpstream.Checked) {
            $progressLabel.ForeColor = [Drawing.Color]::Firebrick
            Show-ActionStage (T '应用后将停用上游锁定和 IPv4 包层拦截，核心可走 DIRECT，既有直连可能继续。' 'Applying this turns off IPv4 packet blocking. Core DIRECT and existing connections may pass.')
        } elseif ($pinChanged -and $chkPinUpstream.Checked -and $null -eq $pendingAction.Pipeline) {
            $progressLabel.ForeColor = [Drawing.SystemColors]::ControlText
            Show-ActionStage (T '已恢复上游 IP 锁定选项。' 'Upstream IP pinning reselected.')
        }
    } finally {
        $script:SuppressUiEvents = $false
    }
}
$chkPinUpstream.Add_CheckedChanged($onOptionChanged)
$chkPacketLayer.Add_CheckedChanged($onOptionChanged)
$chkAllowLan.Add_CheckedChanged($onOptionChanged)

$autoTaskPending = @{ Pipeline = $null; Async = $null; Change = $null; Loaded = $false; Status = ''; Caption = $chkAutoStart.Text }
$autoTaskTarget = Join-Path $PSScriptRoot 'TrayEntry.ps1'
if (!(Test-Path -LiteralPath $autoTaskTarget -PathType Leaf)) { $autoTaskTarget = Join-Path $PSScriptRoot 'Clash-Kill-Switch.ps1' }
$readAutoTask = {
    param($taskName, $scriptTarget, $change)
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    function Test-TaskOwner([string]$user) {
        if (!$user) { return $false }
        if ($user -eq $identity.User.Value -or $user -eq $identity.Name) { return $true }
        try { return ([Security.Principal.NTAccount]$user).Translate([Security.Principal.SecurityIdentifier]).Value -eq $identity.User.Value }
        catch { return $false }
    }
    $sysPs = Join-Path $env:WINDIR 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $baseArgs = '-NoProfile -WindowStyle Hidden -ExecutionPolicy RemoteSigned -File "' + $scriptTarget + '"'
    if ([IO.Path]::GetFileName($scriptTarget) -ieq 'Clash-Kill-Switch.ps1') { $baseArgs += ' -Tray' }
    $accepted = @($baseArgs, $baseArgs.Replace(' RemoteSigned ', ' Bypass '))
    function Read-TrayTask {
        try {
            $tasks = @(Get-CimInstance -Namespace 'Root\Microsoft\Windows\TaskScheduler' -ClassName MSFT_ScheduledTask -Filter "TaskName='$taskName'" -ErrorAction Stop)
        } catch {
            $tasks = @(Get-ScheduledTask -ErrorAction Stop | Where-Object TaskName -eq $taskName)
        }
        if (!$tasks.Count) { return 'Missing' }
        if ($tasks.Count -ne 1 -or $tasks[0].TaskPath -ne '\') { return 'Conflict' }
        $task = $tasks[0]
        if ($task.TaskName -ine $taskName -or $task.Actions.Count -ne 1 -or $task.Triggers.Count -ne 1 -or
            !(Test-TaskOwner $task.Principal.UserId) -or $task.Principal.RunLevel -notin 1,'Highest' -or
            $task.Principal.LogonType -notin 3,'Interactive') { return 'Conflict' }
        $action = $task.Actions[0]
        $trigger = $task.Triggers[0]
        if ($trigger.CimClass.CimClassName -ne 'MSFT_TaskLogonTrigger' -or
            ($trigger.UserId -and !(Test-TaskOwner $trigger.UserId)) -or $action.Execute -ine $sysPs) { return 'Conflict' }
        $line = ([string]$action.Arguments).Trim()
        $auto = $line.EndsWith(' -AutoEnable', [StringComparison]::OrdinalIgnoreCase)
        if ($auto) { $line = $line.Substring(0,$line.Length-' -AutoEnable'.Length) }
        if ($line -notin $accepted -or !(Test-Path -LiteralPath $scriptTarget -PathType Leaf)) { return 'InvalidPath' }
        if ($task.Settings.Enabled -isnot [bool] -or $trigger.Enabled -isnot [bool] -or
            $task.State -notin 1,2,3,4,'Disabled','Queued','Ready','Running') { return 'Unknown' }
        if (!$task.Settings.Enabled -or $task.State -in 1,'Disabled') { return 'Disabled' }
        if (!$trigger.Enabled) { return 'TriggerOff' }
        if ($auto) { return 'Auto' }
        return 'Manual'
    }

    $status = Read-TrayTask
    $editable = @('Missing','Manual','Auto','Disabled','TriggerOff')
    if ($change) {
        # Verify again inside the worker, immediately before the write. Never adopt a namesake.
        if ($status -notin $editable -or $status -cne $change.Previous) { throw 'Task ownership or configuration changed.' }
        if (!$change.Start) {
            if ($status -ne 'Missing') {
                Unregister-ScheduledTask -TaskName $taskName -TaskPath '\' -Confirm:$false -ErrorAction Stop
            }
            $expected = 'Missing'
        } else {
            if ($change.Enable) { $baseArgs += ' -AutoEnable' }
            $act = New-ScheduledTaskAction -Execute $sysPs -Argument $baseArgs -ErrorAction Stop
            $trg = New-ScheduledTaskTrigger -AtLogOn -User $identity.Name -ErrorAction Stop
            $pri = New-ScheduledTaskPrincipal -UserId $identity.Name -LogonType Interactive -RunLevel Highest -ErrorAction Stop
            $set = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit ([TimeSpan]::Zero) -ErrorAction Stop
            Register-ScheduledTask -TaskName $taskName -TaskPath '\' -Action $act -Trigger $trg -Principal $pri -Settings $set -Force:($status -ne 'Missing') -ErrorAction Stop | Out-Null
            $expected = if ($change.Enable) { 'Auto' } else { 'Manual' }
        }
        $status = Read-TrayTask
        if ($status -cne $expected) { throw 'Task readback does not match the requested state.' }
    }
    [pscustomobject]@{ Status=$status; Editable=($status -in $editable); Start=($status -in 'Manual','Auto'); Enable=($status -eq 'Auto') }
}
$autoTaskTimer = [Windows.Forms.Timer]::new()
$autoTaskTimer.Interval = 40
function Set-AutoTaskView($item) {
    $autoTaskPending.Loaded = [bool]$item.Editable
    $autoTaskPending.Status = $item.Status
    $caption = switch ($item.Status) {
        'Disabled' { T '登录任务已禁用，勾选以重新启用' 'Sign-in task disabled. Check to enable.' }
        'TriggerOff' { T '登录触发器已禁用，勾选以重新启用' 'Logon trigger disabled. Check to enable.' }
        'Conflict' { T '登录任务冲突，请检查任务计划程序' 'Task conflict. Review Task Scheduler.' }
        'InvalidPath' { T '登录任务路径或参数失效，请检查任务计划程序' 'Invalid sign-in command. Check Task Scheduler.' }
        'Unknown' { T '自启状态未知，重新打开防护选项可重试' 'Status unknown. Reopen Options to retry.' }
        default { $autoTaskPending.Caption }
    }
    $script:SuppressUiEvents = $true
    try {
        $chkAutoStart.Text = $caption
        $chkAutoStart.Checked = $item.Start
        $chkAutoEnableOnStart.Checked = $item.Enable
        $chkAutoStart.Enabled = $item.Editable
        $chkAutoEnableOnStart.Enabled = $item.Editable -and $item.Start
    } finally { $script:SuppressUiEvents = $false }
}
$autoTaskTimer.Add_Tick({
    if ($null -eq $autoTaskPending.Pipeline -or !$autoTaskPending.Async.IsCompleted) { return }
    $autoTaskTimer.Stop()
    $p = $autoTaskPending.Pipeline
    $asyncHandle = $autoTaskPending.Async
    $change = $autoTaskPending.Change
    $autoTaskPending.Pipeline = $null
    $autoTaskPending.Async = $null
    try {
        $result = $p.EndInvoke($asyncHandle)
        if ($p.Streams.Error.Count) { throw [string]$p.Streams.Error[0] }
        if ($result.Count -ne 1 -or $result[0].Start -isnot [bool] -or $result[0].Enable -isnot [bool] -or
            $result[0].Editable -isnot [bool]) { throw 'Missing scheduled task readback.' }
        Set-AutoTaskView $result[0]
        if (!$change) { return }
        $state.LastResult = if (!$result[0].Start) { T '已关闭登录时自动启动托盘。' 'Auto-start disabled.' }
            elseif ($result[0].Enable) { T '已设置登录时启动托盘并尝试开启保护。' 'Auto-start and automatic activation configured.' }
            else { T '已设置登录时仅启动托盘。' 'Auto-start configured (manual enable).' }
        $progressLabel.ForeColor = $okGreen
        Show-ActionStage $state.LastResult
    } catch {
        Set-AutoTaskView @{Status='Unknown';Editable=$false;Start=$false;Enable=$false}
        if ($change) {
            $progressLabel.ForeColor = $errRed
            $state.LastResult = T '未能确认登录任务已更新，请重新打开防护选项核对。' 'Could not confirm the change. Reopen Options to check.'
            Show-ActionStage $state.LastResult
            Start-AutoTaskReadback
        }
    } finally { $p.Dispose() }
})
function Start-AutoTaskReadback($change = $null) {
    if ($autoTaskPending.Pipeline) { return }
    $autoTaskPending.Change = $change
    $autoTaskPending.Loaded = $false
    $chkAutoStart.Enabled = $chkAutoEnableOnStart.Enabled = $false
    $pipeline = $null
    try {
        $pipeline = [PowerShell]::Create()
        [void]$pipeline.AddScript($readAutoTask).AddArgument($autoStartTaskName).AddArgument($autoTaskTarget).AddArgument($change)
        $autoTaskPending.Async = $pipeline.BeginInvoke()
        $autoTaskPending.Pipeline = $pipeline
        $autoTaskTimer.Start()
    } catch {
        if ($pipeline) { $pipeline.Dispose() }
        $autoTaskPending.Pipeline = $null
        Set-AutoTaskView @{Status='Unknown';Editable=$false;Start=$false;Enable=$false}
    }
}
$tabs.Add_SelectedIndexChanged({
    if ($tabs.SelectedTab -eq $optionsPage) { Start-AutoTaskReadback }
})

$updateAutoStartTask = {
    if ($script:SuppressUiEvents -or !$autoTaskPending.Loaded -or $autoTaskPending.Pipeline) { return }
    $wantStart = $chkAutoStart.Checked
    $wantEnable = ($wantStart -and $chkAutoEnableOnStart.Checked)
    # A user cancellation wins even when the queued sign-in read completes later.
    if (!$wantEnable) { $state.SignInWait = $null }
    $trayEntry = Join-Path $PSScriptRoot 'TrayEntry.ps1'
    $scriptTarget = if (Test-Path -LiteralPath $trayEntry -PathType Leaf) { $trayEntry } else { Join-Path $PSScriptRoot 'Clash-Kill-Switch.ps1' }
    $trustedStartup = $true
    if ($wantStart) {
        try {
            $trustedStartup = (Test-ProtectedExecutablePath $PSScriptRoot -RequireTrustedAncestors) -and (Test-ProtectedExecutablePath $scriptTarget -RequireTrustedAncestors)
            $requiredFiles = @('Clash-Kill-Switch.ps1', 'Tray.ps1', 'TrayView.ps1', 'KillSwitch.cs')
            $optionalFiles = @('AppProtection.ps1', 'DesktopIntegration.ps1', 'MihomoPrivacy.exe', 'ManagedCore.ps1', 'CoreUpdates.ps1', 'AppUpdates.ps1', 'MihomoAppGuard.exe', 'managed-core.sha256', 'settings.json', 'client.local.json')
            if ($scriptTarget -eq $trayEntry) { $requiredFiles += 'MihomoGuard.ico' }
            else { $optionalFiles += 'MihomoGuard.ico' }
            foreach ($name in $requiredFiles + $optionalFiles) {
                $dependency = Join-Path $PSScriptRoot $name
                if ($name -in $optionalFiles -and !(Test-Path -LiteralPath $dependency)) { continue }
                if (!(Test-Path -LiteralPath $dependency -PathType Leaf) -or !(Test-ProtectedExecutablePath $dependency -RequireTrustedAncestors)) {
                    $trustedStartup = $false
                    break
                }
            }
        } catch {
            $trustedStartup = $false
        }
    }
    if (!$trustedStartup) {
        $script:SuppressUiEvents = $true
        try { Start-AutoTaskReadback } finally { $script:SuppressUiEvents = $false }
        [void][Windows.Forms.MessageBox]::Show((T '无法确认程序文件及目录受管理员保护，已取消开机自启。请通过安装器安装到 Program Files 后重试。' 'Auto-start was canceled because the app files or folder could not be verified. Install to Program Files and try again.'), $appName, 'OK', 'Warning')
        return
    }

    if ($scriptTarget -ine $autoTaskTarget) { Start-AutoTaskReadback; return }
    Start-AutoTaskReadback @{Start=$wantStart; Enable=$wantEnable; Previous=$autoTaskPending.Status}
    if ($autoTaskPending.Pipeline) {
        $progressLabel.ForeColor = $textMuted
        Show-ActionStage (T '正在后台更新开机自启设置…' 'Updating auto-start task...')
    }
}
$chkAutoStart.Add_CheckedChanged($updateAutoStartTask)
$chkAutoEnableOnStart.Add_CheckedChanged($updateAutoStartTask)
$extraBox.Add_TextChanged({ if (!$script:SuppressUiEvents) { Update-TrayState } })
$extraBox.Add_Leave({
    if (!$script:SuppressUiEvents -and $null -eq $pendingAction.Pipeline) {
        Save-UiPreferences
        Update-TrayState
    }
})

$showWindow = { $form.Show(); $form.WindowState = 'Normal'; $form.Activate() }

# The worker stays alive while protection holds its thread-owned mutex.
$workerState = @{ Session = $null; Lock = $null; Started = $null }
$workerLifetime = @{ Runspace = $null; Warmup = $null; WarmupAttempted = $false }
$watcherLifetime = @{ Runspace = $null }
$watcherPending = @{ Pipeline = $null; Async = $null; Generation = 0 }
$coreScriptPath = Join-Path $PSScriptRoot 'Clash-Kill-Switch.ps1'
$script:CoreHelperFunctions = $null

function Get-CoreHelperFunctions {
    if ($null -ne $script:CoreHelperFunctions) { return $script:CoreHelperFunctions }

    $tokens = $null
    $errors = $null
    $paths = @($coreScriptPath)
    foreach ($helper in 'ManagedCore.ps1','CoreUpdates.ps1') {
        $extra = Join-Path $PSScriptRoot $helper
        if (Test-Path -LiteralPath $extra -PathType Leaf) { $paths += $extra }
    }
    $statements = foreach ($helperPath in $paths) {
        $parsed = [Management.Automation.Language.Parser]::ParseFile($helperPath, [ref]$tokens, [ref]$errors)
        if ($errors) { throw 'Unable to parse the protection helpers.' }
        $parsed.EndBlock.Statements
    }
    if ($errors) { throw 'Unable to parse the protection helpers.' }

    $defs = [System.Collections.Generic.List[object]]::new()
    foreach ($definition in $statements) {
        if ($definition -is [Management.Automation.Language.FunctionDefinitionAst]) {
            $extent = $definition.Body.Extent.Text
            $body = $extent.Substring(1, $extent.Length - 2)
            if ($definition.Parameters) {
                $parameters = ($definition.Parameters | ForEach-Object { $_.Extent.Text }) -join ', '
                $body = "param($parameters)`n$body"
            }
            $defs.Add([pscustomobject]@{ Name = $definition.Name; Body = $body })
        }
    }
    $script:CoreHelperFunctions = $defs.ToArray()
    return $script:CoreHelperFunctions
}

function New-CoreHelperRunspace([bool]$IncludeWorkerState) {
    $initialState = [Management.Automation.Runspaces.InitialSessionState]::CreateDefault2()
    foreach ($fn in (Get-CoreHelperFunctions)) {
        $initialState.Commands.Add([Management.Automation.Runspaces.SessionStateFunctionEntry]::new(
            $fn.Name, $fn.Body))
    }
    $initialState.Variables.Add([Management.Automation.Runspaces.SessionStateVariableEntry]::new(
        'ErrorActionPreference', 'Stop', 'Propagate background errors'))
    if ($IncludeWorkerState) {
        $initialState.Variables.Add([Management.Automation.Runspaces.SessionStateVariableEntry]::new(
            'TrayWorkerState', $workerState, 'Current protection session and mutex'))
    }
    foreach ($name in @('TunAlias', 'ClashExe', 'CageExe', 'MihomoConfig', 'ExplicitClashExe', 'ExplicitCageExe', 'SettingsPath', 'IsZh')) {
        $initialState.Variables.Add([Management.Automation.Runspaces.SessionStateVariableEntry]::new(
            $name, (Get-Variable -Name $name -ValueOnly), 'Protection configuration'))
    }

    foreach ($name in @('T', 'Format-TrayUpstream')) {
        $initialState.Commands.Add([Management.Automation.Runspaces.SessionStateFunctionEntry]::new(
            $name, (Get-Item "Function:$name").Definition))
    }
    $runspace = [RunspaceFactory]::CreateRunspace($initialState)
    try {
        $runspace.ThreadOptions = 'ReuseThread'
        $runspace.Open()
        return $runspace
    } catch {
        $runspace.Dispose()
        throw
    }
}

# Prepare a private worker once, while a verified Rule session is idle.
# Import only Windows modules. Never carry a network observation into a switch.
function Start-TrayWorkerWarmup($snapshot) {
    if ($workerLifetime.WarmupAttempted -or $workerLifetime.Runspace -or $pendingAction.Pipeline -or
        $workerState.Session -or $workerState.Lock -or $snapshot.Unavailable -or
        $snapshot.CoreCompatibility -ne 'Ready' -or $snapshot.Policy.Mode -ne 'rule' -or
        (Get-RuleDisplay $snapshot.Policy $snapshot.Client).Level -ne 'ready') { return }
    $workerLifetime.WarmupAttempted = $true
    $run = $pipe = $null
    try {
        $run = New-CoreHelperRunspace $true
        $pipe = [PowerShell]::Create()
        $pipe.Runspace = $run
        [void]$pipe.AddScript({
            Import-Module -Name "$PSHOME\Modules\NetAdapter\NetAdapter.psd1","$PSHOME\Modules\NetTCPIP\NetTCPIP.psd1" -Global -ErrorAction Stop
        }.ToString(), $true)
        $workerLifetime.Warmup = @{ Pipeline=$pipe; Runspace=$run; Async=$pipe.BeginInvoke(); Discard=$false }
    } catch {
        if ($pipe) { $pipe.Dispose() }
        if ($run) { $run.Dispose() }
    }
}

function Complete-TrayWorkerWarmup([switch]$Shutdown) {
    $warm = $workerLifetime.Warmup
    if (!$warm -or (!$Shutdown -and !$warm.Async.IsCompleted)) { return }
    $workerLifetime.Warmup = $null
    try {
        if ($Shutdown) { return }
        $null = $warm.Pipeline.EndInvoke($warm.Async)
        if (!$warm.Discard -and !$warm.Pipeline.HadErrors -and !$workerLifetime.Runspace -and
            !$workerState.Session -and !$workerState.Lock) {
            $workerLifetime.Runspace = $warm.Runspace
            $warm.Runspace = $null
        }
    } catch {
        # A failed import is optional. Use the regular on-demand worker.
    } finally {
        $warm.Pipeline.Dispose()
        if ($warm.Runspace) { $warm.Runspace.Dispose() }
    }
}

function Get-TrayWorker {
    Complete-TrayWorkerWarmup
    # A click never waits for an import or lets a late result replace this worker.
    if ($workerLifetime.Warmup) { $workerLifetime.Warmup.Discard = $true }
    if ($workerLifetime.Runspace) { return $workerLifetime.Runspace }
    $workerLifetime.Runspace = New-CoreHelperRunspace $true
    return $workerLifetime.Runspace
}

function Get-DriftWatcherRunspace {
    if ($watcherLifetime.Runspace) { return $watcherLifetime.Runspace }
    $watcherLifetime.Runspace = New-CoreHelperRunspace $false
    return $watcherLifetime.Runspace
}

function Close-IdleTrayWorker($completed = $null) {
    if ($workerLifetime.Runspace -and !$workerState.Session -and !$workerState.Lock) {
        # Keep the loaded networking modules between verified switches. Each
        # action still reads the live adapter, controller and policy again.
        $policy = $completed.ModeProtection
        if ($completed.ClientMode.Mode -eq 'rule' -and $policy.Mode -eq 'rule' -and
            $policy.ProtectionReady -and $policy.RuleBoundary -and !$policy.Held) { return }
        $workerLifetime.Runspace.Dispose()
        $workerLifetime.Runspace = $null
    }
}

function Close-IdleDriftWatcher {
    if ($watcherLifetime.Runspace -and $null -eq $watcherPending.Pipeline -and $null -eq $state.Session) {
        $watcherLifetime.Runspace.Dispose()
        $watcherLifetime.Runspace = $null
    }
}

$runWorkerAction = {
    param($kind, $settings, [string]$expectedOriginal)
    $result = @{ Started = $null; Audit = $null; Message = $null; Warning = $false; ModeProtection = $null
        ActivationId = $TrayWorkerState.ActivationId }
    # If the live switch returned but the final WFP handoff fails, keep
    # both the UI's dynamic block and a verified service-side block.
    $hotTarget = $null
    $pendingAudit = $null
    trap {
        $fault = $_
        if ($hotTarget) { Set-VerifiedModeHold $hotTarget }
        if ($pendingAudit) { try { $null = $pendingAudit.GetAwaiter().GetResult() } catch {} }
        throw $fault
    }
    $readAudit = {
        try { $result.Audit = (Get-SublayerAuditSummary -Chinese:$script:IsZh -PendingAudit $pendingAudit).Summary }
        catch { $result.Audit = T "巡检暂不可用：$($_.Exception.Message)" "Audit unavailable: $($_.Exception.Message)" }
    }
    $replaceGlobal = {
        Save-KillSwitchSettings $settings
        $old = $TrayWorkerState.Session
        $nextSlot = if ($old.ActiveSlot -eq 0) { 1 } else { 0 }
        # Commit the new filters before closing the old WFP session.
        $result.Started = Start-Protection $false $settings $nextSlot
        $TrayWorkerState.Started = $result.Started
        $TrayWorkerState.Session = $result.Started.Session
        $old.Dispose()
    }
    # Local to this invocation, even when the worker runspace is reused. Do
    # not hold binaries open while installing or restoring a managed core.
    $switchImageReads = $null
    if (!$expectedOriginal -and ($kind -eq 'SelectGlobalProtection' -or
        ($kind -eq 'SelectRuleProtection' -and ($TrayWorkerState.Session -or $settings.SwitchVergeMode -eq $true)))) {
        $switchImageReads = [Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
    }
    try {
        if ($settings.FollowMode) {
            $target = if ($kind -eq 'SelectRuleProtection') { 'rule' } else { 'global' }
            $reserved = Invoke-ModeProtectionBroker status
            if (!$reserved.Resident -or !$reserved.ResidentVerified -or !$reserved.Held -or
                $reserved.Requested -cne $target -or $reserved.Mode -ceq $target -or
                (Get-VergeModePreference).Mode -cne $target) { throw 'Pending resident handoff changed.' }
            Assert-VergeMode (Get-ModeProtectionController) $target
        }
        switch ($kind) {
        'RecoverTun' { return (Restore-ManagedTun $expectedOriginal $settings.ConfirmedRecovery) }
        'CheckRuleCore' {
            $result.RulePlan = Get-RuleCorePlan -InspectOnly
            return $result
        }
        'PrepareRuleCore' {
            $result.RulePlan = Get-RuleCorePlan
            if ($expectedOriginal -cnotmatch '^[A-F0-9]{64}$' -or $result.RulePlan -cne $expectedOriginal) { throw 'The original core changed. Retry Rule protection.' }
            return $result
        }
        { $_ -in 'EnableManagedCore','RestoreOriginalCore','MaintainManagedCore' } {
            $maintenance = $kind -eq 'MaintainManagedCore'
            if ($maintenance -and ($settings.AutoMaintainCore -isnot [bool] -or !$settings.AutoMaintainCore -or $TrayWorkerState.Session)) {
                throw (T '未授权自动维护或全局保护仍在运行。' 'Maintenance was not authorized or Global is active.')
            }
            $swap = Invoke-ManagedCoreChange ($kind -ne 'RestoreOriginalCore') -Maintenance:$maintenance
            $result.CoreChange = $swap
            $result.Warning = $swap.Outcome -in 'RolledBack','RecoveryPending'
            $result.Message = switch ($swap.Outcome) {
                'Enabled' { T '配套核心已启用，同步联锁已验证。请按需要开启保护。' 'Managed core and interlock verified. Enable protection when needed.' }
                'Restored' { T '已恢复原核心，并核对模式及 TUN。' 'Original core, mode and TUN verified.' }
                'RolledBack' { T '切换未完成，原核心已恢复。' 'Switch failed. The original core was restored.' }
                default { T '无法确认回退，请核对临时阻断状态并恢复原核心。' 'Rollback unverified. Check the block and restore the original core.' }
            }
        }
        'ResidentOn' {
            $armed = Invoke-ModeProtectionBroker resident-on
            $result.ArmedMode = $armed.Mode
            if ($armed.Mode -eq 'rule') {
                $controller = Get-ModeProtectionController
                Assert-VergeMode $controller 'rule'
                $null = Invoke-MihomoPipeRequest $controller.Pipe '/clashkill-interlock' -Method POST -ExpectedCoreHash $controller.Hash
                $result.ClientMode = Assert-VergeMode $controller 'rule' -PassThru
            }
            if ($TrayWorkerState.Session -and ![ClashKillSwitch]::ResidentActive()) {
                # Rebind the previous settings. Never implicitly apply unsaved edits.
                $old = $TrayWorkerState.Session
                $slot = if ($old.ActiveSlot -eq 0) { 1 } else { 0 }
                $result.Started = Start-Protection $false $TrayWorkerState.Started.Effective $slot
                $TrayWorkerState.Started = $result.Started
                $TrayWorkerState.Session = $result.Started.Session
                $old.Dispose()
            }
            $result.ModeProtection = Invoke-ModeProtectionBroker status
            if ($armed.Mode -in 'rule','global' -and ($result.ModeProtection.Held -or
                !$result.ModeProtection.ProtectionReady -or !$result.ModeProtection.ResidentActive)) {
                throw (T '常驻已开启，但接管未确认。保持阻断，请检查 TUN 后重试。' 'Always-on handoff unverified. Traffic blocked. Check TUN and retry.')
            }
            $result.Message = T '常驻严格保护已开启。关闭模式保护后将断网待命。' 'Always-on enabled. Turning off mode protection keeps traffic blocked.'
        }
        'ResidentOff' {
            $null = Invoke-ModeProtectionBroker resident-off
            $result.ModeProtection = Invoke-ModeProtectionBroker status
            $result.Message = if ($result.ModeProtection.Held -or $result.ModeProtection.Mode -eq 'global') {
                T '常驻已关闭。若要恢复直连，还需单独关闭全局保护。' 'Always-on is off. Turn off Global separately for direct access.'
            } else { T '常驻严格保护已关闭。其他保护保持原状态。' 'Always-on protection disabled. Other protection settings are unchanged.' }
        }
        'Enable' {
            $managedManifest = Join-Path (Split-Path -Parent $script:SettingsPath) 'managed-core.sha256'
            $controller = $null
            if (Test-Path -LiteralPath $managedManifest -PathType Leaf) {
                $existingMode = Invoke-ModeProtectionBroker status
                if ($existingMode.Mode -eq 'rule') {
                    $result.ModeProtection = $existingMode
                    $result.Message = if ($existingMode.ProtectionReady -and !$existingMode.Held) {
                        T '正在使用规则保护。' 'Rule protection is selected.'
                    } else { T '规则保护未就绪，已保留阻断。' 'Rule protection not ready. Block retained.' }
                    return $result
                }
                if ($settings.PinUpstreamIps -and $settings.PacketLayerLock) {
                    try { $controller = Get-ModeProtectionController } catch {
                        if ($existingMode.Mode -eq 'global') { throw }
                        $result.Warning = $true
                        $result.Message = T '全局保护已开启。未确认同步联锁，托盘约每 9 秒核对本地模式和节点。' 'Global on. Interlock unverified. Local mode and node checked about every 9 s.'
                    }
                }
            }
            if ($controller) { Assert-VergeMode $controller 'global' }
            Save-KillSwitchSettings $settings
            $held = Enter-NamedMutex 'Global\ClashManualKillSwitch' 'The kill switch is already running.'
            try { $result.Started = Start-Protection $false $settings -1 }
            catch { Exit-NamedMutex $held; throw }
            $TrayWorkerState.Started = $result.Started
            $TrayWorkerState.Session = $result.Started.Session
            $TrayWorkerState.Lock = $held
            if ($controller) {
                $null = Invoke-ModeProtectionBroker stage -Mode global
                Assert-VergeMode $controller 'global'
                $null = Invoke-MihomoPipeRequest $controller.Pipe '/clashkill-interlock' -Method POST -ExpectedCoreHash $controller.Hash
                $result.ModeProtection = Invoke-ModeProtectionBroker status
            }
        }
        'Disable' {
            if ($expectedOriginal -ceq 'off') {
                $owner = Invoke-ModeProtectionBroker status
                if ($owner.Mode -isnot [string] -or $owner.Mode -cne 'off' -or $null -ne $owner.Requested) {
                    throw (T '保护模式已变化，未解除托盘会话。' 'Protection mode changed. Tray session kept.')
                }
            }
            try {
                if ($null -ne $TrayWorkerState.Session) { $TrayWorkerState.Session.Dispose() }
            } finally {
                $TrayWorkerState.Session = $null
                $TrayWorkerState.Started = $null
                $held = $TrayWorkerState.Lock
                $TrayWorkerState.Lock = $null
                Exit-NamedMutex $held
            }
        }
        'SelectRuleProtection' {
            $controller = $null
            if ($expectedOriginal) {
                if ($expectedOriginal -cnotmatch '^[A-F0-9]{64}$' -or $TrayWorkerState.Session) {
                    throw (T '切换条件已变化，现有保护保持不变。' 'Conditions changed. Existing protection was kept.')
                }
                $swap = Invoke-ManagedCoreChange $true -ExpectedOriginal $expectedOriginal
                $result.CoreChange = $swap
                if ($swap.Outcome -ne 'Enabled') {
                    $result.Warning = $true
                    $result.Message = if ($swap.Outcome -eq 'RolledBack') {
                        T '已恢复原核心。规则保护未开启，临时阻断保留，请重试或从托盘解除。' 'Original core restored. Rule is off. Retry or release the temporary block from the tray.'
                    } else {
                        T '回退未确认，规则保护未开启。请核对临时阻断状态，在防护选项恢复原核心。' 'Rollback unverified. Rule is off. Check the block and restore the original core in Protection Options.'
                    }
                    return $result
                }
                $controller = Get-ModeProtectionController
            } else {
                try { $controller = Get-ModeProtectionController }
                catch {
                    $null = Get-InstalledModeProtectionCore
                    if (!(Test-ModeCoreOffline)) {
                        $client = Get-ClientModeSnapshot
                        if ($client.Mode -eq 'rule' -and !$client.Interlock) {
                            throw (T '当前核心的联锁不可用，请重新选择规则保护以检查适配。' 'Rule was detected but interlock is unavailable. Select Rule again to check compatibility.')
                        }
                        throw (T '无法确认运行核心，请重新选择规则保护以检查适配。' 'Cannot verify the running core. Select Rule again to check compatibility.')
                    }
                }
            }
            if ($controller) {
                $currentPaths = Get-ManagedCorePaths
                if (!(Test-ManagedCorePair $currentPaths (Get-ManagedCoreRecord $currentPaths) $controller.Hash)) {
                    throw (T '客户端或原核心已变化，未交接保护。' 'Client or original core changed. Handoff stopped.')
                }
            }
            $switchMode = $null -ne $TrayWorkerState.Session -or $settings.SwitchVergeMode -eq $true
            if ($switchMode) {
                if (!$controller) { throw (T '正在切换保护，请先启动配套核心。' 'Start the managed core before switching.') }
                $controller = Switch-ManagedVergeMode $controller 'rule'
                if ($controller.HotSwitch) { $hotTarget = 'rule' }
            } else { $null = Invoke-ModeProtectionBroker stage -Mode rule }
            # The system service must own a verified packet hold before the old session is closed.
            try {
                if ($null -ne $TrayWorkerState.Session) { $TrayWorkerState.Session.Dispose() }
            } finally {
                $TrayWorkerState.Session = $null
                $TrayWorkerState.Started = $null
                $mutex = $TrayWorkerState.Lock
                $TrayWorkerState.Lock = $null
                Exit-NamedMutex $mutex
            }
            if ($controller) {
                $running = (Invoke-MihomoPipeRequest $controller.Pipe '/configs' -ExpectedCoreHash $controller.Hash) | ConvertFrom-Json
                if ($running.mode -eq 'rule' -and $running.tun.enable) {
                    $null = Invoke-MihomoPipeRequest $controller.Pipe '/clashkill-interlock' -Method POST -ExpectedCoreHash $controller.Hash
                }
            }
            if ($hotTarget) { try { $pendingAudit = [ClashKillSwitch]::BeginSwitchAudit() } catch {} }
            $result.ModeProtection = Invoke-ModeProtectionBroker status
            if ($hotTarget) {
                # Do not wait for diagnostics after sampling the final live owner, selection and TUN.
                & $readAudit
                $result.ClientMode = Assert-VergeMode $controller 'rule' -PassThru
            }
            $result.Message = if (!$controller) {
                T '已选择规则保护，网络保持断开。请启动受信核心并在 Clash Verge 使用规则模式。' 'Rule protection selected. The network stays blocked until the approved core starts in Rule mode.'
            } elseif ($result.ModeProtection.Held) {
                T '已选择规则保护，网络保持阻断。请确认 Clash Verge 已选择规则模式并开启 TUN。' 'Rule selected. Traffic remains blocked. Check Rule mode and TUN in Clash Verge.'
            } else {
                T '规则保护已启用。' 'Rule protection is active.'
            }
        }
        'SelectGlobalProtection' {
            if (!$settings.PinUpstreamIps -or !$settings.PacketLayerLock) {
                throw (T '请先启用上游固定和包层锁定，再从规则保护切回全局保护。' 'Enable upstream pinning and packet layer protection before returning to Global protection.')
            }
            $controller = Get-ModeProtectionController
            $controller = Switch-ManagedVergeMode $controller 'global'
            if ($controller.HotSwitch) { $hotTarget = 'global' }
            if ($null -eq $TrayWorkerState.Session) {
                Save-KillSwitchSettings $settings
                $mutex = Enter-NamedMutex 'Global\ClashManualKillSwitch' 'The kill switch is already running.'
                try { $result.Started = Start-Protection $false $settings -1 }
                catch { Exit-NamedMutex $mutex; throw }
                $TrayWorkerState.Started = $result.Started
                $TrayWorkerState.Session = $result.Started.Session
                $TrayWorkerState.Lock = $mutex
            } else {
                # A retry may still own the filters from before the Verge restart.
                & $replaceGlobal
            }
            # Confirm the existing mode only after WFP is installed. Never patch a hidden core mode.
            Assert-VergeMode $controller 'global'
            $null = Invoke-MihomoPipeRequest $controller.Pipe '/clashkill-interlock' -Method POST -ExpectedCoreHash $controller.Hash
            if ($hotTarget) { try { $pendingAudit = [ClashKillSwitch]::BeginSwitchAudit() } catch {} }
            $result.ModeProtection = Invoke-ModeProtectionBroker status
            if ($hotTarget) { & $readAudit }
            $result.ClientMode = Assert-VergeMode $controller 'global' -PassThru
            $result.Warning = [bool]$result.ModeProtection.Held
            $result.Message = if ($result.Warning) {
                T '全局网络闸仍闭合。请核对全局防护并重试。' 'The network remains blocked. Check Global protection and try again.'
            } else {
                T '全局保护已恢复。' 'Global protection is active.'
            }
        }
        'DisableManagedProtection' {
            $currentMode = Invoke-ModeProtectionBroker status
            if ($expectedOriginal -cnotin 'global','rule' -or $currentMode.Mode -cne $expectedOriginal -or
                $null -ne $currentMode.Requested -or ($expectedOriginal -ceq 'rule' -and $TrayWorkerState.Session)) {
                throw (T '保护状态已变化，请核对后重新确认。' 'Protection changed. Check status and confirm again.')
            }
            $result.ModeProtection = Invoke-ModeProtectionBroker off
            if ($currentMode.Claude) {
                try {
                    $controller = Get-ModeProtectionController
                    $null = Invoke-MihomoPipeRequest $controller.Pipe '/clashkill-interlock' -Method POST -ExpectedCoreHash $controller.Hash
                } catch {
                    $result.Warning = $true
                    $result.Message = T '已关闭模式保护。若 Claude 拦截仍存在，请在 Clash Verge 重载当前配置。' 'Mode protection is off. Reload the current Clash Verge profile if the Claude rules are still present.'
                }
            }
            if ($null -ne $TrayWorkerState.Session) {
                try { $TrayWorkerState.Session.Dispose() }
                finally {
                    $TrayWorkerState.Session = $null
                    $TrayWorkerState.Started = $null
                    $mutex = $TrayWorkerState.Lock
                    $TrayWorkerState.Lock = $null
                    Exit-NamedMutex $mutex
                }
            }
            if (!$result.Message) {
                $result.Message = if ($result.ModeProtection.Resident) { T '已关闭全局保护，常驻阻断仍在。' 'Global off. Always-on protection remains.' }
                    else { T '已关闭模式保护。' 'Mode protection is off.' }
            }
        }
        'Refresh' { & $replaceGlobal }
        'Validate' {
            Save-KillSwitchSettings $settings
            $res = Start-Protection $true $settings -1
            $res.Session.Dispose()
            $result.Message = T "校验通过。上游：$(Format-TrayUpstream $res.UpstreamSummary)" "Validation passed. Upstream: $($res.UpstreamSummary)"
        }
        'Probe' {
            if ($null -eq $TrayWorkerState.Session) {
                $result.Message = Invoke-ProtectionProbe $settings -Chinese:$script:IsZh
            } else {
                & curl.exe -q -4 --noproxy '*' --connect-timeout 2 --max-time 3 --silent --fail 'https://www.cloudflare.com/cdn-cgi/trace' | Out-Null
                $result.Warning = $LASTEXITCODE -ne 0
                $result.Message = if ($result.Warning) {
                    T "TUN HTTPS 探活失败（退出码 $LASTEXITCODE）。" "TUN HTTPS probe failed (exit code $LASTEXITCODE)."
                } else { T 'TUN HTTPS 探活正常。' 'TUN HTTPS probe passed.' }
            }
        }
    } } finally {
        if ($null -ne $switchImageReads) {
            foreach ($heldImage in $switchImageReads.Values) { $heldImage.Stream.Dispose() }
            $switchImageReads.Clear()
        }
    }
    if ($hotTarget -and (!$result.ModeProtection.ProtectionReady -or $result.ModeProtection.Held)) {
        throw (T '新保护尚未就绪，已保持阻断。请检查模式和 TUN 后重试。' 'New protection is not ready. Traffic stays blocked. Check mode and TUN, then retry.')
    }
    # The broker's off reply precedes disposal of the old dynamic TUN exceptions.
    # Return the status after the session closes instead of displaying that stale receipt.
    if ($kind -in 'Disable','DisableManagedProtection' -and
        ($result.ModeProtection.Resident -or [ClashKillSwitch]::ResidentHasObjects())) {
        $result.ModeProtection = Invoke-ModeProtectionBroker status
    }
    if ($kind -eq 'DisableManagedProtection') {
        if ($result.ModeProtection.Mode -cne 'off' -or $result.ModeProtection.Held) {
            $result.Warning = $true
            $result.Message = T '未确认解除，请检查当前阻断和常驻状态。' 'Release not confirmed. Check the current block and always-on status.'
        } elseif (!$result.Warning) {
            $result.Message = if ($result.ModeProtection.Resident) {
                T '模式保护已关闭，常驻限制仍在。请单独核对应用及外部限制。' 'Mode off. Always-on remains. Check app and external restrictions separately.'
            } else { T '模式保护已关闭。应用保护及外部限制未更改。' 'Mode off. App and external restrictions unchanged.' }
        }
    }
    if ($kind -ne 'Disable' -and !$hotTarget) { & $readAudit }
    $result
}

$actionTimer = [Windows.Forms.Timer]::new()
$actionTimer.Interval = 25
$ringDismissTimer = [Windows.Forms.Timer]::new()
$ringDismissTimer.Interval = 350
$ringDismissTimer.Add_Tick({
    $ringDismissTimer.Stop()
    Set-ProgressRingActive $false
})

function Set-ProgressRingActive([bool]$active) {
    $progressRing.Visible = $active
    $progressPctLabel.Visible = $active
    if ($active) {
        $progressLabel.Left = $progressPctLabel.Right + 3
    } else {
        $progressLabel.Left = $progressRing.Left
    }
    $progressLabel.Width = $form.ClientSize.Width - $progressRing.Left - $progressLabel.Left
}

function Prepare-ActivationHold {
    if (!$state.ActivationHold -and !$state.PreparedActivation) {
        # Open the dynamic session and roll back a dry run before the user requests protection.
        try { $state.PreparedActivation = [ClashKillSwitch]::HoldForModeTransition($true) }
        catch { $state.PreparedActivation = $null }
    }
}
function Enter-ActivationHold {
    if (!$state.ActivationHold) {
        if ($state.PreparedActivation) {
            try {
                $state.PreparedActivation.ArmPreparedHold()
                $state.ActivationHold = $state.PreparedActivation
            } finally { $state.PreparedActivation = $null }
        } else {
            $state.ActivationHold = [ClashKillSwitch]::HoldForModeTransition($false)
        }
    }
    if (!$state.ActivationHold.IsActivationHoldVerified()) {
        throw (T '无法确认临时阻断，已停止切换。' 'Cannot confirm the temporary block. Transition stopped.')
    }
}
function Exit-ActivationHold {
    $state.SignInWait = $null
    if ($null -ne $state.ActivationHold) {
        $state.ActivationHold.Dispose()
        $state.ActivationHold = $null
        $state.ActivationId = $null
        if ($workerState) { $workerState.ActivationHold = $null; $workerState.ActivationId = $null }
    }
}
function Start-ActivationGuard([string]$kind) {
    if ($kind -eq 'ResidentOn' -or ($state.Standby -and $kind -in 'Disable','DisableManagedProtection') -or
        $kind -in 'SelectRuleProtection','SelectGlobalProtection','RecoverTun' -or
        ($kind -eq 'Enable' -and ($state.Standby -or $state.ActivationHold -or
            ($chkPinUpstream.Checked -and $chkPacketLayer.Checked)))) {
        Enter-ActivationHold
        # A retry can reuse the same held WFP session, but never its prior completion.
        $state.ActivationId = [guid]::NewGuid().ToString('N')
        $workerState.ActivationHold = $state.ActivationHold
        $workerState.ActivationId = $state.ActivationId
    }
}
function Test-ActivationReplacement([string]$kind, $result) {
    $mode = $result.ModeProtection
    if ($kind -eq 'RecoverTun' -and ($result.RecoveredTun -isnot [bool] -or !$result.RecoveredTun -or
        $mode.Held -or $result.ClientMode.Mode -isnot [string] -or $mode.Mode -cne $result.ClientMode.Mode -or
        $result.ClientMode.Tun -isnot [bool] -or !$result.ClientMode.Tun -or
        $result.ClientMode.Interlock -isnot [bool] -or !$result.ClientMode.Interlock)) { return $false }
    if ($null -ne $mode) {
        if ($mode.Ok -isnot [bool] -or !$mode.Ok -or $mode.Held -isnot [bool] -or
            $mode.ProtectionReady -isnot [bool] -or $mode.Mode -isnot [string] -or
            $mode.Mode -notin 'rule','global' -or
            ($kind -eq 'SelectRuleProtection' -and $mode.Mode -ne 'rule') -or
            ($kind -eq 'SelectGlobalProtection' -and $mode.Mode -ne 'global') -or
            ($result.Started -and $mode.Mode -ne 'global')) { return $false }
        if ($mode.Held) { return (!$mode.ProtectionReady -and [ClashKillSwitch]::PersistentModeHoldVerified()) }
        if (!(Test-ActiveModeReceipt $mode $mode.Mode) -or [ClashKillSwitch]::ModeInterlockHasObjects() -or
            $mode.Resident -ne [ClashKillSwitch]::ResidentHasObjects()) { return $false }
        if ($mode.Resident) {
            if ($mode.Mode -ceq 'rule') { return [ClashKillSwitch]::ResidentRuleActive() }
            if (![ClashKillSwitch]::ResidentActive()) { return $false }
        }
        if ($mode.Mode -eq 'rule') {
            return ($mode.RuleBoundary -is [bool] -and $mode.RuleBoundary -and [ClashKillSwitch]::RuleBoundaryVerified())
        }
    } elseif ($kind -ne 'Enable') { return $false }
    $owner = $result.Started.Session
    if (!$owner -and $kind -eq 'SelectGlobalProtection') { $owner = $workerState.Session }
    return ($owner -is [ClashKillSwitch] -and $owner.OwnsGlobalPacketPolicy())
}
function Complete-ActivationHold([string]$kind, $result) {
    if ($kind -in 'ResidentOn','SelectGlobalProtection','SelectRuleProtection','RecoverTun' -or
        ($kind -eq 'Enable' -and ($state.ActivationHold -or $result.ActivationId))) {
        if (!$state.ActivationHold -or !$state.ActivationId -or $result.ActivationId -isnot [string] -or
            $result.ActivationId -cne $state.ActivationId -or !$state.ActivationHold.IsActivationHoldVerified()) {
            throw (T '切换回执已失效或无法确认临时阻断，请重试。' 'Stale handoff or unverified temporary block. Retry the transition.')
        }
    }
    if ($kind -in 'ResidentOn','ResidentOff') {
        $view = Get-ResidentView $result.ModeProtection $false
        $enable = $kind -eq 'ResidentOn'
        if (($enable -and ($view -notin 'Standby','Active' -or ![ClashKillSwitch]::ResidentVerified())) -or
            (!$enable -and ($view -ne 'Off' -or [ClashKillSwitch]::ResidentHasObjects()))) {
            throw (T '无法确认常驻保护状态，请检查服务。' 'Could not confirm always-on protection. Check the service.')
        }
        if ($enable) {
            # A verified floor can coexist with stray or missing temporary permits.
            # Recheck the actual requested handoff before retiring the outer block.
            $mode = $result.ModeProtection
            if ($result.ArmedMode -isnot [string] -or $mode.Mode -isnot [string] -or $mode.Mode -cne $result.ArmedMode) {
                throw (T '常驻接管期间模式已改变，已保留临时阻断。' 'Mode changed during handoff. Temporary block retained.')
            }
            $confirmed = $false
            if ($view -eq 'Active' -and (Test-ActiveModeReceipt $mode $mode.Mode)) {
                $confirmed = if ($mode.Mode -ceq 'rule') { [ClashKillSwitch]::ResidentRuleActive() }
                    else { [ClashKillSwitch]::ResidentActive() }
            } elseif ($view -eq 'Standby' -and $mode.Mode -is [string] -and $mode.Mode -ceq 'off' -and
                $mode.Held -is [bool] -and !$mode.Held -and $mode.ProtectionReady -is [bool] -and !$mode.ProtectionReady -and
                $mode.LegacySpecializedPolicy -is [bool] -and !$mode.LegacySpecializedPolicy -and !$mode.Claude -and
                $mode.RuleBoundary -is [bool] -and !$mode.RuleBoundary -and $mode.AwaitingGlobal -is [bool] -and !$mode.AwaitingGlobal -and
                $null -eq $mode.Requested -and
                (($mode -is [Collections.IDictionary] -and $mode.Contains('Requested')) -or
                 ($mode -isnot [Collections.IDictionary] -and $mode.PSObject.Properties['Requested']))) {
                # An independent tray Global session may already own the mirror while the broker mode is off.
                $confirmed = if ($workerState.Session) {
                    $workerState.Session.OwnsGlobalPacketPolicy() -and [ClashKillSwitch]::ResidentActive()
                } else { [ClashKillSwitch]::ResidentStandbyMatches($true) }
            }
            if (!$confirmed) { throw (T '无法确认常驻接管，已保留临时阻断。' 'Always-on handoff unverified. Temporary block retained.') }
            $state.Standby = $false
            Exit-ActivationHold
        }
        return
    }
    if (!$state.ActivationHold) { return }
    if ($kind -in 'Disable','DisableManagedProtection') {
        if ($state.Standby) { Enter-ActivationHold }
        return
    }
    if ($kind -in 'Enable','SelectGlobalProtection','SelectRuleProtection','RecoverTun') {
        if (!(Test-ActivationReplacement $kind $result)) {
            throw (T '无法确认保护接管，未解除临时阻断。' 'No verified replacement. Temporary block retained.')
        }
        Exit-ActivationHold
    }
}
function Queue-UiAction([string]$kind, [string]$caption, [string]$expectedOriginal = '', [switch]$SwitchVergeMode, [switch]$FollowMode, $ConfirmedRecovery = $null) {
    if ($null -ne $pendingAction.Pipeline) { return }
    $pipeline = $null
    try {
        if ($kind -in 'Enable','Disable','DisableManagedProtection','SelectGlobalProtection','SelectRuleProtection','ResidentOn','ResidentOff') { $state.SignInWait = $null }
        Start-ActivationGuard $kind
        $settings = if ($FollowMode) { Get-KillSwitchSettings } else { Get-UiSelectedSettings }
        if ($kind -eq 'RecoverTun' -and $null -ne $ConfirmedRecovery) { $settings.ConfirmedRecovery = $ConfirmedRecovery }
        if ($FollowMode) { $settings.FollowMode = $true }
        if ($SwitchVergeMode) { $settings.SwitchVergeMode = $true }
        if ($state.ModeProtection.Resident -and $kind -in 'Enable','SelectGlobalProtection','Refresh' -and !(Test-ResidentSettings $settings)) {
            throw (T '常驻严格保护要求锁定上游 IP、启用包层锁定并关闭局域网直连。' 'Always-on requires upstream pinning, packet locking and LAN bypass off.')
        }
        if (($state.ActivationHold -or $state.Standby) -and $kind -in 'Enable','Refresh' -and (!$settings.PacketLayerLock -or !$settings.PinUpstreamIps)) {
            throw (T '请先启用上游 IP 固定和包层锁定。' 'Enable upstream pinning and packet-layer protection first.')
        }
        $pipeline = [PowerShell]::Create()
        $pipeline.Runspace = Get-TrayWorker
        [void]$pipeline.AddScript($runWorkerAction.ToString(), $true).AddArgument($kind).AddArgument($settings).AddArgument($expectedOriginal)
        $async = $pipeline.BeginInvoke()
    } catch {
        $startFailure = $_.Exception.Message
        if ($pipeline) { $pipeline.Dispose() }
        Update-TrayState
        Close-IdleTrayWorker
        if ($state.ActivationHold) { $startFailure += T ' 请查看阻断状态，重试或从托盘菜单解除阻断。' ' Check the block status. Retry or release it from the tray.' }
        [void][Windows.Forms.MessageBox]::Show($startFailure, $appName, 'OK', 'Error')
        return
    }
    $ringDismissTimer.Stop()
    $pendingAction.Pipeline = $pipeline
    $pendingAction.Async = $async
    $pendingAction.Kind = $kind
    $pendingAction.Settings = $settings
    $modeRead.Generation++
    Update-TrayState
    $progressLabel.ForeColor = $textPrimary
    $progressLabel.Visible = $true
    $script:ProgressPercent = 8.0
    $progressPctLabel.Text = '8%'
    Set-ProgressRingActive $true
    Show-ActionStage $caption
    $actionTimer.Start()
}

function Start-RulePlan([string]$plan) {
    if ($plan -in 'Ready','Offline') {
        Queue-UiAction 'SelectRuleProtection' (T '正在交接到规则保护…' 'Switching to Rule protection...')
        return
    }
    if ($plan -cnotmatch '^[A-F0-9]{64}$' -or $state.Session -or $state.Standby -or
        $state.CoreRecoveryHold -or $state.ModeTransitionHold) {
        [void][Windows.Forms.MessageBox]::Show($form,(T '无法安全切换核心，请先检查现有保护和核心状态。' 'Cannot switch safely. Check existing protection and core status.'),$appName,'OK','Warning')
        return
    }
    if (!$chkAutoMaintainCore.Checked -or ($script:allowCoreUpdates -is [bool] -and !$script:allowCoreUpdates)) {
        $copy = T '规则保护需要配套核心。允许本次按需下载经签名核验的配套核心，备份原核心并切换吗？程序会短暂阻断联网、重启 Clash Verge，核验后继续规则保护。失败会尝试回退。请在电脑前操作，远程连接可能中断。此操作不会开启自动维护。' 'Allow a one-time signed core download if needed and switch for Rule protection? This backs up the original, blocks traffic, restarts Clash Verge and verifies the core before continuing. A failed switch attempts rollback. Remote access may disconnect. Auto-maintenance stays off.'
        $state.CorePromptOpen = $true
        try { $allowed = [Windows.Forms.MessageBox]::Show($form,$copy,$modeBtn.Text,'YesNo','Warning','Button2') -eq 'Yes' }
        finally { $state.CorePromptOpen = $false }
        if (!$allowed) {
            $state.LastResult = T '已取消，未更换核心或修改保护。' 'Cancelled. Core and protection unchanged.'
            Show-ActionStage $state.LastResult
            return
        }
    }
    Queue-UiAction 'PrepareRuleCore' (T '正在核验版本，按需下载已签名的配套核心…' 'Verifying the version and fetching a signed core if needed...') $plan
}

# Require consecutive Windows failures while the live AND saved Verge
# preferences request TUN. A transient observation must not restart anything.
function Get-ResidentHandoff($snapshot) {
    $policy = $snapshot.Policy
    $client = $snapshot.Client
    if ($snapshot.Unavailable -or $snapshot.CoreCompatibility -cne 'Ready' -or
        $state.Exiting -or $pendingAction.Pipeline -or $state.CorePromptOpen -or $state.Standby -or
        $state.ActivationHold -or $state.CoreRecoveryHold -or $MihomoConfig -or
        $policy.Ok -isnot [bool] -or !$policy.Ok -or $policy.LegacySpecializedPolicy -or
        $policy.Held -isnot [bool] -or !$policy.Held -or $policy.ProtectionReady -isnot [bool] -or $policy.ProtectionReady -or
        (Get-ResidentView $policy $false) -notin 'Standby','Active' -or
        $policy.ResidentActive -ne ($policy.Mode -ceq 'global') -or
        $policy.Mode -cnotin 'rule','global' -or $policy.Requested -isnot [string] -or
        $policy.Requested -cnotin 'rule','global' -or $policy.Mode -ceq $policy.Requested -or
        $client.Mode -cne $policy.Requested -or $client.Tun -isnot [bool] -or !$client.Tun -or
        $client.Interlock -isnot [bool] -or !$client.Interlock -or $client.TunUnverified) { return }
    return $policy.Requested
}
function Test-TunRecoveryDue($snapshot, [switch]$Manual) {
    if (!$Manual -and $localRead.Kind -eq 'Repair' -and ($localRead.Pipeline -or $localRead.Prompt)) { return $false }
    $policy = $snapshot.Policy
    $client = $snapshot.Client
    $now = [datetime]::UtcNow
    $globalOwner = ($workerState.Session -and $workerState.Started.Effective.PinUpstreamIps -and
        $workerState.Started.Effective.PacketLayerLock -and $workerState.Started.UpstreamFingerprint)
    if ($state.Exiting -or $pendingAction.Pipeline -or $state.CorePromptOpen -or $state.ActivationHold -or
        $state.CoreRecoveryHold -or $state.ModeTransitionHold -or $state.Standby -or $MihomoConfig -or
        $snapshot.Unavailable -isnot [bool] -or $snapshot.Unavailable -or
        $snapshot.CoreCompatibility -isnot [string] -or $snapshot.CoreCompatibility -cne 'Ready' -or
        $client.Mode -isnot [string] -or !(Test-ActiveModeReceipt $policy $client.Mode) -or
        ($policy.Mode -eq 'rule' -and $workerState.Session) -or
        ($policy.Mode -eq 'global' -and !$globalOwner) -or
        $client.Interlock -isnot [bool] -or !$client.Interlock -or
        $client.TunUnverified -isnot [bool] -or !$client.TunUnverified -or
        $client.Tun -isnot [bool] -or $client.Tun -or
        $snapshot.TunRecoveryRequested -isnot [bool] -or !$snapshot.TunRecoveryRequested) {
        if ($Manual) { return $false }
        $state.TunFailureMode = $null
        # Invalid snapshots cannot clear a previous cancellation or retry guard.
        if ($snapshot.Unavailable -is [bool] -and !$snapshot.Unavailable -and
            $policy.Ok -is [bool] -and $policy.Ok -and $policy.Held -is [bool] -and !$policy.Held -and
            (($policy.Mode -is [string] -and $policy.Mode -ceq 'off') -or
             ($client.Tun -is [bool] -and $client.Tun -and $client.TunUnverified -is [bool] -and !$client.TunUnverified))) {
            $state.TunFailureAttempted = $false
        }
        return $false
    }
    if ($Manual) { return $true }
    if ($state.TunFailureMode -cne $policy.Mode -or ($now - $state.TunFailureSince).TotalSeconds -gt 30) {
        $state.TunFailureMode = $policy.Mode
        $state.TunFailureSince = $now
        return $false
    }
    if (($now - $state.TunFailureSince).TotalSeconds -lt 2 -or $state.TunFailureAttempted -or
        ($state.TunRetryAfter -and $now -lt $state.TunRetryAfter)) { return $false }
    $state.TunFailureAttempted = $true
    $state.TunRetryAfter = $now.AddMinutes(5)
    return $true
}

function Test-CoreMaintenanceDue($snapshot) {
    $policy = $snapshot.Policy
    return ($chkAutoMaintainCore.Checked -and $snapshot.CoreCompatibility -eq 'Changed' -and
        !$state.MaintenanceAttempted -and !$state.CorePromptOpen -and !$state.Exiting -and !$pendingAction.Pipeline -and
        !$state.Session -and !$state.ActivationHold -and !$state.CoreRecoveryHold -and !$state.ModeTransitionHold -and !$state.Standby -and
        !$snapshot.Unavailable -and $policy.Ok -is [bool] -and $policy.Ok -and $policy.Mode -eq 'off' -and
        $policy.Held -is [bool] -and !$policy.Held -and $policy.Resident -is [bool] -and !$policy.Resident -and
        $policy.RuleBoundary -is [bool] -and !$policy.RuleBoundary -and !$policy.ProtectionReady -and !$policy.LegacySpecializedPolicy)
}

$actionTimer.Add_Tick({
    if ($progressRing.Visible -and !$pendingAction.Async.IsCompleted) {
        $progressRing.Step(12)
        if ($script:ProgressPercent -lt 92.0) {
            $script:ProgressPercent += [Math]::Max(0.35, (92.0 - $script:ProgressPercent) * 0.045)
            $progressPctLabel.Text = ("{0}%" -f [int][Math]::Floor($script:ProgressPercent))
        }
    }
    if (!$pendingAction.Async.IsCompleted) { return }
    $actionTimer.Stop()
    $pipeline = $pendingAction.Pipeline
    $kind = $pendingAction.Kind
    $result = $null
    $failure = $null
    try {
        $result = Get-CompletedTrayAction $pipeline $pendingAction.Async
        if ($result.CoreChange) {
            $modeRead.Generation++
            $state.RefreshCore = $true
            if ($result.CoreChange.Hold) {
                $existing = $state.ActivationHold
                if ($existing -and $existing.IsActivationHoldVerified()) {
                    $result.CoreChange.Hold.Dispose()
                } else {
                    $state.ActivationHold = $result.CoreChange.Hold
                    if ($existing -and $state.ActivationHold.IsActivationHoldVerified()) { $existing.Dispose() }
                }
                $state.CoreRecoveryHold = $true
            } elseif ($state.CoreRecoveryHold -and $kind -eq 'RestoreOriginalCore' -and $result.CoreChange.Outcome -in 'Restored','RolledBack') {
                if (!$state.Standby) { Exit-ActivationHold }
                $state.CoreRecoveryHold = $false
            }
            $state.CoreCompatibility = switch ($result.CoreChange.Outcome) {
                'Enabled' { 'Ready' }
                'RecoveryPending' { 'RecoveryPending' }
                default { 'Stock' }
            }
            if ($result.Warning) {
                $detail = "$($result.Message) $($result.CoreChange.Reason) $($result.CoreChange.RecoveryReason)".Trim()
                [void][Windows.Forms.MessageBox]::Show($form,$detail,$appName,'OK','Warning')
            }
        }
        if ($kind -ne 'SelectRuleProtection' -or !$result.CoreChange -or $result.CoreChange.Outcome -eq 'Enabled') {
            Complete-ActivationHold $kind $result
        }
        if ($result.Started) { Resume-ModeTransitionNetwork }
        if ($result.ModeProtection) { $state.ModeProtection = $result.ModeProtection; $state.ModeUnavailable = $false }
        if ($result.ClientMode) { $state.ClientMode = $result.ClientMode }
        if ($result.Audit) { $state.AuditSummary = $result.Audit }
    } catch {
        $failure = $_.Exception.Message
        if ($kind -in 'ResidentOn','ResidentOff' -or ($state.ModeProtection.Resident -and $kind -in 'Disable','DisableManagedProtection')) { $state.ModeUnavailable = $true }
        if ($state.ActivationHold) { $failure += T ' 请查看阻断状态，重试或从托盘菜单解除阻断。' ' Check the block status. Retry or release it from the tray.' }
    } finally {
        Sync-GlobalSession
        if ($null -eq $state.Session) {
            try { Resume-ModeTransitionNetwork } catch { $failure = $_.Exception.Message }
        }
        $pipeline.Dispose()
        $pendingAction.Pipeline = $null
        $pendingAction.Async = $null
        if (!$state.Session) { Prepare-ActivationHold }
        if ($failure) { Close-IdleTrayWorker } else { Close-IdleTrayWorker $result }
        if ($null -eq $state.Session) { Close-IdleDriftWatcher }
        $tunTimer.Enabled = $null -ne $state.Session
        if ($failure) {
            Set-ProgressRingActive $false
            $progressLabel.ForeColor = $errRed
            $state.LastResult = T "操作失败：$failure" "Operation failed: $failure"
            Show-ActionStage $state.LastResult
        } elseif ($kind -in 'CheckRuleCore','PrepareRuleCore') {
            Set-ProgressRingActive $false
        } else {
            $progressPctLabel.Text = '100%'
            $message = switch ($kind) {
                'Enable' {
                    if ($result.Message) { $result.Message }
                    else { T '已开启保护。' 'Protection enabled.' }
                }
                'Disable' { if ($state.ModeProtection.Resident) { T '已关闭全局保护，常驻阻断仍在。' 'Global off. Always-on protection remains.' } else { T '托盘全局会话已关闭。应用保护及外部限制未更改。' 'Tray Global session closed. App and external restrictions unchanged.' } }
                'Refresh' { T '已应用设置并刷新节点。' 'Settings applied and node refreshed.' }
                'Audit' { T '已更新子层巡检。' 'WFP sublayer audit updated.' }
                default { ($result.Message -replace '\r?\n', '  ') }
            }
            if ($result.Warning) { $progressLabel.ForeColor = $warnAmber } else { $progressLabel.ForeColor = $textMuted }
            $state.LastResult = $message
            Show-ActionStage $state.LastResult
            $ringDismissTimer.Start()
        }
        Update-TrayState
    }
    if ($kind -eq 'RestoreOriginalCore' -and $state.MaintenanceToken) {
        Complete-MaintenanceRequest (!$failure -and $result.CoreChange.Outcome -eq 'Restored' -and
            !$state.CoreRecoveryHold -and !$state.ActivationHold -and !$state.Session)
    }
    if ($failure -and $kind -eq 'RecoverTun') {
        $trayIcon.ShowBalloonTip(4500, $appName, (T 'TUN 自动恢复未完成。请核对节点、TUN 和防护状态后重试。' 'TUN recovery incomplete. Verify proxy, TUN and protection, then retry.'), 'Warning')
    } elseif ($failure -and $kind -eq 'MaintainManagedCore' -and !$state.CoreRecoveryHold) {
        $state.NextCoreRetry = [datetime]::UtcNow.AddHours(6)
        $trayIcon.ShowBalloonTip(4500, $appName, $state.LastResult, 'Warning')
    } elseif ($failure) {
        [void][Windows.Forms.MessageBox]::Show($failure, $appName, 'OK', 'Error')
    } elseif ($kind -eq 'CheckRuleCore') {
        Start-RulePlan $result.RulePlan
    } elseif ($kind -eq 'PrepareRuleCore') {
        Queue-UiAction 'SelectRuleProtection' (T '正在适配核心并开启规则保护…' 'Adapting core and enabling Rule protection...') $result.RulePlan
    }
})

$residentSwitch.Add_Click({
    if ($pendingAction.Pipeline) { return }
    $view = Get-ResidentView $state.ModeProtection $state.ModeUnavailable
    if ($view -eq 'Unknown') { return }
    $on = $view -eq 'Off'
    if ($on -and (!(Test-ResidentSettings (Get-UiSelectedSettings)) -or ($state.Session -and !(Test-ResidentSettings $state.ActiveSettings)))) {
        [void][Windows.Forms.MessageBox]::Show($form,(T '请在「防护选项」锁定上游 IP、启用包层锁定、关闭局域网直连，然后应用更改。' 'In Options, enable upstream pinning and packet locking, turn off LAN bypass and apply changes.'),$appName,'OK','Warning')
        return
    }
    $prompt = if ($on) {
        T '开启后会限制整机联网，可能中断远程连接。规则与全局保护会跟随 Clash 切换。规则中的 DIRECT 会使用直连地址。关闭模式保护或重启后会断网待命。请先暂停敏感传输。是否开启？' 'This can interrupt remote access. Protection follows Rule and Global in Clash. DIRECT rules use your direct address. Disabling mode protection or rebooting keeps traffic blocked. Pause sensitive transfers first. Enable now?'
    } else {
        T '关闭常驻严格保护可能立即恢复直连，重启后也不再由常驻规则阻断。其他保护保持原状。确定关闭吗？' 'Direct connections may resume immediately. The always-on block will no longer apply at startup. Other protections remain unchanged. Turn it off?'
    }
    if ([Windows.Forms.MessageBox]::Show($form,$prompt,$residentSwitch.Text,'YesNo','Warning','Button2') -ne 'Yes') { return }
    if ($on) { Queue-UiAction 'ResidentOn' (T '正在安装并核验常驻规则…' 'Installing and verifying always-on filters...') }
    else { Queue-UiAction 'ResidentOff' (T '正在解除常驻阻断…' 'Releasing always-on filters...') }
})

function Request-ProtectionRelease([ValidateSet('global','rule','session')][string]$target) {
    if ($pendingAction.Pipeline -or $state.Exiting -or $state.CorePromptOpen -or $localRead.Prompt) { return }
    $session = $state.Session
    if ($target -eq 'session' -and $managedModeInstalled -and ($state.ModeUnavailable -or
        $state.ModeProtection.Mode -cne 'off' -or $null -ne $state.ModeProtection.Requested)) {
        Show-ActionStage (T '请先核对服务和模式，未解除托盘会话。' 'Check service and mode first. Tray session kept.')
        return
    }
    $scope = switch ($target) {
        'rule' { T '规则模式保护' 'Rule protection' }
        'global' { T '全局模式保护及对应托盘会话' 'Global protection and its tray session' }
        'session' { T '本次托盘全局会话' 'this tray Global session' }
    }
    $text = T "将解除$scope。直连可能立即暴露真实 IP。常驻、应用保护和其他软件的限制仍需分别核对，可能仍无法联网。确定解除吗？" "Release $scope? Direct traffic may immediately expose your real IP. Always-on, app protection and other software can still restrict access. Verify them separately."
    $generation = $modeRead.Generation
    $state.CorePromptOpen = $true
    try { $yes = Confirm-ProtectionChange $text (T '解除保护' 'Release protection') }
    finally { $state.CorePromptOpen = $false }
    if (!$yes -or $state.Exiting -or $pendingAction.Pipeline -or $generation -ne $modeRead.Generation -or
        ![object]::ReferenceEquals($session,$state.Session)) { return }
    if ($target -eq 'session') {
        if ($session -and !$state.ModeUnavailable -and $state.ModeProtection.Mode -notin 'global','rule' -and
            (!$managedModeInstalled -or ($state.ModeProtection.Mode -ceq 'off' -and $null -eq $state.ModeProtection.Requested))) {
            $expected = if ($managedModeInstalled) { 'off' } else { '' }
            Queue-UiAction 'Disable' (T '正在关闭托盘全局会话…' 'Closing the tray Global session...') $expected
        }
    } elseif (!$state.ModeUnavailable -and $state.ModeProtection.Mode -ceq $target) {
        Queue-UiAction 'DisableManagedProtection' (T '正在关闭模式保护…' 'Turning off mode protection...') $target
    }
}

$toggleAction = {
    if ($state.ModeProtection -and $state.ModeProtection.Mode -in 'global','rule') {
        Request-ProtectionRelease $state.ModeProtection.Mode
        return
    }
    if (!$state.Session -and $state.ClientMode.Mode -eq 'rule' -and $state.CoreCompatibility -eq 'Ready') {
        Request-ProtectionSwitch 'global'
        return
    }
    if ($null -eq $state.Session) { Queue-UiAction 'Enable' (T '正在检查 TUN、解析节点并安装规则…' 'Checking TUN, resolving node & installing WFP filters...') }
    else { Request-ProtectionRelease 'session' }
}
$refreshAction = {
    if ($null -ne $state.Session) { Queue-UiAction 'Refresh' (T '正在解析节点并更新规则…' 'Resolving node & refreshing WFP filters...') }
}
$armItem.Add_Click({
    if ($pendingAction.Pipeline) { return }
    try {
        if ($state.ActivationHold) {
            if ([Windows.Forms.MessageBox]::Show((T '解除阻断可能恢复直连。是否继续？' 'Releasing this block may restore direct connections. Continue?'),$appName,'YesNo','Warning','Button2') -ne 'Yes') { return }
            Exit-ActivationHold
            $state.Standby = $false
        } elseif ($state.Standby) {
            $state.Standby = $false
        } else {
            $warning = T '待命期间将阻断整机外网，包括远程连接。保护关闭时立即阻断，保护运行时将在下次关闭前阻断。退出托盘会解除待命。是否继续？' 'Standby blocks external traffic including remote access, immediately if protection is off or before it is turned off. Exiting the tray ends standby. Continue?'
            if ([Windows.Forms.MessageBox]::Show($warning,$appName,'YesNo','Warning','Button2') -ne 'Yes') { return }
            if (!$state.Session -and !($state.ModeProtection -and $state.ModeProtection.Mode -in 'global','rule')) { Enter-ActivationHold }
            $state.Standby = $true
        }
        Prepare-ActivationHold
    } catch { [void][Windows.Forms.MessageBox]::Show($_.Exception.Message,$appName,'OK','Error') }
    Update-TrayState
})
$toggleBtn.Add_Click($toggleAction)
$toggleItem.Add_Click($toggleAction)
$applyBtn.Add_Click($refreshAction)
$applyItem.Add_Click($refreshAction)
$chkAutoMaintainCore.Add_Click({
    if ($pendingAction.Pipeline) { return }
    $legacy = $chkAutoMaintainCore.Checked -and !$script:allowCoreUpdates
    $enable = !$chkAutoMaintainCore.Checked
    if ($legacy) {
        $prompt = T '自动维护目前仅限同版。是否允许本程序升级后同步更新配套核心，并在 Clash Verge 升级后下载已签名的兼容核心？仅在保护空闲时切换。这会短时断网并重启 Clash Verge。选择“否”关闭自动维护，“取消”保留仅同版模式。' 'Sync the bundled core after app upgrades and allow signed downloads after Clash Verge upgrades? Switching when idle restarts Clash Verge and interrupts networking. No disables maintenance. Cancel keeps same-build maintenance.'
        $state.CorePromptOpen = $true
        try { $choice = [Windows.Forms.MessageBox]::Show($form,$prompt,$chkAutoMaintainCore.Text,'YesNoCancel','Warning','Button3') }
        finally { $state.CorePromptOpen = $false }
        if ($choice -eq 'Cancel') { return }
        $enable = $choice -eq 'Yes'
    } elseif ($enable) {
        $copy = T '经常使用规则保护时建议开启。本程序升级后同步更新已启用的配套核心，Clash Verge 更新后按需下载签名核验通过的匹配核心。仅在保护空闲且原版验证通过时切换。切换会短暂断网并重启 Clash Verge，远程连接可能中断。未知版本不更换。现在授权吗？' 'Recommended for frequent Rule use. Keep the managed core in sync with app upgrades and download signed builds for Verge updates when protection is idle? This briefly blocks traffic and restarts Clash Verge. Remote access may disconnect. Unsupported versions are skipped.'
        $state.CorePromptOpen = $true
        try { $allowed = [Windows.Forms.MessageBox]::Show($form,$copy,$chkAutoMaintainCore.Text,'YesNo','Warning','Button2') -eq 'Yes' }
        finally { $state.CorePromptOpen = $false }
        if (!$allowed) { return }
    }
    try {
        $preferences = Get-KillSwitchSettings
        $preferences.AutoMaintainCore = $enable
        $preferences.AllowCoreUpdates = $enable
        Save-KillSwitchSettings $preferences
        $script:allowCoreUpdates = $enable
        $chkAutoMaintainCore.Text = T '自动维护配套核心' 'Auto-maintain core'
        $chkAutoMaintainCore.Checked = $enable
        $state.MaintenanceAttempted = $false
        $state.RefreshCore = $true
        $modeRead.Generation++
        $state.LastResult = if ($enable) { T '已授权自动维护配套核心。' 'Automatic core maintenance authorized.' }
            else { T '自动维护已关闭，当前核心保持不变。' 'Auto-maintenance off. Current core unchanged.' }
        Show-ActionStage $state.LastResult
    } catch {
        [void][Windows.Forms.MessageBox]::Show($form,(T '自动维护设置保存失败，原设置保持不变。' 'Could not save auto-maintenance. Previous setting kept.'),$appName,'OK','Error')
    }
})
$coreSwitchBtn.Add_Click({
    if ($pendingAction.Pipeline) { return }
    if ($state.ActivationHold -and !$state.CoreRecoveryHold) {
        [void][Windows.Forms.MessageBox]::Show($form,(T '请先结束当前的网络待命操作，再更换配套核心。' 'Finish the current standby operation before changing cores.'),$appName,'OK','Information')
        return
    }
    $restore = $state.CoreRecoveryHold -or $state.CoreCompatibility -in 'Ready','RecoveryPending'
    $copy = if ($restore) {
        T '恢复之前保存的原核心。Clash Verge 和 TUN 会短暂重启。若官方更新已经替换原核心，程序会停止，不会覆盖更新。是否继续？' 'Restore the saved original core. Clash Verge and TUN will restart briefly. An official update will not be overwritten. Continue?'
    } else {
        T "配套核心让 Clash 切换模式时可以与 Kill Switch 同步交接规则。需要使用规则保护，或经常切换 Clash 模式时建议开启。`r`n`r`n内置支持 Clash Verge Rev 2.6.0，其他版本须下载项目签名核准的匹配核心。请先关闭敏感应用及全局、规则和常驻保护，并在电脑前操作。切换会短暂阻断联网，失败会尝试恢复原核心。Clash 更新后会检查兼容性。现在切换？" "The managed core enables synchronized protection during Clash mode changes. Use it for Rule protection or if you switch modes frequently.`r`n`r`nBuilt in for Clash Verge Rev 2.6.0. Other builds require a matching signed download. Close sensitive apps and turn off Global, Rule and always-on protection first. Use locally. This briefly blocks connectivity and restores the previous core if switching fails. Updates are checked automatically. Switch now?"
    }
    $state.CorePromptOpen = $true
    try { $allowed = [Windows.Forms.MessageBox]::Show($form,$copy,$coreSwitchBtn.Text,'YesNo','Warning','Button2') -eq 'Yes' }
    finally { $state.CorePromptOpen = $false }
    if (!$allowed) { return }
    $kind = if ($restore) {'RestoreOriginalCore'} else {'EnableManagedCore'}
    Queue-UiAction $kind (T '正在切换并核验核心…' 'Switching and verifying the core...')
})
$optionsApplyBtn.Add_Click({
    Save-UiPreferences
    if ($null -ne $state.Session) {
        Queue-UiAction 'Refresh' (T '正在解析节点并更新规则…' 'Resolving node & refreshing WFP filters...')
    } else {
        $progressLabel.ForeColor = $okGreen
        $state.LastResult = T '防护选项已保存（将在下次开启保护时生效）。' 'Options saved (will apply when protection is enabled).'
        Show-ActionStage $state.LastResult
        Update-TrayState
    }
})
function Request-ProtectionSwitch([string]$target) {
    if ($pendingAction.Pipeline -or $state.ModeUnavailable -or $state.CoreRecoveryHold) { return }
    if ($state.CoreCompatibility -ne 'Ready' -or !$state.ClientMode.Interlock -or !$state.ClientMode.Tun) {
        $state.RefreshCore = $true
        $notice = T '自动切换需要配套核心和 TUN。已保留当前保护。请检查 TUN 和「防护选项」中的配套核心状态。' 'Automatic switching requires the managed core and TUN. Current protection is unchanged. Check TUN and the core in Protection Options.'
        [void][Windows.Forms.MessageBox]::Show($form,$notice,$appName,'OK','Warning')
        return
    }
    $toGlobal = $target -eq 'global'
    if ($toGlobal -and (!$chkPinUpstream.Checked -or !$chkPacketLayer.Checked)) {
        [void][Windows.Forms.MessageBox]::Show($form,(T '请在防护选项开启上游 IP 锁定和包层拦截。现有保护保持不变。' 'Enable upstream IP pinning and packet lock first. Current protection is unchanged.'),$appName,'OK','Warning')
        return
    }
    $title = if ($toGlobal) { T '切换到全局保护' 'Switch to Global' } else { T '切换到规则保护' 'Switch to Rule' }
    $notice = T '切换时将暂时断网，通过 Clash Verge 托盘更改模式并关闭旧连接。不会重启客户端、服务或核心。节点和新保护核验通过后才恢复联网，失败时保持阻断。继续吗？' 'Switch through the Verge tray without restarting the app, service or core? Traffic is blocked and existing connections are closed. Access resumes only after the node and new protection are verified.'
    if ([Windows.Forms.MessageBox]::Show($form,$notice,$title,'YesNo','Warning','Button2') -ne 'Yes') { return }
    if ($toGlobal) {
        Queue-UiAction 'SelectGlobalProtection' (T '正在阻断联网并切换到全局保护…' 'Blocking traffic and switching to Global...')
    } else {
        Queue-UiAction 'SelectRuleProtection' (T '正在阻断联网并切换到规则保护…' 'Blocking traffic and switching to Rule...') -SwitchVergeMode
    }
}
$modeBtn.Add_Click({
    if ($pendingAction.Pipeline) { return }
    if ($state.ModeProtection.Mode -eq 'rule') { Request-ProtectionSwitch 'global'; return }
    if ($state.Session -or $state.ModeProtection.Mode -eq 'global' -or
        ($state.ClientMode.Mode -eq 'global' -and $state.CoreCompatibility -eq 'Ready')) { Request-ProtectionSwitch 'rule'; return }
    if ($state.CoreCompatibility -eq 'Ready' -and $state.ClientMode.Interlock -and !$state.CoreRecoveryHold) { Start-RulePlan 'Ready' }
    else { Queue-UiAction 'CheckRuleCore' (T '正在检查规则保护所需的核心…' 'Checking the core for Rule protection...') }
})
$retryModeBtn.Add_Click({
    if ($state.ModeProtection.Mode -in 'global','rule') { Request-ProtectionSwitch $state.ModeProtection.Mode }
})
$validateBtn.Add_Click({ Queue-UiAction 'Validate' (T '正在校验规则…' 'Validating WFP filters...') })
$probeBtn.Add_Click({ Queue-UiAction 'Probe' (T '正在检查 HTTPS 连通性…' 'Probing HTTPS connectivity...') })
$probeItem.Add_Click({ & $showWindow; $tabs.SelectedTab = $diagnosticsPage; Queue-UiAction 'Probe' (T '正在检查 HTTPS 连通性…' 'Probing HTTPS connectivity...') })
$auditBtn.Add_Click({ Queue-UiAction 'Audit' (T '正在读取防火墙子层…' 'Auditing WFP sublayers...') })
$openItem.Add_Click($showWindow)
$trayIcon.Add_DoubleClick($showWindow)
$trayIcon.Add_MouseClick({
    param($sender, $eventArgs)
    if ($eventArgs.Button -eq [Windows.Forms.MouseButtons]::Left) { & $showWindow }
})
$form.Add_KeyDown({
    param($sender, $eventArgs)
    if ($eventArgs.KeyCode -eq 'Escape') {
        $eventArgs.SuppressKeyPress = $true
        $form.Hide()
    }
})
# Keep diagnostics outside the action pipeline. Its normal completion handles
# activation holds and resumes transitions, both inappropriate for a read.
$localRead = @{ Pipeline=$null; Runspace=$null; Async=$null; Kind=$null; Prompt=$false }
$localTimer = [Windows.Forms.Timer]::new()
$localTimer.Interval = 80

function Close-LocalRead {
    $localTimer.Stop()
    if ($localRead.Pipeline) { $localRead.Pipeline.Dispose(); $localRead.Pipeline = $null }
    if ($localRead.Runspace) { $localRead.Runspace.Dispose(); $localRead.Runspace = $null }
    $localRead.Async = $null
}

function Start-LocalRead([ValidateSet('Report','Copy','Repair','Blocks')][string]$kind) {
    if ($localRead.Pipeline -or $localRead.Prompt -or $pendingAction.Pipeline -or $state.Exiting) { return }
    try {
        $localRead.Kind = $kind
        $localRead.Generation = $modeRead.Generation
        $localRead.Runspace = New-CoreHelperRunspace $false
        $pipe = [PowerShell]::Create()
        $localRead.Pipeline = $pipe
        $pipe.Runspace = $localRead.Runspace
        $read = {
            param($action, $session, $desktopScript)
            if ($action -eq 'Blocks') {
                $snapshot = Get-GuardEvidence $session
                if ($desktopScript) {
                    try {
                        . $desktopScript
                        $snapshot.Desktop = Get-DesktopDiagnostic
                    } catch { $snapshot.Desktop = @{ State='Unavailable' } }
                }
                return $snapshot
            }
            if ($action -ne 'Repair') {
                return Format-LocalReport (Get-ProtectionDiagnosis $IsZh $session) $IsZh
            }
            $view = Get-ModeReadback $true $true
            $selection = $controller = $null
            if ($view.TunRecoveryRequested -and $view.CoreCompatibility -ceq 'Ready') {
                $controller = Get-ModeProtectionController
                $selection = Get-HotSwitchSelection $controller
            }
            return @{ Snapshot=$view; Selection=$selection; CoreHash=$controller.Hash }
        }
        $desktopScript = if ($kind -eq 'Blocks' -and $script:companion.Preference) {
            Join-Path $PSScriptRoot 'DesktopIntegration.ps1'
        }
        [void]$pipe.AddScript($read.ToString(), $true).AddArgument($kind).AddArgument($appState.LastSource -eq 'session').AddArgument($desktopScript)
        $localRead.Async = $pipe.BeginInvoke()
        $localTimer.Start()
        Update-TrayState
        Show-ActionStage (T '正在读取本机状态…' 'Reading local status...')
    } catch {
        Close-LocalRead
        Update-TrayState
        Show-ActionStage (T '无法启动本机检查。' 'Local check could not start.')
    }
}

function Test-ManualTunRecovery($reading) {
    $snapshot = $reading.Snapshot
    $policy = $snapshot.Policy
    if (!$managedModeInstalled -or $state.SignInWait -or $state.ModeUnavailable -or
        $localRead.Generation -ne $modeRead.Generation -or !(Test-ActiveModeReceipt $state.ModeProtection $policy.Mode) -or
        $state.ModeProtection.Resident -ne $policy.Resident -or
        $reading.CoreHash -isnot [string] -or $reading.CoreHash -notmatch '\A[A-F0-9]{64}\z' -or
        $reading.Selection -isnot [string] -or $reading.Selection -cnotmatch '\A[A-F0-9]{64}\z' -or
        ![object]::ReferenceEquals($state.Session,$workerState.Session)) { return $false }
    return Test-TunRecoveryDue $snapshot -Manual
}

function Request-ManualTunRecovery($reading) {
    if (!(Test-ManualTunRecovery $reading)) {
        Show-ActionStage (T '未执行恢复。仅在原设置要求 TUN、规则就绪且系统路由异常时可用。' 'No recovery. Requires saved TUN on, verified protection and an unavailable TUN route.')
        return
    }
    $text = T '已开启的 TUN 路由不可用。将先阻断外网，再尝试恢复原 TUN。可能重启 Clash Verge 并中断连接。不会切换节点或关闭保护。若核验失败，可能保持断网。继续吗？' 'The configured TUN route is unavailable. Block external traffic first, then restore TUN? This may restart Clash Verge and interrupt connections. The node and protection will be kept. Failed verification can leave traffic blocked.'
    $confirmedSession = $state.Session
    $state.CorePromptOpen = $true
    try { $confirmed = Confirm-ProtectionChange $text (T '安全恢复' 'Safe Recovery') }
    finally { $state.CorePromptOpen = $false }
    if (!$confirmed -or ![object]::ReferenceEquals($confirmedSession,$state.Session) -or !(Test-ManualTunRecovery $reading)) {
        if (!$confirmed) { $state.TunFailureAttempted = $true }
        Show-ActionStage (T '已取消或状态发生变化，未启动恢复。' 'Cancelled or status changed. Recovery did not start.')
        return
    }
    $receipt = @{ Selection=$reading.Selection; CoreHash=$reading.CoreHash; Resident=$reading.Snapshot.Policy.Resident }
    Queue-UiAction 'RecoverTun' (T '正在保护下恢复 TUN…' 'Restoring TUN under protection...') $reading.Snapshot.Policy.Mode -ConfirmedRecovery $receipt
}

function Confirm-ProtectionChange([string]$message, [string]$title) {
    return [Windows.Forms.MessageBox]::Show($form,$message,$title,'YesNo','Warning','Button2') -eq 'Yes'
}

$localTimer.Add_Tick({
    if (!$localRead.Pipeline -or !$localRead.Async.IsCompleted) { return }
    $kind = $localRead.Kind
    $localRead.Prompt = $true
    try {
        try {
            $items = $localRead.Pipeline.EndInvoke($localRead.Async)
            if ($localRead.Pipeline.Streams.Error.Count -or $items.Count -ne 1) { throw 'Incomplete local read.' }
            $report = $items[0]
        } finally { Close-LocalRead }
        if ($state.Exiting -or $pendingAction.Pipeline -or $modeRead.Generation -ne $localRead.Generation) {
            Show-ActionStage (T '防护状态已变化，请重新检查。' 'Protection changed. Check again.')
            return
        }
        if ($kind -eq 'Blocks') { Show-BlockReport $report; return }
        if ($kind -eq 'Repair') { Request-ManualTunRecovery $report; return }
        if ($report -isnot [string] -or !$report) { throw 'Missing diagnosis.' }
        if ($kind -eq 'Copy') {
            [Windows.Forms.Clipboard]::SetText($report + [Environment]::NewLine + [Environment]::NewLine + (Get-TrayDiagnosticSummary $state $appVersion))
            Show-ActionStage (T '已复制脱敏诊断和托盘快照。' 'Redacted report and tray snapshot copied.')
        } else {
            Show-ActionStage (T '本机诊断完成，未发起公网请求。' 'Local diagnosis complete. No public requests.')
            [void][Windows.Forms.MessageBox]::Show($form,$report,(T '一键诊断 · 本机只读' 'Local Diagnosis · Read Only'),'OK','Information')
        }
    } catch {
        Show-ActionStage (T '本机检查未完成。请核对客户端、服务和权限。' 'Local check incomplete. Check client, service and permissions.')
    } finally {
        $localRead.Prompt = $false
        Update-TrayState
        if ($localRead.RefreshBlocks) {
            $localRead.RefreshBlocks = $false
            Start-LocalRead 'Blocks'
        }
    }
})
$diagnoseBtn.Add_Click({ Start-LocalRead 'Report' })
$copyBtn.Add_Click({ Start-LocalRead 'Copy' })
$recoverBtn.Add_Click({ Start-LocalRead 'Repair' })

$repoReleasesUrl = 'https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/releases/latest'
$releaseQuery = {
    param($version, $root, $target, $package, $pathCheck, $transfer)
    $ErrorActionPreference = 'Stop'
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    . (Join-Path $root 'CoreUpdates.ps1')
    . (Join-Path $root 'AppUpdates.ps1')
    if ($package) {
        Set-Item -LiteralPath Function:\Test-ProtectedExecutablePath -Value ([scriptblock]::Create($pathCheck))
        Start-VerifiedAppUpdate $package $version $root
    } elseif ($target) {
        Receive-AppUpdate $version $target $transfer
    } else {
        'v' + (Get-LatestAppRelease).Version
    }
}
$updatePending = @{ Pipeline=$null; Async=$null; Phase='Check'; Ready=$null; Setup=$null; Prompt=$false; Transfer=$null; Percent=-1 }
$updateTimer = [Windows.Forms.Timer]::new()
$updateTimer.Interval = 100
function Set-UpdateControls {
    $downloading = $updatePending.Pipeline -and $updatePending.Phase -eq 'Download'
    $enabled = (!$updatePending.Pipeline -or ($downloading -and !$updatePending.Transfer.Cancel)) -and !$updatePending.Setup -and !$updatePending.Prompt
    $checkUpdateBtn.Enabled = $enabled -and !$pendingAction.Pipeline
    $updateItem.Enabled = $enabled
    if ($downloading) {
        $checkUpdateBtn.Text = $updateItem.Text = T '取消下载' 'Cancel download'
    } elseif ($updatePending.Ready) {
        $checkUpdateBtn.Text = $updateItem.Text = T '安装更新' 'Install update'
    } else {
        $checkUpdateBtn.Text = T '检查更新' 'Check Updates'
        $updateItem.Text = T '检查更新' 'Check for Updates'
    }
}
function Reset-ReleaseQuery {
    $updateTimer.Stop()
    $pipeline = $updatePending.Pipeline
    $updatePending.Pipeline = $null
    $updatePending.Async = $null
    if ($pipeline) { $pipeline.Dispose() }
    Set-UpdateControls
}
function Show-UpdateError {
    $progressLabel.ForeColor = $warnAmber
    $state.LastResult = switch ($updatePending.Phase) {
        'Check' { T '无法获取正式版信息，请检查网络后重试。' 'Cannot check for updates. Check your connection and try again.' }
        'Download' { T '未能下载或验证更新。可能尚未发布签名清单，请稍后重试。' 'Download or verification failed. The signed update may not be available yet.' }
        'Install' { T '无法安全启动升级。请重新检查更新，或用官方安装包修复。' 'Setup could not start safely. Check again or repair with the official installer.' }
    }
    Show-ActionStage $state.LastResult
    $prompt = T '查看 GitHub 发布说明？' 'View the release notes on GitHub?'
    if ([Windows.Forms.MessageBox]::Show($state.LastResult+[Environment]::NewLine+$prompt, $appName, 'YesNo', 'Warning', 'Button2') -eq 'Yes') {
        Start-Process $repoReleasesUrl
    }
}
function Start-ReleaseQuery([string]$phase, [string]$target, $package) {
    $updatePending.Phase = $phase
    $updatePending.Percent = -1
    $updatePending.Transfer = if ($phase -eq 'Download') { [hashtable]::Synchronized(@{Cancel=$false; Percent=0}) }
    $progressLabel.ForeColor = $textPrimary
    $message = switch ($phase) {
        'Check' { T '正在检查更新…' 'Checking for updates…' }
        'Download' { T "正在下载并验证 v$target…" "Downloading and verifying v$target…" }
        'Install' { T '正在复核安装包并启动升级…' 'Checking the installer and starting the upgrade…' }
    }
    Show-ActionStage $message
    try {
        $pathCheck = if ($package) { (Get-Command Test-ProtectedExecutablePath -CommandType Function).Definition }
        $pipeline = [PowerShell]::Create()
        $updatePending.Pipeline = $pipeline
        Set-UpdateControls
        [void]$pipeline.AddScript($releaseQuery.ToString()).AddArgument($appVersion).AddArgument($PSScriptRoot).AddArgument($target).AddArgument($package).AddArgument($pathCheck).AddArgument($updatePending.Transfer)
        $updatePending.Async = $pipeline.BeginInvoke()
        $updateTimer.Interval = 100
        $updateTimer.Start()
    } catch {
        Reset-ReleaseQuery
        Show-UpdateError
    }
}
function Show-ReleaseResult([string]$tag, [string]$errorText) {
    if ($errorText) { Show-UpdateError; return }
    $latest = $tag.Substring(1)
    if ([version]$latest -le [version]$appVersion) {
        $state.LastResult = T "当前已是最新版本 v$appVersion。" "You are on the latest version v$appVersion."
        $progressLabel.ForeColor = $okGreen
        Show-ActionStage $state.LastResult
        [void][Windows.Forms.MessageBox]::Show($state.LastResult, $appName, 'OK', 'Information')
        return
    }
    $state.LastResult = T "可更新至 v$latest。" "Update available to v$latest."
    Show-ActionStage $state.LastResult
    $prompt = T "从 v$appVersion 更新至 v${latest}？将自动下载、校验并安装，保留设置并重启托盘。保护占用时只下载，不会自动关闭防护。" "Update v$appVersion to v${latest}? Setup verifies the download, keeps settings and restarts the tray. Active protection pauses installation and stays on."
    if ([Windows.Forms.MessageBox]::Show($prompt, $appName, 'YesNo', 'Question') -eq 'Yes' -and !$state.Exiting) {
        Start-ReleaseQuery 'Download' $latest
    }
}
function Show-PendingUpdateHint {
    $help = T '升级前先退出敏感应用。待任务结束、模式保护停止或常驻转入待命后，再点「安装更新」。不会自动解除防护。' 'Close sensitive apps before upgrading. When tasks are idle and mode protection is off or Always-on is in standby, choose Install update. Protection will not be turned off automatically.'
    [void][Windows.Forms.MessageBox]::Show($state.LastResult+[Environment]::NewLine+$help, $appName, 'OK', 'Information')
}
function Install-PendingUpdate {
    if ($state.Exiting) { return }
    if ($state.ModeUnavailable -or $state.MaintenanceToken -or (Test-MaintenanceBusy)) {
        Set-UpdateControls
        $updateTimer.Interval = 1000
        $updateTimer.Start()
        $state.LastResult = T '更新已验证，当前保护或任务阻止安装。30 分钟内可重试。' 'Update verified. Protection or a task is busy. Retry within 30 minutes.'
        Show-ActionStage $state.LastResult
        Show-PendingUpdateHint
        return
    }
    $package = $updatePending.Ready
    $updatePending.Ready = $null
    Start-ReleaseQuery 'Install' $package.Version $package
}
$updateTimer.Add_Tick({
    if ($updatePending.Setup) {
        if (!$updatePending.Setup.HasExited) { return }
        $updatePending.Setup.Dispose()
        $updatePending.Setup = $null
        Reset-ReleaseQuery
        return
    }
    if (!$updatePending.Pipeline) {
        if ($updatePending.Ready -and $updatePending.Ready.Received.Elapsed.TotalMinutes -ge 30) {
            $updatePending.Ready = $null
            Reset-ReleaseQuery
            Show-ActionStage (T '更新已过期，请重新检查。' 'Update expired. Check again.')
        }
        return
    }
    if (!$updatePending.Async.IsCompleted) {
        $transfer = $updatePending.Transfer
        if ($transfer -and !$transfer.Cancel -and !$pendingAction.Pipeline -and $transfer.Percent -gt $updatePending.Percent) {
            $updatePending.Percent = $transfer.Percent
            Show-ActionStage (T "正在下载更新 $($updatePending.Percent)%" "Downloading update $($updatePending.Percent)%")
        }
        return
    }
    $problem = $null
    $result = $null
    try {
        $pipeline = $updatePending.Pipeline
        $items = $pipeline.EndInvoke($updatePending.Async)
        if ($pipeline.Streams.Error.Count -or $items.Count -ne 1) { throw 'Invalid update result.' }
        $result = $items[0]
    } catch { $problem = $_.Exception.Message }
    finally { Reset-ReleaseQuery }
    if ($state.Exiting) { return }
    if ($updatePending.Transfer.Cancel) {
        Show-ActionStage (T '已取消更新。' 'Update cancelled.')
        return
    }
    $updatePending.Prompt = $true
    try {
        if ($updatePending.Phase -eq 'Check') { Show-ReleaseResult $result $problem }
        elseif ($problem) { Show-UpdateError }
        elseif ($updatePending.Phase -eq 'Download') {
            $updatePending.Ready = $result
            Install-PendingUpdate
        } else {
            $updatePending.Setup = $result
            $updateTimer.Interval = 500
            $updateTimer.Start()
        }
    } finally { $updatePending.Prompt = $false; Set-UpdateControls }
})
$checkUpdateAction = {
    if ($updatePending.Pipeline -and $updatePending.Phase -eq 'Download') {
        $updatePending.Transfer.Cancel = $true
        Set-UpdateControls
        Show-ActionStage (T '正在取消下载…' 'Cancelling download…')
        return
    }
    if ($updatePending.Pipeline -or $updatePending.Setup -or $updatePending.Prompt -or $state.Exiting) { return }
    if ($updatePending.Ready) { Install-PendingUpdate }
    else { Start-ReleaseQuery 'Check' }
}
$checkUpdateBtn.Add_Click($checkUpdateAction)
$updateItem.Add_Click($checkUpdateAction)

$restartItem.Add_Click({
    if ($state.ActivationHold -or $null -ne $state.Session) {
        [void][Windows.Forms.MessageBox]::Show((T '请先关闭保护后再重启托盘，避免无保护空窗。' 'Please disable protection before restarting the tray.'), $appName, 'OK', 'Warning')
        return
    }
    $appExitWarning = if (Get-Command Get-AppProtectionExitWarning -ErrorAction SilentlyContinue) { Get-AppProtectionExitWarning } else { $null }
    if ($appExitWarning) {
        [void][Windows.Forms.MessageBox]::Show($appExitWarning + (T ' 请先切换为服务托管再重启托盘。' ' Switch to service hosting before restarting the tray.'), $appName, 'OK', 'Warning')
        return
    }
    $sysPsR = Join-Path $env:WINDIR 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $trayEntry = Join-Path $PSScriptRoot 'TrayEntry.ps1'
    $scriptTarget = if (Test-Path -LiteralPath $trayEntry -PathType Leaf) { $trayEntry } else { Join-Path $PSScriptRoot 'Clash-Kill-Switch.ps1' }
    $launchCmd = if ($scriptTarget -eq $trayEntry) { "Start-Sleep -Milliseconds 800; & '$scriptTarget'" } else { "Start-Sleep -Milliseconds 800; & '$scriptTarget' -Tray" }
    try {
        Start-Process -FilePath $sysPsR -ArgumentList @('-NoProfile', '-WindowStyle', 'Hidden', '-ExecutionPolicy', 'Bypass', '-Command', $launchCmd) -WindowStyle Hidden
        $state.Exiting = $true
        $form.Close()
    } catch {
        [void][Windows.Forms.MessageBox]::Show((T "重启托盘失败：$($_.Exception.Message)" "Could not restart the tray: $($_.Exception.Message)"), $appName, 'OK', 'Error')
    }
})

$exitItem.Add_Click({
    if (($state.Session -or $state.ActivationHold -or $state.ModeProtection.Resident) -and [Windows.Forms.MessageBox]::Show(
            $(if ($state.ModeProtection.Resident) { T '退出后常驻保护仍会阻断外网。确定退出吗？' 'Always-on protection will keep external traffic blocked. Exit?' } else { T '退出后会撤销当前托盘会话的保护。确定退出吗？' 'Exiting removes protection for this tray session. Exit?' }), $appName, 'YesNo', 'Warning',
            'Button2') -ne 'Yes') { return }
    $appExitWarning = if (Get-Command Get-AppProtectionExitWarning -ErrorAction SilentlyContinue) { Get-AppProtectionExitWarning } else { $null }
    if ($appExitWarning -and [Windows.Forms.MessageBox]::Show(
            $appExitWarning + (T ' 确定退出吗？' ' Exit anyway?'), $appName, 'YesNo', 'Warning', 'Button2') -ne 'Yes') { return }
    $state.Exiting = $true
    $form.Close()
})
$form.Add_FormClosing({
    param($sender, $eventArgs)
    if (!$state.Exiting -and $eventArgs.CloseReason -eq 'UserClosing') {
        $eventArgs.Cancel = $true
        $form.Hide()
    }
})

function Resume-ModeTransitionNetwork {
    if ($null -eq $state.ModeTransitionHold) { return }
    $state.ModeTransitionHold.Dispose()
    $state.ModeTransitionHold = $null
}

$watcherPollTimer = [Windows.Forms.Timer]::new()
$watcherPollTimer.Interval = 200
$completeDriftCheck = {
    if ($null -eq $watcherPending.Pipeline -or !$watcherPending.Async.IsCompleted) { return }
    $watcherPollTimer.Stop()
    $p = $watcherPending.Pipeline
    $async = $watcherPending.Async
    $gen = $watcherPending.Generation
    $watcherPending.Pipeline = $null
    $watcherPending.Async = $null
    $driftNow = $false
    $modeConflict = $false
    $verified = $false
    $reasonNow = ''
    try {
        $items = $p.EndInvoke($async)
        if ($p.Streams.Error.Count) {
            $driftNow = $true
            $reasonNow = T "无法读取本地 Clash 控制器状态：$($p.Streams.Error[0])" "Could not read the local Clash controller: $($p.Streams.Error[0])"
        } elseif ($items -and $items.Count -gt 0) {
            $res = $items[-1]
            if ($res.Drifted -isnot [bool]) { throw 'Invalid controller state.' }
            $driftNow = [bool]$res.Drifted
            $modeConflict = [bool]$res.ModeConflict
            $verified = !$driftNow
            $reasonNow = [string]$res.Reason
        } else { throw 'No controller result.' }
    } catch {
        $driftNow = $true
        $reasonNow = T "无法读取本地 Clash 控制器状态：$($_.Exception.Message)" "Could not read the local Clash controller: $($_.Exception.Message)"
    } finally {
        $p.Dispose()
    }
    if ($null -eq $state.Session -or $null -ne $pendingAction.Pipeline -or $gen -ne $state.SessionGeneration) {
        Close-IdleDriftWatcher
        return
    }
    try {
        if ($modeConflict -and $null -eq $state.ModeTransitionHold) {
            $state.ModeTransitionHold = [ClashKillSwitch]::HoldForModeTransition($false)
        } elseif ($verified) {
            Resume-ModeTransitionNetwork
        }
    } catch {
        $driftNow = $true
        $reasonNow = T "无法更新模式联锁：$($_.Exception.Message)" "Could not update mode interlock: $($_.Exception.Message)"
    }
    if ($null -ne $state.ModeTransitionHold -and $driftNow) {
        $reasonNow = T '全局保护与 Clash Verge 的模式不匹配，网络已断开。请将 Clash Verge 切回 Global。' 'Global Protection and Clash Verge disagree. Network is held. Return Clash Verge to Global.'
    }
    $changed = ($driftNow -ne $state.ControllerDrift) -or ($driftNow -and ($reasonNow -ne $state.ControllerDriftReason))
    if ($changed) {
        $state.ControllerDrift = $driftNow
        $state.ControllerDriftReason = if ($driftNow) { $reasonNow } else { '' }
        Update-TrayState
        if ($driftNow) {
            $trayIcon.ShowBalloonTip(4500, $appName, $state.ControllerDriftReason, 'Warning')
        }
    }
}
$watcherPollTimer.Add_Tick($completeDriftCheck)

# Read-only watcher: 3s TUN health check + throttled 9s (every 3rd tick) Mihomo controller mode/upstream drift check.
$tunTimer = [Windows.Forms.Timer]::new()
$tunTimer.Interval = 3000
$tunTimer.Add_Tick({
    & $completeDriftCheck
    if ($null -ne $pendingAction.Pipeline -or $null -eq $state.Session -or $state.TunIfIndex -eq 0) { return }
    try {
        $cur = [Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces() |
            Where-Object Name -eq $TunAlias | Select-Object -First 1
        $ipv4 = if ($cur) { $cur.GetIPProperties().GetIPv4Properties() }
        $changedNow = ($null -eq $ipv4 -or $cur.OperationalStatus -ne 'Up' -or
            [uint32]$ipv4.Index -ne $state.TunIfIndex)
    } catch [Net.NetworkInformation.NetworkInformationException] {
        $changedNow = $true
    }
    if ($changedNow -ne $state.TunChanged) {
        $state.TunChanged = $changedNow
        Update-TrayState
        if ($changedNow -and !$form.Visible) {
            $trayIcon.ShowBalloonTip(4500, $appName, (T 'TUN 已断开或重建。恢复后打开面板刷新节点。' 'TUN disconnected or recreated. Open panel to refresh.'), 'Warning')
        }
    }

    $state.ControllerCheckTick++
    if ($state.ActiveSettings -and $state.ControllerCheckTick % 3 -eq 0 -and $null -eq $watcherPending.Pipeline) {
        $active = $state.ActiveSettings
        $requiredTun = if ($MihomoConfig) { $TunAlias } else { '' }
        $p = [PowerShell]::Create()
        try {
            $p.Runspace = Get-DriftWatcherRunspace
            [void]$p.AddScript({
                param($pinUpstream, $fingerprint, $extraIps, $blockIpv6, $requiredTunName)
                Test-MihomoControllerDrift ([bool]$pinUpstream) ([string]$fingerprint) ([string[]]$extraIps) ([bool]$blockIpv6) ([string]$requiredTunName) $script:IsZh
            }.ToString()).AddArgument([bool]$active.PinUpstreamIps).AddArgument([string]$state.UpstreamFingerprint).AddArgument([string[]]$active.ExtraAllowedIps).AddArgument([bool]$active.BlockPhysicalIpv6).AddArgument([string]$requiredTun)
            $watcherPending.Pipeline = $p
            $watcherPending.Async = $p.BeginInvoke()
            $watcherPending.Generation = $state.SessionGeneration
            $watcherPollTimer.Start()
        } catch {
            $p.Dispose()
            $reasonNow = T "无法启动控制器漂移巡检：$($_.Exception.Message)" "Could not start the controller drift check: $($_.Exception.Message)"
            if (!$state.ControllerDrift -or $state.ControllerDriftReason -ne $reasonNow) {
                $state.ControllerDrift = $true
                $state.ControllerDriftReason = $reasonNow
                Update-TrayState
                $trayIcon.ShowBalloonTip(4500, $appName, $state.ControllerDriftReason, 'Warning')
            }
        }
    }
})

# A delayed client must never make a later manual cancellation ineffective.
function Get-SignInDecision($snapshot, [bool]$managed, [bool]$expired) {
    if ($expired) { return 'Timeout' }
    if (!$snapshot -or $snapshot.Unavailable -or ($managed -and !$snapshot.Policy)) { return 'Wait' }
    $mode = $snapshot.Policy.Mode
    if ($managed -and ($mode -notin 'off','rule','global' -or $snapshot.Policy.Requested)) { return 'Wait' }
    if ($mode -eq 'off' -and ($snapshot.Policy.Resident -or $snapshot.Policy.Held)) { return 'Standby' }
    if ($snapshot.Client.Tun -isnot [bool] -or !$snapshot.Client.Tun -or $snapshot.Client.TunUnverified) { return 'Wait' }
    if ($mode -eq 'rule') {
        if ((Get-RuleDisplay $snapshot.Policy $snapshot.Client).Level -eq 'ready') { return 'Enable' }
        return 'Wait'
    }
    if ($snapshot.Client.Mode -ne 'global') { return 'Wait' }
    return 'Enable'
}

function Complete-SignInCheck($snapshot) {
    if (!$state.SignInWait -or $pendingAction.Pipeline) { return }
    $decision = Get-SignInDecision $snapshot $managedModeInstalled ($state.SignInWait.Elapsed.TotalSeconds -ge 90)
    if ($decision -eq 'Wait') { return }
    $state.SignInWait = $null
    if ($decision -eq 'Enable') {
        Queue-UiAction 'Enable' (T '正在核验登录保护…' 'Verifying protection at sign-in...')
        return
    }
    $progressLabel.ForeColor = [Drawing.Color]::DarkOrange
    $state.LastResult = if ($decision -eq 'Standby') {
        T '仍在断网待命，请手动选择保护模式。' 'Still in standby. Select a protection mode manually.'
    } else {
        T '登录后未确认保护，请检查客户端模式和 TUN 后手动重试。' 'Protection not confirmed. Check the client mode and TUN, then retry manually.'
    }
    Show-ActionStage $state.LastResult
    Update-TrayState
}

function Start-SignInCheck {
    if (!$AutoEnable -or $state.SignInStarted) { return }
    $state.SignInStarted = $true
    try {
        if ($chkPinUpstream.Checked -and $chkPacketLayer.Checked) { Enter-ActivationHold }
        $state.SignInWait = [Diagnostics.Stopwatch]::StartNew()
        $state.LastResult = T '等待客户端、TUN 和保护服务就绪…' 'Waiting for the proxy, TUN and protection service...'
    } catch {
        $progressLabel.ForeColor = $errRed
        $state.LastResult = T '登录时未确认阻断，请停止敏感传输并手动重试。' 'Sign-in block not confirmed. Stop sensitive transfers and retry manually.'
    }
    Show-ActionStage $state.LastResult
}

. (Join-Path $PSScriptRoot 'DesktopIntegration.ps1')
Initialize-DesktopIntegration
$appProtectionScript = Join-Path $PSScriptRoot 'AppProtection.ps1'
if (Test-Path -LiteralPath $appProtectionScript -PathType Leaf) {
    . $appProtectionScript
    Initialize-AppProtection
} else {
    # Legacy portable layout without the application protection components: Global Protection only.
    $tabs.TabPages.Remove($appProtectionPage)
}

$modeRead = @{
    Runspace = $null; Pipeline = $null; Async = $null; Generation = 0; RequestGeneration = -1
    Idle = [Diagnostics.Stopwatch]::new(); Stamp = $null
    SignalPath = [IO.Path]::Combine([Environment]::GetFolderPath('CommonApplicationData'), 'MihomoKillSwitch\mode-interlock.json')
}

function Test-ModeReadDue($read, [bool]$resident, [bool]$refresh) {
    # The service persists a new generation on a pending handoff. The file
    # timestamp can only wake the usual authenticated checks, never authorize
    # a switch. Retain periodic polling even when the timestamp is unavailable.
    $stamp = $null
    if ($resident) {
        try { $stamp = [IO.File]::GetLastWriteTimeUtc($read.SignalPath).Ticks } catch {}
    }
    $changed = $null -ne $stamp -and $stamp -ne $read.Stamp
    if ($resident -and !$changed -and !$refresh -and $read.Idle.IsRunning -and $read.Idle.ElapsedMilliseconds -lt 1200) { return $false }
    $read.Stamp = $stamp
    return $true
}
# Check selected browsers off the UI thread, without a resident helper or network traffic.
$privacyWatch = @{ Next = [DateTime]::UtcNow.AddSeconds(10); Worker = $null; Last = 0 }
function Get-PrivacyReviewMessage([int]$code) {
    if ($code -lt 0 -or $code -gt 255) {
        return T '浏览器隐私复查失败，请在防护选项中核对。' 'Privacy review failed. Check Browser privacy in Options.'
    }
    $names = @('Chrome','Edge','Brave','Firefox')
    $affected = @(for ($i=0; $i -lt $names.Count; $i++) {
        if ($code -band (17 -shl $i)) { $names[$i] }
    })
    if (!$affected.Count) { return '' }
    $what = if ($code -band 240) {
        T '安装或保护策略有变化，请核对浏览器隐私保护。' 'Installation or policy changed. Check Browser privacy.'
    } else {
        T '版本已变化，策略已读回。重开浏览器后请复测。' 'Version changed. Policies present. Restart and retest.'
    }
    return ($affected -join ', ') + ' · ' + $what
}
function Invoke-PrivacyReview {
    try {
        if ($null -ne $privacyWatch.Worker) {
            if (!$privacyWatch.Worker.HasExited) { return }
            $code = $privacyWatch.Worker.ExitCode
            $privacyWatch.Worker.Dispose()
            $privacyWatch.Worker = $null
            if ($code -eq 256) {
                $privacyWatch.Next = [DateTime]::UtcNow.AddSeconds(30)
                return
            }
        } else {
            if ([DateTime]::UtcNow -lt $privacyWatch.Next) { return }
            $privacyWatch.Next = [DateTime]::UtcNow.AddMinutes(5)
            $key = Get-Item -LiteralPath 'HKLM:\SOFTWARE\ClashKillSwitch\Privacy' -ErrorAction SilentlyContinue
            if (!$key) { $privacyWatch.Last = 0; return }
            try { $managed = @($key.GetValueNames() | Where-Object { $_ -match '^Browser[0-3](Pending)?$' }).Count }
            finally { $key.Dispose() }
            if (!$managed) { $privacyWatch.Last = 0; return }
            $path = Join-Path $PSScriptRoot 'MihomoPrivacy.exe'
            if (!(Test-ProtectedExecutablePath $path -RequireTrustedAncestors)) { throw 'Privacy tool path is not trusted.' }
            $privacyWatch.Worker = Start-Process -FilePath $path -ArgumentList '--audit' -PassThru -WindowStyle Hidden -WorkingDirectory $PSScriptRoot -ErrorAction Stop
            return
        }
    } catch {
        if ($null -ne $privacyWatch.Worker) { $privacyWatch.Worker.Dispose(); $privacyWatch.Worker = $null }
        $code = 257
    }
    if ($code -and $privacyWatch.Last -ne $code) {
        $trayIcon.ShowBalloonTip(6000, $appName, (Get-PrivacyReviewMessage $code), 'Warning')
    }
    $privacyWatch.Last = $code
}
$privacyTimer = [Windows.Forms.Timer]::new()
$privacyTimer.Interval = 2500
$privacyTimer.Add_Tick({ Invoke-PrivacyReview })

# A request is created only by the elevated installer in the protected product directory.
# Exchange a one-time event name, never a command, script, executable or destination.
$maintenanceRequest = Join-Path $PSScriptRoot '.maintenance-request'
function Complete-MaintenanceRequest([bool]$ok) {
    $token = $state.MaintenanceToken
    $state.MaintenanceToken = $null
    if (!$token) { return }
    if (!$ok) { $token += '.cancel' }
    try {
        $reply = [Threading.EventWaitHandle]::OpenExisting($token)
        try { [void]$reply.Set() } finally { $reply.Dispose() }
    } catch [Threading.WaitHandleCannotBeOpenedException] { }
}
function Confirm-MaintenanceRestore {
    & $showWindow
    $question = T '卸载前需要恢复 Clash Verge 原核心。请暂停敏感传输，切换期间会短暂断网并重启 Clash Verge。恢复并继续卸载吗？' 'Restore the original Clash Verge core before uninstalling? Pause sensitive activity. The network will be blocked briefly and Clash Verge will restart.'
    return [Windows.Forms.MessageBox]::Show($form,$question,$appName,'YesNo','Warning','Button2') -eq 'Yes'
}
function Test-MaintenanceBusy {
    return ($pendingAction.Pipeline -or $autoTaskPending.Pipeline -or $appState.Busy -or $state.Session -or $state.Standby -or
            $state.ActivationHold -or $state.ModeTransitionHold -or $state.CoreRecoveryHold -or $state.CorePromptOpen -or
            $state.SignInWait -or $state.ModeProtection.Requested -or
            (Get-AppProtectionExitWarning))
}
function Read-MaintenanceRequest {
    if ($state.Exiting -or $state.MaintenanceToken -or ![IO.File]::Exists($maintenanceRequest)) { return }
    try {
        $stream = [IO.File]::Open($maintenanceRequest,'Open','Read',([IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete))
        try {
            if ($stream.Length -notin 38,40) { return }
            $data = [byte[]]::new($stream.Length)
            if ($stream.Read($data,0,$data.Length) -ne $data.Length) { return }
        } finally { $stream.Dispose() }
        if ([Text.Encoding]::ASCII.GetString($data) -cnotmatch '^(restore|close) ([0-9a-f]{32})$') { return }
        $restore = $Matches[1] -ceq 'restore'
        $token = 'Local\ClashKill.Maintenance.' + $Matches[2]
        if ($state.LastMaintenanceToken -ceq $token) { return }
        $live = [Threading.EventWaitHandle]::OpenExisting($token)
        $live.Dispose()
        $state.LastMaintenanceToken = $token
        $state.MaintenanceToken = $token
        if ((Test-MaintenanceBusy) -or ($updatePending.Pipeline -and $updatePending.Phase -eq 'Download') -or
            ($state.ModeUnavailable -and ($updatePending.Setup -or $updatePending.Phase -eq 'Install'))) {
            Complete-MaintenanceRequest $false
            return
        }
        if (!$restore) {
            $state.Exiting = $true
            Complete-MaintenanceRequest $true
            $form.Close()
            return
        }
        $state.CorePromptOpen = $true
        try {
            if (!(Confirm-MaintenanceRestore)) {
                Complete-MaintenanceRequest $false
                return
            }
        } finally { $state.CorePromptOpen = $false }
        # The installer may have timed out while the confirmation was open.
        $live = [Threading.EventWaitHandle]::OpenExisting($token)
        $live.Dispose()
        if ($pendingAction.Pipeline -or $state.Exiting) { Complete-MaintenanceRequest $false; return }
        Queue-UiAction 'RestoreOriginalCore' (T '正在恢复并核对原核心…' 'Restoring and verifying original core...')
        if (!$pendingAction.Pipeline) { Complete-MaintenanceRequest $false }
    } catch { Complete-MaintenanceRequest $false }
}

$modeTimer = [Windows.Forms.Timer]::new()
# Do not wait a full idle period before the first live snapshot.
$modeTimer.Interval = 50
$modeTimer.Add_Tick({
    Read-MaintenanceRequest
    if ($state.Exiting) { return }
    Complete-TrayWorkerWarmup
    if ($state.SignInWait -and $state.SignInWait.Elapsed.TotalSeconds -ge 90) { Complete-SignInCheck $null }
    if (!$modeRead.Pipeline) {
        if ($pendingAction.Pipeline) { return }
        $resident = $state.ModeProtection.Resident -eq $true
        if (!(Test-ModeReadDue $modeRead $resident $state.RefreshCore)) { return }
        $modeRead.Idle.Restart()
        $modeTimer.Interval = 1200
        if (!$modeRead.Runspace) { $modeRead.Runspace = New-CoreHelperRunspace $false }
        $pipeline = [PowerShell]::Create()
        try {
            $pipeline.Runspace = $modeRead.Runspace
            [void]$pipeline.AddScript('param($managed,$refresh,$login) Get-ModeReadback $managed $refresh $login').AddArgument($managedModeInstalled).AddArgument($state.RefreshCore).AddArgument([bool]$state.SignInWait)
            $modeRead.RequestGeneration = $modeRead.Generation
            $modeRead.Async = $pipeline.BeginInvoke()
            # Only inspect the running operation. Never overlap service reads.
            $modeTimer.Interval = 50
            $modeRead.Pipeline = $pipeline
        } catch { $pipeline.Dispose() }
        return
    }
    if (!$modeRead.Async.IsCompleted) { return }
    try {
        $items = $modeRead.Pipeline.EndInvoke($modeRead.Async)
        if ($pendingAction.Pipeline -or $modeRead.RequestGeneration -ne $modeRead.Generation) { return }
        if ($modeRead.Pipeline.Streams.Error.Count -or !$items.Count -or !$items[-1].Client) { throw 'Mode check unavailable.' }
        $previous = $state.ModeProtection
        $snapshot = $items[-1]
        $state.ClientMode = $snapshot.Client
        if ($snapshot.CoreCompatibility) {
            if ($snapshot.CoreCompatibility -eq 'Changed' -and $state.CoreCompatibility -ne 'Changed') {
                $state.LastResult = T '配套核心待更新。防护占用时暂缓，可在「防护选项」查看。' 'Managed core update pending. Protection takes priority. See Protection Options.'
                $progressLabel.ForeColor = $warnAmber
                Show-ActionStage $state.LastResult
            }
            $state.CoreCompatibility = $snapshot.CoreCompatibility
            $state.RefreshCore = $false
            if ($snapshot.CoreCompatibility -in 'Ready','Stock') { $state.MaintenanceAttempted = $false }
        }
        $state.ModeUnavailable = $snapshot.Unavailable
        if (!$snapshot.Unavailable) { $state.ModeProtection = $snapshot.Policy }
        $current = $state.ModeProtection
        if ($state.SignInWait -and !$current.Requested) {
            Complete-SignInCheck $snapshot
            if ($pendingAction.Pipeline) { return }
        }
        $follow = Get-ResidentHandoff $snapshot
        if (!$current.Requested) { $state.FollowAttempted = $null }
        if ($follow -and $state.FollowAttempted -cne $follow) {
            $state.FollowAttempted = $follow
            $kind = if ($follow -eq 'rule') { 'SelectRuleProtection' } else { 'SelectGlobalProtection' }
            Queue-UiAction $kind (T '已阻断，正在跟随 Clash 并核验保护…' 'Blocked while verifying the mode requested by Clash...') -SwitchVergeMode -FollowMode
            return
        }
        if (!$current.Requested -and $current.Held -and (!$previous -or !$previous.Held)) {
            $message = if ($current.Mode -eq 'global') {
                T '全局保护已断开网络。请检查代理客户端的全局模式和 TUN。' 'Network blocked. Check Global mode and TUN in your client.'
            } else { (Get-RuleDisplay $current $state.ClientMode).Hint }
            $trayIcon.ShowBalloonTip(4500, $appName, $message, 'Warning')
        }
        Update-TrayState
        if ($state.NextCoreRetry -and [datetime]::UtcNow -ge $state.NextCoreRetry) {
            $state.MaintenanceAttempted = $false
            $state.NextCoreRetry = $null
        }
        if ($state.SignInWait) { return }
        if (Test-TunRecoveryDue $snapshot) {
            Queue-UiAction 'RecoverTun' (T '正在保护下恢复 TUN，必要时将重启 Clash Verge…' 'Restoring TUN under protection. Verge may restart...') $current.Mode
        } elseif (Test-CoreMaintenanceDue $snapshot) {
            $state.NextCoreRetry = $null
            $state.MaintenanceAttempted = $true
            Queue-UiAction 'MaintainManagedCore' (T '正在检查并适配已核准的配套核心…' 'Checking and adapting the approved core...')
        } else {
            Start-TrayWorkerWarmup $snapshot
        }
    } catch {
        if (!$pendingAction.Pipeline -and $modeRead.RequestGeneration -eq $modeRead.Generation) {
            $state.ClientMode = $null
            $state.ModeUnavailable = $managedModeInstalled
            Update-TrayState
        }
    }
    finally {
        $modeRead.Idle.Restart()
        $modeTimer.Interval = if ($state.ModeProtection.Resident) { 100 } else { 1200 }
        $modeRead.Pipeline.Dispose()
        $modeRead.Pipeline = $null
        $modeRead.Async = $null
    }
})

try {
    Start-SignInCheck
    Update-TrayState
    $trayIcon.Visible = $true
    # Bounds are authored at 96 DPI. Scale once after all controls have been attached.
    $graphics = [Drawing.Graphics]::FromHwnd([IntPtr]::Zero)
    try {
        $form.Scale([Drawing.SizeF]::new($graphics.DpiX / 96.0, $graphics.DpiY / 96.0))
    } finally {
        $graphics.Dispose()
    }
    $fontSelector.DropDownWidth = $previewLabel.Width
    $form.ResumeLayout($true)
    $modeTimer.Start()
    $privacyTimer.Start()
    Prepare-ActivationHold
    [Windows.Forms.Application]::Run($form)
} finally {
    if (Get-Command Stop-AppProtectionUi -ErrorAction SilentlyContinue) { Stop-AppProtectionUi }
    $modeTimer.Stop()
    $modeTimer.Dispose()
    Close-LocalRead
    $localTimer.Dispose()
    $privacyTimer.Stop()
    $privacyTimer.Dispose()
    if ($null -ne $privacyWatch.Worker) { $privacyWatch.Worker.Dispose() }
    Complete-TrayWorkerWarmup -Shutdown
    if ($modeRead.Pipeline) { $modeRead.Pipeline.Dispose() }
    if ($modeRead.Runspace) { $modeRead.Runspace.Dispose() }
    $autoTaskTimer.Stop()
    $autoTaskTimer.Dispose()
    if ($updatePending.Transfer) { $updatePending.Transfer.Cancel = $true }
    Reset-ReleaseQuery
    if ($updatePending.Setup) { $updatePending.Setup.Dispose() }
    $updatePending.Ready = $null
    $updateTimer.Dispose()
    if ($autoTaskPending.Pipeline) { $autoTaskPending.Pipeline.Dispose() }
    $ringDismissTimer.Stop()
    $ringDismissTimer.Dispose()
    $actionTimer.Stop()
    $actionTimer.Dispose()
    $watcherPollTimer.Stop()
    $watcherPollTimer.Dispose()
    $tunTimer.Stop()
    $tunTimer.Dispose()
    $trayIcon.Visible = $false
    $trayIcon.Dispose()
    if ($appIcon) { $appIcon.Dispose() }
    if ($headerIconBmp) { $headerIconBmp.Dispose() }
    $menu.Dispose()
    $detailsTip.Dispose()
    $form.Dispose()
    if ($previewState.Font) { $previewState.Font.Dispose() }
    $uiFont.Dispose()
    try {
        if ($watcherPending.Pipeline) {
            try { [void]$watcherPending.Pipeline.EndInvoke($watcherPending.Async) }
            catch { }
            finally { $watcherPending.Pipeline.Dispose() }
        }
        if ($pendingAction.Pipeline) {
            try { [void]$pendingAction.Pipeline.EndInvoke($pendingAction.Async) }
            catch { }
            finally { $pendingAction.Pipeline.Dispose() }
        }
        if ($state.ModeProtection.Resident -and $state.ModeProtection.Mode -eq 'rule' -and !$state.ModeProtection.Held -and !$state.ModeUnavailable) {
            # Explicitly closing the tray requests standby. A crash keeps the service boundary intact.
            try { $null = Invoke-ModeProtectionBroker off } catch { try { $null = Invoke-ModeProtectionBroker conflict } catch {} }
        }
        if ($workerLifetime.Runspace -and ($workerState.Session -or $workerState.Lock)) {
            $cleanup = [PowerShell]::Create()
            $cleanup.Runspace = $workerLifetime.Runspace
            try {
                if ($state.ModeProtection -and $state.ModeProtection.Mode -eq 'global' -and $workerState.Session) {
                    # Invalidate outstanding core confirmations before dropping the tray-owned Global filters.
                    [void]$cleanup.AddScript('Invoke-ModeProtectionBroker conflict').Invoke()
                    if ($cleanup.Streams.Error.Count) { throw [string]$cleanup.Streams.Error[0] }
                    $cleanup.Commands.Clear()
                }
                [void]$cleanup.AddScript($runWorkerAction.ToString()).AddArgument('Disable').AddArgument($null).Invoke()
                if ($cleanup.Streams.Error.Count) { throw [string]$cleanup.Streams.Error[0] }
            } finally { $cleanup.Dispose() }
        }
    } finally {
        if ($state.PreparedActivation) { $state.PreparedActivation.Dispose() }
        try { Exit-ActivationHold } catch { }
        try { Resume-ModeTransitionNetwork } catch { }
        if ($watcherLifetime.Runspace) { $watcherLifetime.Runspace.Dispose() }
        if ($workerLifetime.Runspace) { $workerLifetime.Runspace.Dispose() }
    }
}
