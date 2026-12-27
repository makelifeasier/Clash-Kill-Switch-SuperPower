#Requires -Version 5.1
# In-memory WinForms controls with no windows, live policy, account queries or IPC.
[CmdletBinding()]
param([switch]$Chinese)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
function T($zh, $en) { if ($Chinese) { $zh } else { $en } }
function Set-CardChrome($panel) {}
function Set-SecondaryButtonStyle($button) {}
function New-AppearanceFont { [Drawing.SystemFonts]::MessageBoxFont }
$appearance = @{Size=9}
$tabs = [Windows.Forms.TabControl]::new()
$appProtectionPage = [Windows.Forms.TabPage]::new()
$detailsTip = [Windows.Forms.ToolTip]::new()
$winBg = [Drawing.Color]::White
$warnAmber = [Drawing.Color]::Orange
$textPrimary = $textMuted = [Drawing.Color]::Black
. (Join-Path $PSScriptRoot '..\..\AppProtection.ps1')
function Read-StoredAppPolicy { $script:stored }
function Get-IsolationAccountFacts([string]$sid) { $script:facts }
function Show-AppIsolationPrompt([string]$message) { $script:prompt = $message; return $script:accepted }
$script:checks = 0
function Assert-Ui($ok, $label) {
    if (!$ok) { throw "Failed: $label" }
    $script:checks++
}
function Assert-UiDenied([scriptblock]$action, $label) {
    $denied = $false
    try { $null = & $action } catch { $denied = $true }
    Assert-Ui $denied $label
}
try {
    Load-AppPolicyIntoUi
    $chkAppEnable.Checked = $true
    $appHopsBox.Text = 'tcp 203.0.113.10:443'
    $appObserverBox.Text = 'https://observer.invalid/ip'
    $appExitBox.Text = '198.51.100.7'
    $appCrossBox.Text = 'https://business.invalid/ip'
    $chkStrictExit.Checked = $true
    $path = 'C:\Program Files\Example\example.exe'
    [void]$appList.Items.Add("Application|$path")
    $plain = Build-AppPolicyFromUi
    Assert-Ui (!$plain.Contains('Isolation') -and (Confirm-AppIsolation $plain)) 'ordinary policy unchanged'
    $sid = 'S-1-5-21-111-222-333-1002'
    $digest = 'ab' * 32
    $appDigestBox.Text = $digest
    foreach ($invalid in '', 'S-1-5-18', 'S-1-5-21-111-222-333-500', 'S-1-5-21-111-222-333-10000000000') {
        $appSidBox.Text = $invalid
        Assert-UiDenied { Build-AppPolicyFromUi } 'missing, builtin or invalid SID'
    }
    $appSidBox.Text = $sid
    foreach ($invalid in '', ('0' * 63), ('g' * 64)) {
        $appDigestBox.Text = $invalid
        Assert-UiDenied { Build-AppPolicyFromUi } 'missing or invalid digest'
    }
    $appDigestBox.Text = $digest
    foreach ($control in $chkAppEnable, $chkAppHosting, $chkStrictExit) {
        $control.Checked = $false
        Assert-UiDenied { Build-AppPolicyFromUi } 'service, strict and enabled required'
        $control.Checked = $true
    }
    [void]$appList.Items.Add('Application|C:\extra.exe')
    Assert-UiDenied { Build-AppPolicyFromUi } 'second app'
    $appList.Items.Clear()
    foreach ($invalid in 'Helper|C:\helper.exe','ChatGPT (MSIX)|OpenAI.Codex_2p2nqsd0c76g0','Legacy MSIX|Claude_pzs8sxrjxfjjc') {
        [void]$appList.Items.Add($invalid)
        Assert-UiDenied { Build-AppPolicyFromUi } 'invalid app type'
        $appList.Items.Clear()
    }
    [void]$appList.Items.Add("Application|$path")
    $policy = Build-AppPolicyFromUi
    $script:stored = $policy | ConvertTo-Json -Depth 8 | ConvertFrom-Json
    Load-AppPolicyIntoUi
    $loaded = Build-AppPolicyFromUi
    Assert-Ui ($appSidBox.ReadOnly -and $loaded.Isolation.AccountSid -ceq $sid -and $loaded.Isolation.ImageSha256 -ceq $digest) 'reload without repinning'
    $appSidBox.Text = 'S-1-5-21-111-222-333-1003'
    Assert-UiDenied { Build-AppPolicyFromUi } 'cannot change account'
    $appSidBox.Clear()
    $appDigestBox.Clear()
    Assert-UiDenied { Build-AppPolicyFromUi } 'cannot drop isolation'
    Load-AppPolicyIntoUi
    Assert-UiDenied { Confirm-AppIsolation $loaded } 'no exclusive use declaration'
    $chkDedicatedAccount.Checked = $true
    $valid = @{ Name='Example'; Sid=$sid; Current=$false; Admin=$false; Local=$true; Enabled=$true }
    foreach ($flag in 'Current','Admin','Local','Enabled') {
        $script:facts = $valid.Clone()
        $script:facts[$flag] = !$valid[$flag]
        Assert-UiDenied { Confirm-AppIsolation $loaded } $flag
    }
    $script:facts = $valid
    $script:accepted = $false
    Assert-Ui (!(Confirm-AppIsolation $loaded)) 'cancel'
    $script:accepted = $true
    Assert-Ui ((Confirm-AppIsolation $loaded) -and $script:prompt.Contains($path) -and $script:prompt.Contains($digest) -and $script:prompt.Contains($sid)) 'explicit confirmation'
    $appDigestBox.Text = 'cc' * 32
    Assert-Ui (!$chkDedicatedAccount.Checked) 'digest changes invalidate declaration'
    $reply = @{Ok=$true; Status=@{PolicyEnabled=$true; IsolationAccountSid=$sid; IsolationImageVerified=$false}}
    $unverified = Format-AppStatus $reply ''
    $reply.Status.IsolationImageVerified = $true
    Assert-Ui ($unverified.Contains($sid) -and $unverified.Contains('SHA-256') -and $unverified -cne (Format-AppStatus $reply '')) 'image verification status'
    $script:stored = $plain
    Load-AppPolicyIntoUi
    Assert-Ui (!$appSidBox.Text -and !$appDigestBox.Text -and !$appSidBox.ReadOnly) 'ordinary policy reload resets controls'
    Assert-Ui (!$chkShowIsolation.Checked -and $appEditCard.Height -lt $appIsolationHint.Bottom) 'collapsed by default'
    $chkShowIsolation.Checked = $true
    Assert-Ui ($appIsolationHint.Bottom -lt $appSidBox.Top -and $chkDedicatedAccount.Bottom -lt $appEditCard.Height) 'scroll card bounds'
    "PASS $script:checks isolation UI checks"
} finally {
    Stop-AppProtectionUi
    $detailsTip.Dispose()
    $appProtectionPage.Dispose()
    $tabs.Dispose()
}
