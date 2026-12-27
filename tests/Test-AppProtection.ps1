#Requires -Version 5.1
# Exercise the real controls without showing a window, contacting the service or launching an app.
[CmdletBinding()]
param([string]$OutputDirectory)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
if (!$OutputDirectory) { $OutputDirectory = Join-Path $root 'build' }
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
$script:IsZh = $false
function T($zh, $en) { if ($script:IsZh) { $zh } else { $en } }
function Set-CardChrome($panel) {}
function Set-SecondaryButtonStyle($button) {}
function New-AppearanceFont { [Drawing.SystemFonts]::MessageBoxFont }
function Assert-Tray($ok, $name) { if (!$ok) { throw "Failed $name" } }
$appearance = @{Size=9}
$tabs = [Windows.Forms.TabControl]::new()
$appProtectionPage = [Windows.Forms.TabPage]::new()
$detailsTip = [Windows.Forms.ToolTip]::new()
$winBg = [Drawing.Color]::White
$warnAmber = [Drawing.Color]::Orange
$textPrimary = $textMuted = [Drawing.Color]::Black
. (Join-Path $root 'AppProtection.ps1')
$script:AppGuardExe = Join-Path $OutputDirectory 'MihomoAppGuard.exe'
try {
    # Exercise the exact compiled tray types and parser without opening any
    # live pipe. A read-only image load must not hold an upgrade lock.
    $image = [Reflection.Assembly]::Load([IO.File]::ReadAllBytes($script:AppGuardExe))
    Assert-Tray ([ClashKillSwitch].Assembly -eq $image -and [KillSwitchOptions].Assembly -eq $image) 'compiled tray guard'
    $reader=$image.GetType('MihomoAppGuard.AppGuardClient',$true)
    $parser=$image.GetType('MihomoAppGuard.PolicyJson',$true)
    $reply=$parser::ParseValue('{"Ok":true,"Mode":"rule"}')
    Assert-Tray ($reader.GetMethod('Send').GetParameters().Length -eq 6 -and $reply['Ok'] -is [bool] -and $reply['Ok']) 'embedded status client'
    $lockCheck=[IO.File]::Open($script:AppGuardExe,'Open','Read','None')
    $lockCheck.Dispose()
    $exe = [Diagnostics.Process]::GetCurrentProcess().MainModule.FileName
    $name = [IO.Path]::GetFileName($exe)
    $wrong = Join-Path $env:TEMP $name
    Assert-Tray (!(Get-RunningSelection @(@{Path=$wrong}))) 'same filename at another path is ignored'
    Show-RunningWarning @(@{Path=$exe})
    Assert-Tray ($appLaunchHint.Text.Contains($name) -and $appLaunchHint.ForeColor -eq $warnAmber) 'running application warning'
    $family = 'OpenAI.Codex_2p2nqsd0c76g0'
    $null = Get-RunningSelection @(@{PackageFamily=$family})
    $reader = $appState.PackageReader
    Assert-Tray ($reader::FamilyOf($PID) -ne $family) 'package detection uses actual identity'
    Assert-Tray ($appLaunchBtn.Bottom -le $appLaunchHint.Top -and $appLaunchHint.Bottom -le $appStatusCard.Height) 'controls fit'
    $script:steps = 0
    $script:activations = 0
    $script:open = $false
    function Get-RunningSelection($apps) { if ($script:open) { 'ChatGPT' } }
    function Request-ChatGPTActivation($session, $fingerprint) { if ($fingerprint -cne '0011223344556677') { throw 'fingerprint' }; $script:activations++; $script:sessionRequested = $session }
    function Start-AppGuardStep($arguments,$label,$onDone) {
        $script:steps++
        $script:command = $arguments -join ' '
        & $onDone @{ ExitCode=0; Output=($script:reply | ConvertTo-Json -Depth 8 -Compress) }
    }
    $chkAppEnable.Checked = $true
    $appPortBox.Text = '17890'
    $appHopsBox.Text = 'tcp 203.0.113.10:443'
    $appObserverBox.Text = 'https://observer.invalid/ip'
    $appExitBox.Text = '198.51.100.7'
    $initial = Build-AppPolicyFromUi
    Assert-Tray (!$initial.Verification.PeriodicExit -and !$initial.Verification.StrictExit) 'observer alone does not enable monitoring'
    $chkPeriodicExit.Checked = $true
    Assert-Tray ((Build-AppPolicyFromUi).Verification.PeriodicExit -eq $true) 'advisory opt-in'
    $appObserverBox.Clear()
    $bad=$false
    try { $null=Build-AppPolicyFromUi } catch { $bad=$true }
    Assert-Tray $bad 'advisory requires observer'
    $appObserverBox.Text = 'https://observer.invalid/ip'
    $chkPeriodicExit.Checked = $false
    $script:reply = @{Ok=$true; Status=@{
        PolicyEnabled=$true; RulesActive=$true; IdentityVerified=$true; ProxyListenerVerified=$true; ProxyPathVerified=$true
        PolicyFingerprint='0011223344556677'; LaunchPathVerified=$true; Identities=@(@{PackageFamily=$family; Verified=$true})
    }}
    $reply.Status.PeriodicExit = $false
    Assert-Tray ((Format-AppStatus $reply '').Contains('Public IP checks off')) 'no observer is normal'
    $reply.Status.ObserverConfigured = $true
    Assert-Tray ((Format-AppStatus $reply '').Contains('On-demand')) 'manual only'
    $reply.Status.PeriodicExit = $true
    Assert-Tray ((Format-AppStatus $reply '').Contains('Exit monitoring')) 'advisory status'
    $reply.Status.PeriodicExit = $false
    $appState.AppliedForm = Build-AppPolicyFromUi | ConvertTo-Json -Depth 8 -Compress
    Start-ChatGPTSafely
    Add-AppPackageSelection $family
    Start-ChatGPTSafely
    $appState.AppliedForm = Build-AppPolicyFromUi | ConvertTo-Json -Depth 8 -Compress
    $script:open = $true
    Start-ChatGPTSafely
    Assert-Tray ($steps -eq 0 -and $activations -eq 0) 'no launch for unselected, unsaved or running package'
    $script:open = $false
    foreach ($gate in 'RulesActive','IdentityVerified','ProxyListenerVerified','ProxyPathVerified','LaunchPathVerified') {
        $reply.Status[$gate] = $false
        Start-ChatGPTSafely
        $reply.Status[$gate] = $true
    }
    Assert-Tray ($steps -eq 5 -and !$activations) "verification refusal ($($appLaunchHint.Text))"
    Start-ChatGPTSafely
    Assert-Tray ($activations -eq 1 -and $command -eq '--verify-now' -and !$sessionRequested) 'service verification before launch'
    $appState.LastSource = 'session'
    Start-ChatGPTSafely
    Assert-Tray ($activations -eq 2 -and $command -eq '--verify-now --session' -and $sessionRequested) 'session verification before launch'
    $appExitBox.Clear()
    $appState.AppliedForm = Build-AppPolicyFromUi | ConvertTo-Json -Depth 8 -Compress
    Start-ChatGPTSafely
    Assert-Tray ($steps -eq 7 -and $activations -eq 2) 'missing expectation denied'
    $appExitBox.Text = '198.51.100.7'
    $chkAppHosting.Checked = $true
    $chkPeriodicExit.Checked = $true
    $chkStrictExit.Checked = $true
    Assert-Tray (!$chkPeriodicExit.Checked -and !$chkPeriodicExit.Enabled) 'strict supersedes advisory'
    foreach ($url in '', 'http://business.invalid/ip', 'https://192.0.2.1/ip') {
        $appCrossBox.Text = $url
        $bad = $false
        try { $null = Build-AppPolicyFromUi } catch { $bad=$true }
        Assert-Tray $bad 'business HTTPS domain required'
    }
    $appCrossBox.Text = 'https://business.invalid/ip'
    $p = Build-AppPolicyFromUi
    Assert-Tray ($p.Verification.StrictExit -eq $true -and $p.Verification.ExpectedExitIps.Count -eq 1) 'strict opt-in'
    $appState.AppliedForm = $p | ConvertTo-Json -Depth 8 -Compress
    foreach ($field in @($chkAppHosting,$appHopsBox,$appObserverBox,$appExitBox)) {
        $bad = $false
        if ($field -eq $chkAppHosting) { $field.Checked = $false } else { $saved=$field.Text; $field.Text='' }
        try { $null = Build-AppPolicyFromUi } catch { $bad=$true }
        if ($field -eq $chkAppHosting) { $field.Checked = $true } else { $field.Text=$saved }
        Assert-Tray $bad 'strict validation'
    }
    $reply.Status.StrictExit=$true
    foreach ($stateName in 'Isolated','Checking','IsolationFailed','Pending','Bogus') {
        $reply.Status.StrictState=$stateName
        Start-ChatGPTSafely
        Assert-Tray ((Format-AppStatus $reply '').Contains('Strict exit')) 'strict status visible'
    }
    Assert-Tray ($activations -eq 2) 'strict non-ready launches denied'
    $reply.Status.StrictState='Ready'
    foreach ($count in $null,1) {
        $reply.Status.StrictObserverCount=$count
        Start-ChatGPTSafely
        Assert-Tray ($activations -eq 2) 'older service cannot authorize strict launch'
    }
    $reply.Status.StrictReason='BusinessCheckRequired'
    Assert-Tray ((Format-AppStatus $reply '').Contains('Business check required')) 'business check guidance'
    $reply.Status.StrictReason=''
    $reply.Status.StrictObserverCount=2
    Assert-Tray ((Format-AppStatus $reply '').Contains('Other sites may use different exits')) 'ready does not promise every destination'
    $script:IsZh = $true
    Assert-Tray ((Format-AppStatus $reply '').Contains('分流时')) 'ready explains split routing in Chinese'
    $script:IsZh = $false
    Start-ChatGPTSafely
    Assert-Tray ($activations -eq 3) 'strict ready'
    Add-AppPackageSelection 'Claude_pzs8sxrjxfjjc'
    $legacyRejected=$false
    try { $null = Build-AppPolicyFromUi } catch { $legacyRejected=$true }
    Assert-Tray ($legacyRejected -and $appAddMenu.Items.Count -eq 2) 'no creation of specialized policies'
    Assert-Tray ($strictHint.Bottom -lt $appEditCard.Height -and $appPanel.Dock -eq 'Fill' -and $appActions.Dock -eq 'Bottom') 'strict controls fit above pinned actions'
    foreach ($button in $appApplyBtn,$appVerifyBtn,$appDisableBtn,$appRefreshBtn) {
        Assert-Tray ($button.Parent -eq $appActions -and $button.Bottom -lt $appActions.Height) 'pinned action fits'
    }
    function Read-StoredAppPolicy { return $script:storedPolicy }
    $script:storedPolicy = $p
    $script:storedPolicy.Verification.Remove('BusinessHost')
    Load-AppPolicyIntoUi
    Assert-Tray (!$appCrossBox.Text) 'legacy second observer is not the business host'
    $script:storedPolicy.Verification.Remove('CrossCheckUrl')
    Load-AppPolicyIntoUi
    Assert-Tray ($chkStrictExit.Checked -and !$chkPeriodicExit.Enabled) 'strict protection retained after reload'
    Assert-Tray ($appCrossBox.Enabled -and !$appCrossBox.Text) 'second observer defaults to empty'
    $appCrossBox.Text = 'https://OBSERVER.invalid./other'
    $bad = $false
    try { $null = Build-AppPolicyFromUi } catch { $bad=$true }
    Assert-Tray $bad 'duplicate host rejected'
    $appCrossBox.Text = 'https://second.invalid/ip'
    $script:storedPolicy = Build-AppPolicyFromUi
    $appCrossBox.Clear()
    Load-AppPolicyIntoUi
    Assert-Tray ($appCrossBox.Text -eq 'https://second.invalid/ip') 'cross-check saved and reloaded'
    $script:storedPolicy.Verification.Remove('CrossCheckUrl')
    $script:storedPolicy.Verification.Remove('BusinessHost')
    $script:storedPolicy.Verification.Remove('StrictExit')
    $script:storedPolicy.Verification.IntervalSeconds = 90
    Load-AppPolicyIntoUi
    Assert-Tray (!$chkPeriodicExit.Checked -and $chkPeriodicExit.Enabled -and $appObserverBox.Text -eq 'https://observer.invalid/ip') 'legacy URL retained for on-demand use'
    Assert-Tray (!$appCrossBox.Enabled -and !$appCrossBox.Text) 'legacy policy has no extra observer'
    $script:storedPolicy.Verification.PeriodicExit = $true
    Load-AppPolicyIntoUi
    $loaded = Build-AppPolicyFromUi
    Assert-Tray ($loaded.Verification.PeriodicExit -and $loaded.Verification.IntervalSeconds -eq 90) 'advisory interval survives reload'
    Assert-Tray ($chkPeriodicExit.Bottom -lt $chkStrictExit.Top) 'periodic and strict controls fit'
    'PASS advisory opt-in, manual observer, policy reload and custom interval'
    'PASS strict business domain required, legacy policy editing, old service launch blocked'
    'PASS tray warning, application identity, verification gates and session routing'
} finally {
    Stop-AppProtectionUi
    $detailsTip.Dispose()
    $appProtectionPage.Dispose()
    $tabs.Dispose()
}
