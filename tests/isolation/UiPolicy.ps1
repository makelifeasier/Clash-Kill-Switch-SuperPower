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
    Assert-Ui (!$chkDedicatedMachine.Checked -and $chkDedicatedMachine.Top -gt $appEditCard.Height) 'machine off and collapsed'
    $chkShowIsolation.Checked = $true
    $chkDedicatedMachine.Checked = $true
    Assert-UiDenied { Build-AppPolicyFromUi } 'machine needs account'
    $chkDedicatedMachine.Checked = $false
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
    Assert-Ui (!$loaded.Isolation.Contains('DedicatedMachine')) 'legacy isolation unchanged'
    $chkDedicatedAccount.Checked = $true
    $chkDedicatedMachine.Checked = $true
    Assert-Ui (!$chkDedicatedAccount.Checked) 'machine requires fresh declaration'
    $chkSystemDns.Checked = $true
    Assert-UiDenied { Build-AppPolicyFromUi } 'machine incompatible with system DNS'
    $chkSystemDns.Checked = $false
    $machine = Build-AppPolicyFromUi
    Assert-Ui ($machine.Isolation.DedicatedMachine -is [bool] -and $machine.Isolation.DedicatedMachine) 'opt-in Boolean'
    $chkDedicatedAccount.Checked = $true
    $script:accepted = $false
    Assert-Ui (!(Confirm-AppIsolation $machine)) 'cancel machine'
    $warning = T '危险' 'Danger'
    Assert-Ui ($script:prompt.Contains($warning) -and $script:prompt.Contains('IPv4/IPv6') -and $script:prompt.Contains('DNS') -and $script:prompt.Contains($sid)) 'machine danger prompt'
    $script:accepted = $true
    Assert-Ui (Confirm-AppIsolation $machine) 'confirm machine'
    $script:stored = $machine | ConvertTo-Json -Depth 8 | ConvertFrom-Json
    Load-AppPolicyIntoUi
    Assert-Ui ($chkDedicatedMachine.Checked -and !$chkDedicatedMachine.Enabled -and (Build-AppPolicyFromUi).Isolation.DedicatedMachine) 'machine round trip and lock'
    Assert-Ui (!$chkDedicatedAccount.Checked) 'reload requires fresh declaration'
    $unconfirmed = Format-AppStatus $reply ''
    $reply.Status.IsolationDedicatedMachine = $true
    Assert-Ui ($unconfirmed -cne (Format-AppStatus $reply '')) 'machine service status'
    $chkDedicatedMachine.Checked = $false
    Assert-UiDenied { Build-AppPolicyFromUi } 'cannot downgrade machine without disable'
    foreach ($bad in 'false', 'true', 1, $null) {
        $script:stored.Isolation.DedicatedMachine = $bad
        Load-AppPolicyIntoUi
        Assert-UiDenied { Build-AppPolicyFromUi } 'malformed machine flag cannot be rewritten'
    }
    $script:stored.Isolation.DedicatedMachine = $false
    Load-AppPolicyIntoUi
    $disabled = Build-AppPolicyFromUi
    Assert-Ui ($disabled.Isolation.DedicatedMachine -is [bool] -and !$disabled.Isolation.DedicatedMachine) 'explicit false round trip'
    foreach ($bad in '{}','{"Ok":true,"Status":{}}','{"Ok":true,"Status":{"SupportsDedicatedMachine":"true"}}','{"Ok":true,"Status":{"SupportsDedicatedMachine":false}}','{"Ok":false,"Status":{"SupportsDedicatedMachine":true}}') {
        Assert-Ui (!(Test-DedicatedMachineSupport @{ExitCode=0;Output=$bad})) 'service support fails closed'
    }
    $capability = '{"Ok":true,"Status":{"SupportsDedicatedMachine":true}}'
    Assert-Ui (!(Test-DedicatedMachineSupport @{ExitCode=1;Output=$capability})) 'failed status'
    Assert-Ui (Test-DedicatedMachineSupport @{ExitCode=0;Output=$capability}) 'confirmed service support'
    $script:stored = $plain
    Load-AppPolicyIntoUi
    Assert-Ui (!$appSidBox.Text -and !$appDigestBox.Text -and !$appSidBox.ReadOnly) 'ordinary policy reload resets controls'
    Assert-Ui (!$chkShowIsolation.Checked -and $appEditCard.Height -lt $appIsolationHint.Bottom) 'collapsed by default'
    $chkShowIsolation.Checked = $true
    Assert-Ui ($appIsolationHint.Bottom -lt $appSidBox.Top -and $chkDedicatedAccount.Bottom -lt $chkDedicatedMachine.Top -and $chkDedicatedMachine.Bottom -lt $machineHint.Top -and $machineHint.Bottom -lt $appEditCard.Height) 'scroll card bounds'
    "PASS $script:checks isolation UI checks"
} finally {
    Stop-AppProtectionUi
    $detailsTip.Dispose()
    $appProtectionPage.Dispose()
    $tabs.Dispose()
}
