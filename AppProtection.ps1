# Application Protection page for the tray. Dot-sourced by Tray.ps1 after the main controls exist.
# All rule changes go through MihomoAppGuard.exe (the single writer); this file never touches WFP.

$script:AppGuardExe = Join-Path $PSScriptRoot 'MihomoAppGuard.exe'
$script:AppPolicyDir = Join-Path $env:ProgramData 'MihomoKillSwitch'
$script:AppPolicyPath = Join-Path $script:AppPolicyDir 'app-policy.json'
$appState = @{
    Pending       = $null      # running CLI process for the current step
    PackageReader = $null
    Steps         = [System.Collections.Generic.Queue[hashtable]]::new()
    SessionHost   = $null      # session host started by this tray
    AppliedForm   = $null
    PendingForm   = $null
    PendingFile   = $null
    WasSession    = $false
    LastSource    = 'service'
    IntervalSeconds = 300
    Busy          = $false
}

function Get-AppGuardAvailable { Test-Path -LiteralPath $script:AppGuardExe -PathType Leaf }

function Read-StoredAppPolicy {
    # The policy directory is admin-only; the tray runs elevated. Read-only here.
    if (!(Test-Path -LiteralPath $script:AppPolicyPath -PathType Leaf)) { return $null }
    try { return (Get-Content -LiteralPath $script:AppPolicyPath -Raw -Encoding UTF8 | ConvertFrom-Json) } catch { return $null }
}

function Format-HopLine($hop) {
    $addr = if ("$($hop.Address)".Contains(':')) { "[$($hop.Address)]" } else { "$($hop.Address)" }
    "$($hop.Protocol) $($addr):$($hop.Port)"
}

function ConvertFrom-HopLines([string]$text) {
    $hops = @()
    foreach ($line in ($text -split "`r?`n")) {
        $t = $line.Trim()
        if (!$t) { continue }
        if ($t -notmatch '^(tcp|udp)\s+(?:\[([0-9A-Fa-f:]+)\]|([0-9.]+)):(\d{1,5})$') {
            throw (T "首跳格式应为「tcp 203.0.113.10:443」或「udp [2001:db8::1]:443」：$t" "First hop must look like 'tcp 203.0.113.10:443' or 'udp [2001:db8::1]:443': $t")
        }
        $address = if ($Matches[2]) { $Matches[2] } else { $Matches[3] }
        $hops += [ordered]@{ Address = $address; Port = [int]$Matches[4]; Protocol = $Matches[1] }
    }
    return $hops
}

$appPanel = [Windows.Forms.Panel]::new()
$appPanel.SetBounds(0, 0, 572, 368)
$appPanel.AutoScroll = $true
$appPanel.BackColor = $winBg
$appProtectionPage.Controls.Add($appPanel)

$appStatusCard = [Windows.Forms.Panel]::new()
$appStatusCard.SetBounds(14, 14, 520, 277)
Set-CardChrome $appStatusCard
$appPanel.Controls.Add($appStatusCard)

$appStatusTitle = [Windows.Forms.Label]::new()
$appStatusTitle.SetBounds(14, 10, 490, 22)
$appStatusTitle.Font = New-AppearanceFont $appearance.Font ($appearance.Size + 1) $script:IsZh 'Bold'
$appStatusTitle.Text = T '应用保护（与全局保护相互独立）' 'Application Protection (separate from Global Protection)'
$appStatusCard.Controls.Add($appStatusTitle)

$appStatusText = [Windows.Forms.TextBox]::new()
$appStatusText.Multiline = $true
$appStatusText.ReadOnly = $true
$appStatusText.ScrollBars = 'Vertical'
$appStatusText.BorderStyle = 'None'
$appStatusText.BackColor = $appStatusCard.BackColor
$appStatusText.SetBounds(14, 36, 490, 146)
$appStatusText.ForeColor = $textPrimary
$appStatusText.Text = T '正在读取状态…' 'Reading status...'
$appStatusCard.Controls.Add($appStatusText)

$appLaunchBtn = [Windows.Forms.Button]::new()
$appLaunchBtn.SetBounds(14, 192, 209, 32)
$appLaunchBtn.Text = T '安全启动 ChatGPT' 'Start ChatGPT safely'
Set-SecondaryButtonStyle $appLaunchBtn
$appStatusCard.Controls.Add($appLaunchBtn)

$appLaunchHint = [Windows.Forms.Label]::new()
$appLaunchHint.SetBounds(14, 228, 490, 44)
$appLaunchHint.AutoEllipsis = $true
$appLaunchHint.ForeColor = $textMuted
$appLaunchHint.Text = T '请先退出所选应用。规则确认前，已有连接仍可能传输数据。' 'Quit selected apps first. Existing connections may send data until protection is ready.'
$appStatusCard.Controls.Add($appLaunchHint)

$appEditCard = [Windows.Forms.Panel]::new()
$appEditCard.SetBounds(14, 303, 520, 620)
Set-CardChrome $appEditCard
$appPanel.Controls.Add($appEditCard)

$chkAppEnable = [Windows.Forms.CheckBox]::new()
$chkAppEnable.SetBounds(14, 10, 490, 24)
$chkAppEnable.Text = T '启用应用保护（仅限所选程序，需显式开启）' 'Enable Application Protection (selected programs only; explicit opt-in)'
$appEditCard.Controls.Add($chkAppEnable)

$chkAppHosting = [Windows.Forms.CheckBox]::new()
$chkAppHosting.SetBounds(14, 36, 490, 24)
$chkAppHosting.Checked = $true
$chkAppHosting.Text = T '由系统服务托管（托盘退出、服务重启或升级后规则仍保留）' 'Service hosting (rules stay after tray exit, service restart and upgrade)'
$appEditCard.Controls.Add($chkAppHosting)

$appHostingHint = [Windows.Forms.Label]::new()
$appHostingHint.SetBounds(32, 60, 472, 32)
$appHostingHint.ForeColor = $textMuted
$appEditCard.Controls.Add($appHostingHint)

$appList = [Windows.Forms.ListBox]::new()
$appList.SetBounds(14, 96, 380, 92)
$appList.HorizontalScrollbar = $true
$appEditCard.Controls.Add($appList)

$appAddBtn = [Windows.Forms.Button]::new()
$appAddBtn.SetBounds(404, 96, 100, 28)
$appAddBtn.Text = T '添加程序…' 'Add app...'
Set-SecondaryButtonStyle $appAddBtn
$appEditCard.Controls.Add($appAddBtn)

$appAddMenu = [Windows.Forms.ContextMenuStrip]::new()
$appAddExeItem = $appAddMenu.Items.Add((T '选择 Win32 可执行文件…' 'Choose Win32 executable...'))
$appAddChatGptItem = $appAddMenu.Items.Add('ChatGPT (MSIX)')

$appAddHelperBtn = [Windows.Forms.Button]::new()
$appAddHelperBtn.SetBounds(404, 128, 100, 28)
$appAddHelperBtn.Text = T '添加辅助进程…' 'Add helper...'
Set-SecondaryButtonStyle $appAddHelperBtn
$appEditCard.Controls.Add($appAddHelperBtn)

$appRemoveBtn = [Windows.Forms.Button]::new()
$appRemoveBtn.SetBounds(404, 160, 100, 28)
$appRemoveBtn.Text = T '移除' 'Remove'
Set-SecondaryButtonStyle $appRemoveBtn
$appEditCard.Controls.Add($appRemoveBtn)

function New-AppField([string]$label, [int]$y, [int]$height) {
    $l = [Windows.Forms.Label]::new()
    $l.SetBounds(14, $y + 3, 140, 22)
    $l.Text = $label
    $appEditCard.Controls.Add($l)
    $box = [Windows.Forms.TextBox]::new()
    $box.SetBounds(160, $y, 344, $height)
    if ($height -gt 26) { $box.Multiline = $true; $box.ScrollBars = 'Vertical' }
    $appEditCard.Controls.Add($box)
    return $box
}

$appProxyExeBox = New-AppField (T '专用代理程序' 'Protected proxy exe') 198 24
$appProxyCfgBox = New-AppField (T '专用代理配置' 'Protected proxy config') 228 24
$appPortBox = New-AppField (T '受保护端口' 'Protected port') 258 24
$appHopsBox = New-AppField (T '首跳（每行一个）' 'First hops (one per line)') 288 48
$appObserverBox = New-AppField (T '出口观测 URL（可选）' 'Egress observer URL (optional)') 342 24
$appExitBox = New-AppField (T '预期出口 IP（可选）' 'Expected exit IPs (optional)') 372 40

$chkSystemDns = [Windows.Forms.CheckBox]::new()
$chkSystemDns.SetBounds(14, 418, 490, 26)
$chkSystemDns.Text = T '保护整机系统 DNS（代理故障时域名解析暂停）' 'Protect system DNS for all apps (lookups pause when the proxy fails)'
$appEditCard.Controls.Add($chkSystemDns)

$chkPeriodicExit = [Windows.Forms.CheckBox]::new()
$chkPeriodicExit.SetBounds(14, 446, 490, 26)
$chkPeriodicExit.Text = T '定时检测公网出口（仅提示，默认关闭）' 'Periodic public IP checks (advisory, off by default)'
$appEditCard.Controls.Add($chkPeriodicExit)

$chkStrictExit = [Windows.Forms.CheckBox]::new()
$chkStrictExit.SetBounds(14, 474, 490, 26)
$chkStrictExit.Text = T '严格出口保护（自动检测，异常时隔离，需服务托管）' 'Strict exit protection (service only, isolates on mismatch)'
$appEditCard.Controls.Add($chkStrictExit)
$chkStrictExit.Add_CheckedChanged({
    if ($chkStrictExit.Checked) { $chkPeriodicExit.Checked = $false }
    $chkPeriodicExit.Enabled = !$appState.Busy -and !$chkStrictExit.Checked
})
$strictHint = [Windows.Forms.Label]::new()
$strictHint.SetBounds(14, 501, 490, 65)
$strictHint.ForeColor = $textMuted
$strictHint.Text = T '需 TCP 首跳、HTTPS 观测地址及预期 IP。每 2 秒检查，超时或 6 秒未确认即隔离，连续通过两次恢复。若同时保护系统 DNS，隔离期间整机解析将暂停。' 'Requires a TCP hop, HTTPS observer and expected IP. Checks every 2s. Timeout or 6s expiry isolates. Two matches restore access. Protected system DNS pauses during isolation.'
$appEditCard.Controls.Add($strictHint)

$appApplyBtn = [Windows.Forms.Button]::new()
$appApplyBtn.SetBounds(14, 570, 120, 32)
$appApplyBtn.Text = T '应用' 'Apply'
Set-SecondaryButtonStyle $appApplyBtn
$appEditCard.Controls.Add($appApplyBtn)

$appVerifyBtn = [Windows.Forms.Button]::new()
$appVerifyBtn.SetBounds(142, 570, 120, 32)
$appVerifyBtn.Text = T '立即校验' 'Verify now'
Set-SecondaryButtonStyle $appVerifyBtn
$appEditCard.Controls.Add($appVerifyBtn)

$appDisableBtn = [Windows.Forms.Button]::new()
$appDisableBtn.SetBounds(270, 570, 120, 32)
$appDisableBtn.Text = T '关闭应用保护' 'Disable'
Set-SecondaryButtonStyle $appDisableBtn
$appEditCard.Controls.Add($appDisableBtn)

$appRefreshBtn = [Windows.Forms.Button]::new()
$appRefreshBtn.SetBounds(398, 570, 106, 32)
$appRefreshBtn.Text = T '刷新状态' 'Refresh'
Set-SecondaryButtonStyle $appRefreshBtn
$appEditCard.Controls.Add($appRefreshBtn)

function Update-AppHostingHint {
    $appHostingHint.Text = if ($chkAppHosting.Checked) {
        T '规则持久保存；只有显式关闭应用保护或运行紧急恢复命令才会移除。' 'Rules persist. Only an explicit disable or the emergency recovery command removes them.'
    } else {
        T '已关闭服务托管：规则由托盘会话持有，托盘退出时立即失效。' 'Service hosting off: rules are held by the tray session and end as soon as the tray exits.'
    }
    $appHostingHint.ForeColor = if ($chkAppHosting.Checked) { $textMuted } else { $warnAmber }
}
$chkAppHosting.Add_CheckedChanged({ Update-AppHostingHint })

function Load-AppPolicyIntoUi {
    try {
        $p = Read-StoredAppPolicy
        $appList.Items.Clear()
        $chkPeriodicExit.Checked = $false
        $appState.IntervalSeconds = 300
        $appObserverBox.Clear()
        $appExitBox.Clear()
        if ($null -eq $p) {
            $chkAppEnable.Checked = $false
            $chkAppHosting.Checked = $true
            $chkSystemDns.Checked = $false
            $chkStrictExit.Checked = $false
            $appPortBox.Text = '17890'
            $appProxyExeBox.Text = Join-Path $PSScriptRoot 'protected\mihomo-protected.exe'
            $appProxyCfgBox.Text = Join-Path $script:AppPolicyDir 'protected\config.yaml'
            return
        }
        $chkAppEnable.Checked = [bool]$p.Enabled
        $chkAppHosting.Checked = ($null -eq $p.ServiceHosting) -or [bool]$p.ServiceHosting
        $chkSystemDns.Checked = [bool]$p.ProtectSystemDns
        $chkStrictExit.Checked = ($p.Verification.StrictExit -eq $true)
        foreach ($a in @($p.Applications)) {
            if ($null -eq $a) { continue }
            if ($a.PackageFamily) {
                Add-AppPackageSelection $a.PackageFamily
            } else {
                $role = if ($a.Role -eq 'Helper') { 'Helper' } else { 'Application' }
                [void]$appList.Items.Add("$role|$($a.Path)")
            }
        }
        if ($p.ProtectedProxy) {
            $appProxyExeBox.Text = "$($p.ProtectedProxy.Executable)"
            $appProxyCfgBox.Text = "$($p.ProtectedProxy.Config)"
            $appPortBox.Text = "$($p.ProtectedProxy.Port)"
            $appHopsBox.Text = (@($p.ProtectedProxy.FirstHops | ForEach-Object { Format-HopLine $_ }) -join "`r`n")
        }
        if ($p.Verification) {
            $chkPeriodicExit.Checked = !$chkStrictExit.Checked -and ($p.Verification.PeriodicExit -eq $true)
            if ($p.Verification.IntervalSeconds -ge 60 -and $p.Verification.IntervalSeconds -le 3600) {
                $appState.IntervalSeconds = [int]$p.Verification.IntervalSeconds
            }
            $appObserverBox.Text = "$($p.Verification.ObserverUrl)"
            $appExitBox.Text = (@($p.Verification.ExpectedExitIps) -join "`r`n")
        }
    } finally {
        Update-AppHostingHint
    }
}

function Build-AppPolicyFromUi {
    if ($chkAppEnable.Checked -and $chkSystemDns.Checked -and !$chkAppHosting.Checked) {
        throw (T '整机系统 DNS 保护需要系统服务托管。' 'System DNS protection requires service hosting.')
    }
    $apps = @(Get-SelectedApps)
    $port = 0
    if (![int]::TryParse($appPortBox.Text.Trim(), [ref]$port)) { throw (T '受保护端口必须是数字。' 'Protected port must be a number.') }
    $exits = @($appExitBox.Text -split '[\s,;]+' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    $verification = [ordered]@{ ExpectedExitIps = $exits; IntervalSeconds = $appState.IntervalSeconds }
    $hops = @(ConvertFrom-HopLines $appHopsBox.Text)
    if ($chkStrictExit.Checked) {
        if ($chkAppEnable.Checked -and (!$chkAppHosting.Checked -or !($hops | Where-Object { $_.Protocol -eq 'tcp' }) -or
            !$exits.Count -or $appObserverBox.Text.Trim() -notmatch '^https://[^/\s]+')) {
            throw (T '严格保护需要服务托管、TCP 首跳、HTTPS 观测地址和预期出口 IP。' 'Strict protection needs service hosting, a TCP hop, an HTTPS observer and expected IPs.')
        }
        $verification.StrictExit = $true
    } elseif ($chkPeriodicExit.Checked) {
        if ($chkAppEnable.Checked -and $appObserverBox.Text.Trim() -notmatch '^https://[^/\s]+') {
            throw (T '定时检测需要 HTTPS 观测地址。' 'Periodic checks require an HTTPS observer URL.')
        }
        $verification.PeriodicExit = $true
    }
    if ($chkAppEnable.Checked -and 'Claude_pzs8sxrjxfjjc' -in @($apps.PackageFamily)) {
        throw (T '请先退出旧版受保护应用，按迁移说明关闭旧策略。Claude 由独立专项程序管理。' 'Quit protected apps and disable the legacy policy before migration. Use the separate Claude protection app.')
    }
    if ($appObserverBox.Text.Trim()) { $verification.ObserverUrl = $appObserverBox.Text.Trim() }
    [ordered]@{
        SchemaVersion  = 1
        Enabled        = $chkAppEnable.Checked
        ServiceHosting = $chkAppHosting.Checked
        ProtectSystemDns = $chkSystemDns.Checked
        Applications   = $apps
        ProtectedProxy = [ordered]@{
            Executable = $appProxyExeBox.Text.Trim()
            Config     = $appProxyCfgBox.Text.Trim()
            Port       = $port
            FirstHops  = $hops
        }
        Verification   = $verification
    }
}

function Get-SelectedApps {
    $apps = @()
    foreach ($item in $appList.Items) {
        $parts = "$item".Split('|', 2)
        if ($parts[0] -in @('ChatGPT (MSIX)', 'Legacy MSIX')) {
            $apps += [ordered]@{ PackageFamily = $parts[1]; Role = 'Application' }
            continue
        }
        $entry = [ordered]@{ Path = $parts[1]; Role = $parts[0] }
        if ($parts[0] -eq 'Helper') { $entry.SharedScopeAcknowledged = $true }
        $apps += $entry
    }
    return $apps
}

function Get-RunningSelection($apps) {
    $paths = @{}; $families = @{}
    foreach ($a in $apps) {
        if ($a.PackageFamily) { $families[$a.PackageFamily] = if ($a.PackageFamily -eq 'Claude_pzs8sxrjxfjjc') { 'Claude' } else { 'ChatGPT' } }
        elseif ($a.Path) { $paths[$a.Path] = [IO.Path]::GetFileName($a.Path) }
    }
    if (!$paths.Count -and !$families.Count) { return }
    if ($families.Count -and !$appState.PackageReader) {
        # Reuse the signed package identity check without locking the installed EXE during upgrades.
        $assembly = [Reflection.Assembly]::Load([IO.File]::ReadAllBytes($script:AppGuardExe))
        $appState.PackageReader = $assembly.GetType('MihomoAppGuard.PackageProcessTags', $true)
    }
    $reader = $appState.PackageReader
    $found = @{}
    foreach ($process in [Diagnostics.Process]::GetProcesses()) {
        try {
            if ($families.Count -and $process.SessionId -gt 0) {
                $family = $reader::FamilyOf($process.Id)
                if ($family -and $families.ContainsKey($family)) { $found[$families[$family]] = $true }
            }
            if ($paths.Count) {
                $image = $process.MainModule.FileName
                if ($image -and $paths.ContainsKey($image)) { $found[$paths[$image]] = $true }
            }
        } catch [System.ComponentModel.Win32Exception] { } catch [InvalidOperationException] { }
        finally { $process.Dispose() }
    }
    $found.Keys | Sort-Object
}

function Set-LaunchHint([string]$message, [bool]$warning) {
    $appLaunchHint.ForeColor = if ($warning) { $warnAmber } else { $textMuted }
    $appLaunchHint.Text = $message
    $detailsTip.SetToolTip($appLaunchHint, $message)
    if ($warning -and $appPanel.Visible) { $appPanel.ScrollControlIntoView($appLaunchHint) }
}

function Show-RunningWarning($apps) {
    try { $open = @(Get-RunningSelection $apps) }
    catch {
        Set-LaunchHint (T '无法确认哪些应用正在运行。请先退出受保护应用，待规则就绪再启动。' 'Cannot check running apps. Quit selected apps and wait for active rules before starting them.') $true
        return
    }
    if ($open.Count) {
        $names = $open -join ', '
        Set-LaunchHint (T "检测到 $names 正在运行。新增应用须先退出，再申请保护。" "$names is running. Close newly selected apps before applying.") $true
    } else {
        Set-LaunchHint (T '请等规则生效后再启动应用。安全启动会重新校验首跳和出口 IP。' 'Wait for active rules. Safe launch checks the first hop and exit IP again.') $false
    }
}

function Request-ChatGPTActivation([bool]$session, [string]$fingerprint) {
    # Use Explorer's desktop token. The helper independently rejects elevated callers.
    $lang = if ($script:IsZh) { 'zh' } else { 'en' }
    $arguments = "--launch-protected-package OpenAI.Codex_2p2nqsd0c76g0 --interactive --lang $lang --policy-fingerprint $fingerprint"
    if ($session) { $arguments += ' --session' }
    $shell = New-Object -ComObject Shell.Application
    $desktop = $shell.Windows().FindWindowSW([ref]0, [ref]$null, 8, [ref]0, 1)
    $desktop.Document.Application.ShellExecute($script:AppGuardExe, $arguments, $PSScriptRoot, 'open', 0)
}

function Complete-ChatGPTVerification($result) {
    $reply = ConvertFrom-AppGuardReply $result.Output
    $s = $reply.Status
    $appStatusText.Text = Format-AppStatus $reply "$($result.Error)"
    if (($s.StrictExit -and $s.StrictState -cne 'Ready') -or $s.LegacySpecializedPolicy -or
        ($chkStrictExit.Checked -and $s.StrictExit -ne $true) -or
        $s.PolicyFingerprint -cnotmatch '^[0-9a-f]{16}$' -or
        (Build-AppPolicyFromUi | ConvertTo-Json -Depth 8 -Compress) -cne $appState.AppliedForm -or
        $result.ExitCode -ne 0 -or !$reply.Ok -or !$s.RulesActive -or !$s.IdentityVerified -or
        !$s.ProxyListenerVerified -or !$s.LaunchPathVerified -or !$s.ProxyPathVerified -or
        !($s.Identities | Where-Object { $_.PackageFamily -eq 'OpenAI.Codex_2p2nqsd0c76g0' -and $_.Verified })) {
        Set-LaunchHint (T '未启动 ChatGPT。请检查应用身份、规则、专用代理监听、首跳和预期出口 IP。' 'Launch blocked. Check the package, rules, dedicated listener, first hop and expected exit IPs.') $true
        return
    }
    try {
        Request-ChatGPTActivation ($appState.LastSource -eq 'session') $s.PolicyFingerprint
        Set-LaunchHint (T '已请求普通用户桌面复核并启动 ChatGPT。' 'Requested final checks and launch on the user desktop.') $false
    } catch {
        Set-LaunchHint (T '无法通过 Windows 桌面请求安全启动，请检查资源管理器。' 'Could not request safe launch. Check Windows Explorer.') $true
    }
}

function Start-ChatGPTSafely {
    try {
        $policy = Build-AppPolicyFromUi
        if (!$policy.Enabled -or 'OpenAI.Codex_2p2nqsd0c76g0' -notin @($policy.Applications.PackageFamily) -or
            !$policy.Verification.ObserverUrl -or !$policy.Verification.ExpectedExitIps.Count -or
            ($policy | ConvertTo-Json -Depth 8 -Compress) -cne $appState.AppliedForm) {
            Set-LaunchHint (T '请选中 ChatGPT (MSIX)，填写观测 URL、预期出口 IP，并应用保护设置。' 'Select ChatGPT (MSIX), set the observer URL and expected exit IPs, then apply protection.') $true
            return
        }
        if (Get-RunningSelection @(@{ PackageFamily = 'OpenAI.Codex_2p2nqsd0c76g0' })) {
            Set-LaunchHint (T '请完全退出 ChatGPT 桌面版及其后台进程，再安全启动。' 'Quit ChatGPT Desktop and its background processes before safe launch.') $true
            return
        }
        $arguments = @('--verify-now')
        if ($appState.LastSource -eq 'session') { $arguments += '--session' }
        $msg = T '正在核验保护规则、首跳和出口 IP…' 'Checking rules, first hop and exit IP...'
        Set-LaunchHint $msg $false
        Start-AppGuardStep $arguments $msg { param($r) Complete-ChatGPTVerification $r }
    } catch { Set-LaunchHint $_.Exception.Message $true }
}

function Test-AdminOnlyDirectory([string]$dir) {
    # Owner and every write-capable allow ACE must be SYSTEM or Administrators. The service creates and locks it.
    if (!(Test-Path -LiteralPath $dir -PathType Container)) { return $false }
    $item = Get-Item -LiteralPath $dir -Force
    if (($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { return $false }
    $acl = Get-Acl -LiteralPath $dir
    $trusted = @('S-1-5-18', 'S-1-5-32-544')
    $ownerSid = try { ([Security.Principal.NTAccount]$acl.Owner).Translate([Security.Principal.SecurityIdentifier]).Value } catch { '' }
    if ($trusted -notcontains $ownerSid) { return $false }
    $writeMask = [Security.AccessControl.FileSystemRights]'WriteData, AppendData, WriteAttributes, WriteExtendedAttributes, Delete, DeleteSubdirectoriesAndFiles, ChangePermissions, TakeOwnership'
    foreach ($ace in $acl.Access) {
        if ($ace.AccessControlType -ne 'Allow' -or ([int64]$ace.FileSystemRights -band [int64]$writeMask) -eq 0) { continue }
        $sid = try { $ace.IdentityReference.Translate([Security.Principal.SecurityIdentifier]).Value } catch { '' }
        if ($trusted -notcontains $sid) { return $false }
    }
    return $true
}

function Write-PendingPolicy($policy) {
    # Written inside the admin-only policy directory so no unprivileged process can swap it before the CLI reads it.
    $dir = Join-Path $script:AppPolicyDir 'pending'
    if (!(Test-AdminOnlyDirectory $script:AppPolicyDir) -or !(Test-AdminOnlyDirectory $dir)) {
        throw (T '应用保护数据目录尚未被服务锁定为仅管理员可写，已拒绝写入。请确认 MihomoAppGuard 服务已启动后重试。' 'The application protection data folder is not locked to administrators yet, so nothing was written. Make sure the MihomoAppGuard service has started, then retry.')
    }
    $path = Join-Path $dir ('policy-' + [guid]::NewGuid().ToString('N') + '.json')
    [IO.File]::WriteAllText($path, ($policy | ConvertTo-Json -Depth 6), [Text.UTF8Encoding]::new($false))
    return $path
}

function Start-AppGuardStep([string[]]$arguments, [string]$label, [scriptblock]$onDone) {
    $appState.Steps.Enqueue(@{ Args = $arguments; Label = $label; OnDone = $onDone })
    if ($null -eq $appState.Pending) { Invoke-NextAppGuardStep }
}

function Invoke-NextAppGuardStep {
    if ($appState.Steps.Count -eq 0) { $appState.Busy = $false; Update-AppButtons; return }
    $step = $appState.Steps.Dequeue()
    $appState.Busy = $true
    Update-AppButtons
    if ($step.Label) { Show-ActionStage $step.Label }
    $psi = [Diagnostics.ProcessStartInfo]::new($script:AppGuardExe, ($step.Args | ForEach-Object { if ($_ -match '\s') { '"' + $_ + '"' } else { $_ } }) -join ' ')
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    try {
        $proc = [Diagnostics.Process]::Start($psi)
        $appState.Pending = @{ Process = $proc; Step = $step; Out = $proc.StandardOutput.ReadToEndAsync(); Err = $proc.StandardError.ReadToEndAsync(); Started = [DateTime]::UtcNow }
        $appStepTimer.Start()
    } catch {
        $appState.Pending = $null
        & $step.OnDone @{ ExitCode = -1; Output = ''; Error = $_.Exception.Message }
        if ($null -eq $appState.Pending) { Invoke-NextAppGuardStep }
    }
}

$appStepTimer = [Windows.Forms.Timer]::new()
$appStepTimer.Interval = 250
$appStepTimer.Add_Tick({
    $pending = $appState.Pending
    if ($null -eq $pending) { $appStepTimer.Stop(); return }
    $proc = $pending.Process
    if (!$proc.HasExited) {
        # The service can still commit a change after the client disconnects.
        # Let mutating commands return through their own IPC timeout and completion handler.
        if ($pending.Step.Args[0] -in @('--apply', '--disable')) { return }
        if (([DateTime]::UtcNow - $pending.Started).TotalSeconds -gt 85) {
            try { $proc.Kill() } catch { }
            if (!$proc.HasExited) { return }
        } else { return }
    }
    $appStepTimer.Stop()
    $result = @{ ExitCode = $(try { $proc.ExitCode } catch { -1 }); Output = $pending.Out.Result; Error = $pending.Err.Result }
    $proc.Dispose()
    $appState.Pending = $null
    try { & $pending.Step.OnDone $result } catch { Show-ActionStage "$($_.Exception.Message)" }
    # OnDone may already have started a follow-up step.
    if ($null -eq $appState.Pending) { Invoke-NextAppGuardStep }
})

function ConvertFrom-AppGuardReply([string]$text) {
    $line = @($text -split "`r?`n" | Where-Object { $_.TrimStart().StartsWith('{') } | Select-Object -Last 1)
    if (!$line) { return $null }
    try { return ($line[0] | ConvertFrom-Json) } catch { return $null }
}

function Format-AppStatus($reply, [string]$fallback) {
    if ($null -eq $reply) { return $fallback }
    if ($reply.Ok -eq $false -and $null -eq $reply.Status) { return (T '错误：' 'Error: ') + "$($reply.Error)" }
    $s = $reply.Status
    if ($null -eq $s) { return $fallback }
    $yes = T '是' 'yes'; $no = T '否' 'no'
    $lines = @()
    if (!$s.PolicyEnabled) {
        $lines += T '应用保护未开启。全局保护不受影响。' 'Application Protection is off. Global Protection is unaffected.'
    } else {
        if ($s.LegacySpecializedPolicy) {
            $lines += T '发现旧版专项策略。请退出相关应用并按迁移说明操作。' 'Legacy policy detected. Close the apps and follow the migration guide.'
        }
        if ($s.StrictExit) {
            $title = switch ($s.StrictState) {
                'Ready' { T '已就绪' 'Ready' }
                'Pending' { T '待确认，暂停安全启动' 'Pending, safe launch paused' }
                'Checking' { T '正在核验' 'Checking' }
                'Isolated' { T '已隔离' 'Isolated' }
                'IsolationFailed' { T '隔离失败，请立即退出应用' 'Isolation failed. Quit protected apps now.' }
                default { T '状态未知' 'Unknown' }
            }
            $lines += (T '严格出口保护  ' 'Strict exit  ') + $title + '  ' + $s.StrictReason
        }
        $lines += (T '规则生效：' 'Rules active: ') + $(if ($s.RulesActive) { $yes } else { $no }) + "  ($($s.RulesState), $($s.Hosting))"
        $verified = @($s.Identities | Where-Object { $_.Verified }).Count
        $total = @($s.Identities).Count
        $lines += (T '程序身份已校验：' 'Application identity verified: ') + $(if ($s.IdentityVerified) { $yes } else { $no }) + "  ($verified/$total)"
        $lines += (T '代理监听已校验：' 'Proxy listener verified: ') + $(if ($s.ProxyListenerVerified) { $yes } else { $no }) + "  ($($s.Proxy.State); $($s.Proxy.Listener))"
        $lines += (T '首跳：' 'First hop: ') + "$($s.FirstHopCheck.Verdict)"
        if ($s.StrictExit -or $s.PeriodicExit -eq $true) {
            $lines += (T '公网出口检测中，上次结果：' 'Exit monitoring, last result: ') + "$($s.EgressCheck.Verdict)"
        } elseif ($s.PeriodicExit -isnot [bool]) {
            $lines += (T '出口检测模式未知，上次结果：' 'Exit mode unknown, last result: ') + "$($s.EgressCheck.Verdict)"
        } elseif ($s.ObserverConfigured) {
            $lines += (T '出口仅按需校验，上次结果：' 'On-demand exit checks, last result: ') + "$($s.EgressCheck.Verdict)"
        } else {
            $lines += T '公网出口检测已关闭' 'Public IP checks off'
        }
        if ($s.Dns -like 'SYSTEM_DNS_RESTRICTED:*') {
            $lines += T '整机系统 DNS：已限制到专用解析器' 'System DNS: restricted to the dedicated resolver'
        } elseif ($s.Dns -like 'SYSTEM_DNS_CLOSED:*') {
            $lines += T '整机系统 DNS：规则保持，专用解析器未就绪' 'System DNS: rules active, dedicated resolver unavailable'
        } elseif ($s.Dns -like 'SYSTEM_DNS_UNVERIFIED:*') {
            $lines += T '整机系统 DNS：规则未确认' 'System DNS: rules unverified'
        } else {
            $lines += T '系统 DNS 保护未开启' 'System DNS protection is off'
        }
        if ($s.NativeIceAddressPrivacy -eq 'APP_CONTROLLED') {
            $lines += T 'WebRTC 候选地址由应用控制' 'The app controls its WebRTC candidate addresses'
        }
    }
    if ($s.LastError) { $lines += (T '最近错误：' 'Last error: ') + "$($s.LastError)" }
    return ($lines -join "`r`n")
}

function Update-AppButtons {
    $available = Get-AppGuardAvailable
    $busy = $appState.Busy
    foreach ($field in @($chkAppEnable, $chkAppHosting, $chkSystemDns, $chkStrictExit, $appProxyExeBox, $appProxyCfgBox, $appPortBox, $appHopsBox, $appObserverBox, $appExitBox)) { $field.Enabled = !$busy }
    $chkPeriodicExit.Enabled = !$busy -and !$chkStrictExit.Checked
    foreach ($b in @($appApplyBtn, $appVerifyBtn, $appLaunchBtn, $appDisableBtn, $appRefreshBtn, $appAddBtn, $appAddHelperBtn, $appRemoveBtn)) { $b.Enabled = $available -and !$busy }
    if (!$available) { $appStatusText.Text = T '未安装 MihomoAppGuard.exe，应用保护不可用。全局保护不受影响。' 'MihomoAppGuard.exe is not installed; Application Protection is unavailable. Global Protection is unaffected.' }
}

function Request-AppStatus {
    if (!(Get-AppGuardAvailable) -or $appState.Busy) { return }
    $args1 = @('--status')
    if ($appState.LastSource -eq 'session') { $args1 += '--session' }
    Start-AppGuardStep $args1 $null {
        param($r)
        $reply = ConvertFrom-AppGuardReply $r.Output
        $fallback = if ($r.ExitCode -ne 0 -and !$reply) {
            (T '无法连接应用保护服务：' 'Cannot reach the application protection service: ') + ("$($r.Error)".Trim())
        } else { '' }
        $appStatusText.Text = Format-AppStatus $reply $fallback
        $appStatusText.ForeColor = if ($reply -and $reply.Status -and $reply.Status.PolicyEnabled -and (!$reply.Status.RulesActive -or ($reply.Status.StrictExit -and $reply.Status.StrictState -ne 'Ready'))) { $errRed } else { $textPrimary }
        $detailsTip.SetToolTip($appStatusText, $appStatusText.Text)
    }
}

function Start-AppSessionHost {
    if ($appState.SessionHost -and !$appState.SessionHost.HasExited) { return }
    $psi = [Diagnostics.ProcessStartInfo]::new($script:AppGuardExe, "--session --parent $PID")
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $appState.SessionHost = [Diagnostics.Process]::Start($psi)
}

function Stop-AppSessionHost {
    if ($appState.SessionHost -and !$appState.SessionHost.HasExited) {
        try { $appState.SessionHost.Kill(); [void]$appState.SessionHost.WaitForExit(5000) } catch { }
    }
    $appState.SessionHost = $null
}

function Add-AppPackageSelection([string]$family) {
    $label = switch ($family) {
        'OpenAI.Codex_2p2nqsd0c76g0' { 'ChatGPT (MSIX)' }
        'Claude_pzs8sxrjxfjjc' { 'Legacy MSIX' }
        default { throw "Unsupported MSIX package family: $family" }
    }
    $item = "$label|$family"
    if (!$appList.Items.Contains($item)) { [void]$appList.Items.Add($item) }
}

$appAddBtn.Add_Click({ $appAddMenu.Show($appAddBtn, [Drawing.Point]::new(0, $appAddBtn.Height)) })
$appAddChatGptItem.Add_Click({ Add-AppPackageSelection 'OpenAI.Codex_2p2nqsd0c76g0' })
$appAddExeItem.Add_Click({
    $dlg = [Windows.Forms.OpenFileDialog]::new()
    $dlg.Filter = 'Programs (*.exe)|*.exe'
    try { if ($dlg.ShowDialog($form) -eq 'OK') { [void]$appList.Items.Add("Application|$($dlg.FileName)") } } finally { $dlg.Dispose() }
})
$appAddHelperBtn.Add_Click({
    $msg = T '辅助进程（例如 msedgewebview2.exe）由多个程序共用。选择它会限制所有委托给它的程序，而它未承载的请求不在保护范围内。继续？' 'Helpers such as msedgewebview2.exe are shared. Selecting one restricts every program that delegates to it, and requests it does not carry are not covered. Continue?'
    if ([Windows.Forms.MessageBox]::Show($msg, $appName, 'YesNo', 'Warning', 'Button2') -ne 'Yes') { return }
    $dlg = [Windows.Forms.OpenFileDialog]::new()
    $dlg.Filter = 'Programs (*.exe)|*.exe'
    try { if ($dlg.ShowDialog($form) -eq 'OK') { [void]$appList.Items.Add("Helper|$($dlg.FileName)") } } finally { $dlg.Dispose() }
})
$appRemoveBtn.Add_Click({ if ($appList.SelectedIndex -ge 0) { $appList.Items.RemoveAt($appList.SelectedIndex) } })
$appRefreshBtn.Add_Click({ Request-AppStatus })
$chkAppEnable.Add_Click({ if ($chkAppEnable.Checked) { Show-RunningWarning @(Get-SelectedApps) } })
$appLaunchBtn.Add_Click({ Start-ChatGPTSafely })
$appVerifyBtn.Add_Click({
    $a = @('--verify-now'); if ($appState.LastSource -eq 'session') { $a += '--session' }
    Start-AppGuardStep $a (T '正在校验受保护路径…' 'Verifying the protected path...') { param($r) $appStatusText.Text = Format-AppStatus (ConvertFrom-AppGuardReply $r.Output) "$($r.Error)" }
})

$appDisableBtn.Add_Click({
    $msg = T '关闭应用保护会移除所选程序的出站限制，它们将可以直接联网。确定关闭吗？' 'Disabling Application Protection removes the restrictions on the selected programs; they will be able to connect directly. Disable?'
    if ([Windows.Forms.MessageBox]::Show($msg, $appName, 'YesNo', 'Warning', 'Button2') -ne 'Yes') { return }
    $a = @('--disable'); if ($appState.LastSource -eq 'session') { $a += '--session' }
    Start-AppGuardStep $a (T '正在关闭应用保护…' 'Disabling Application Protection...') {
        param($r)
        $reply = ConvertFrom-AppGuardReply $r.Output
        if ($r.ExitCode -eq 0) {
            $chkAppEnable.Checked = $false
            if ($appState.LastSource -eq 'session') { Stop-AppSessionHost; $appState.LastSource = 'service' }
            Show-ActionStage (T '应用保护已关闭。' 'Application Protection disabled.')
        } else {
            Show-ActionStage ((T '关闭失败，原有规则保留：' 'Disable failed; existing rules were kept: ') + "$($reply.Error) $($r.Error)")
        }
        $appStatusText.Text = Format-AppStatus $reply "$($r.Error)"
    }
})

function Complete-AppApply($r) {
    $reply = ConvertFrom-AppGuardReply $r.Output
    if ($appState.PendingFile) { Remove-Item -LiteralPath $appState.PendingFile -Force -ErrorAction SilentlyContinue }
    if ($r.ExitCode -eq 0) {
        $appState.AppliedForm = $appState.PendingForm
        $msg = if ($reply.Status.StrictExit -and $reply.Status.StrictState -ne 'Ready') {
            T '严格出口保护尚未就绪。请查看状态并等待确认。' 'Strict protection is not ready. Wait for confirmation and check status.'
        } elseif ($reply.Status.RulesActive) {
            T '应用保护规则已生效。' 'Application rules are active.'
        } elseif (!$chkAppEnable.Checked) {
            T '应用保护已关闭。' 'Application Protection disabled.'
        } else {
            T '设置已保存，保护尚未确认。请刷新状态。' 'Settings saved. Protection is unconfirmed. Refresh status.'
        }
        if ($null -ne $state.Session) {
            $msg += T ' 全局规则继续生效；如其阻止专用代理连接，受保护程序将离线。' ' Global rules still apply. If they block the dedicated proxy, protected programs remain offline.'
        }
        Show-ActionStage $msg
    }
    else { Show-ActionStage ((T '应用未完成，请刷新并检查实际规则状态：' 'Apply did not complete. Refresh and check the effective rule status: ') + ("$($reply.Error) $($r.Error)".Trim())) }
    $appStatusText.Text = Format-AppStatus $reply "$($r.Error)"
}

# Plain script blocks (no GetNewClosure) so tray functions and controls stay in scope; step context lives in $appState.
$appApplyBtn.Add_Click({
    try {
        $policy = Build-AppPolicyFromUi
        $appState.PendingForm = $policy | ConvertTo-Json -Depth 8 -Compress
        $appState.PendingFile = Write-PendingPolicy $policy
    } catch {
        [void][Windows.Forms.MessageBox]::Show($_.Exception.Message, $appName, 'OK', 'Error')
        return
    }
    $appState.WasSession = ($appState.LastSource -eq 'session')
    if ($policy.ServiceHosting -or !$policy.Enabled) {
        # Hosting on (or disabling): the service installs persistent rules first; only then may the session host stop.
        Start-AppGuardStep @('--apply', $appState.PendingFile) (T '正在应用（服务托管）…' 'Applying (service-hosted)...') {
            param($r)
            Complete-AppApply $r
            if ($r.ExitCode -eq 0) {
                $appState.LastSource = 'service'
                if ($appState.WasSession) { Stop-AppSessionHost }
            }
        }
    } else {
        # Hosting off: the tray-bound session host installs its rules first; then the service drops persistent rules.
        Start-AppSessionHost
        Start-AppGuardStep @('--apply', $appState.PendingFile, '--session') (T '正在启动会话托管…' 'Starting session hosting...') {
            param($r)
            if ($r.ExitCode -ne 0) { Complete-AppApply $r; return }
            $appState.LastSource = 'session'
            Start-AppGuardStep @('--apply', $appState.PendingFile) (T '正在移交给会话托管…' 'Handing over to session hosting...') {
                param($r2)
                Complete-AppApply $r2
            }
        }
    }
    # Send apply first. Process enumeration and user interaction must not delay the block.
    if ($policy.Enabled) { Show-RunningWarning $policy.Applications }
})

$appStatusTimer = [Windows.Forms.Timer]::new()
$appStatusTimer.Interval = 15000
$appStatusTimer.Add_Tick({ if ($form.Visible -and $tabs.SelectedTab -eq $appProtectionPage) { Request-AppStatus } })
$tabs.Add_SelectedIndexChanged({ if ($tabs.SelectedTab -eq $appProtectionPage) { Request-AppStatus } })

function Initialize-AppProtection {
    Load-AppPolicyIntoUi
    if ($chkAppEnable.Checked) {
        try { $appState.AppliedForm = Build-AppPolicyFromUi | ConvertTo-Json -Depth 8 -Compress } catch { $appState.AppliedForm = $null }
    }
    Update-AppButtons
    if (!(Get-AppGuardAvailable)) { return }
    $p = Read-StoredAppPolicy
    if ($p -and $p.Enabled -and $p.ServiceHosting -eq $false) {
        # Session-hosted protection exists only while a tray runs. Start it again for this tray.
        Start-AppSessionHost
        $appState.LastSource = 'session'
    }
    $appStatusTimer.Start()
}

function Get-AppProtectionExitWarning {
    if ($appState.SessionHost -and !$appState.SessionHost.HasExited) {
        return T '应用保护由本托盘会话托管，退出后所选程序的限制会立即失效。' 'Application Protection is hosted by this tray session; the selected programs lose their restrictions as soon as the tray exits.'
    }
    return $null
}

function Stop-AppProtectionUi {
    $appStatusTimer.Stop(); $appStatusTimer.Dispose()
    $appStepTimer.Stop(); $appStepTimer.Dispose()
    # The session host exits by itself when this tray process exits; service-hosted rules are unaffected.
}
