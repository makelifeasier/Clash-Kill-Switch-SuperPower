#Requires -Version 5.1
# Simulate installer rendezvous and delayed network results. No installed tray or HTTP calls.
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms
$source = [IO.File]::ReadAllText((Join-Path (Split-Path $PSScriptRoot) 'Tray.ps1'))
function Import-Block([string]$from, [string]$to) {
    $a = $source.IndexOf($from, [StringComparison]::Ordinal)
    $b = $source.IndexOf($to, $a, [StringComparison]::Ordinal)
    if ($a -lt 0 -or $b -le $a) { throw 'Missing tray block' }
    . ([scriptblock]::Create($source.Substring($a,$b-$a)))
}
function T($zh, $en) { $en }
function Show-ActionStage($message) {}
function Get-AppProtectionExitWarning { $script:appWarning }
$state = @{}
$pendingAction = @{}
$autoTaskPending = @{}
$form = [Windows.Forms.Form]::new()
$updateItem = [Windows.Forms.ToolStripMenuItem]::new()
$checkUpdateBtn = [Windows.Forms.Button]::new()
$progressLabel = [Windows.Forms.Label]::new()
$textPrimary = [Drawing.Color]::Black
$appVersion = '1.10.0'
. Import-Block '$repoReleasesUrl = ' '$restartItem.Add_Click('
. Import-Block 'function Complete-MaintenanceRequest' '$modeTimer = [Windows.Forms.Timer]::new()'
$maintenanceRequest = Join-Path ([IO.Path]::GetTempPath()) ('cks-' + [guid]::NewGuid().ToString('N'))
# A trailing ASCII question mark belongs to a bare PowerShell variable name.
$promptExpr = ($source -split "\r?\n" | Where-Object { $_.Trim().StartsWith('$prompt = T ') -and $_.Contains('Update v') })
$latest = '2.1.3'
. ([scriptblock]::Create($promptExpr))
if (!$prompt.StartsWith("Update v$appVersion to v2.1.3? ")) { throw 'Missing upgrade version in confirmation' }
$results = [Collections.Generic.List[string]]::new()
function Show-ReleaseResult([string]$tag, [string]$errorText) {
    if ($errorText) { $results.Add('failure') } else { $results.Add($tag) }
}
function Confirm-MaintenanceRestore { return $script:accept }
function Test-ProtectedExecutablePath { return $true }
function Show-PendingUpdateHint { $script:hinted = $true }
function Show-UpdateError { $script:updateError = $true }
function Wait-ForUpdate {
    $timer = [Diagnostics.Stopwatch]::StartNew()
    while ($updatePending.Pipeline -and $timer.ElapsedMilliseconds -lt 6000) {
        [Windows.Forms.Application]::DoEvents()
        Start-Sleep -Milliseconds 10
    }
    if ($updatePending.Pipeline -or $script:updateError) { throw 'Update pipeline failed' }
}
function Queue-UiAction($kind) {
    if ($kind -cne 'RestoreOriginalCore') { throw 'Unexpected maintenance action' }
    $script:queued++
    $pendingAction.Pipeline = $true
}
function Test-Reply([bool]$expectExit, [string]$command = 'close', [bool]$expectRestore = $false) {
    $id = [guid]::NewGuid().ToString('N')
    $name = 'Local\ClashKill.Maintenance.' + $id
    $ok = [Threading.EventWaitHandle]::new($false,'ManualReset',$name)
    $reject = [Threading.EventWaitHandle]::new($false,'ManualReset',$name+'.cancel')
    $flags = [IO.FileShare]::Read -bor [IO.FileShare]::Delete
    $f = [IO.FileStream]::new($maintenanceRequest,[IO.FileMode]::CreateNew,[IO.FileAccess]::ReadWrite,$flags,64,[IO.FileOptions]::DeleteOnClose)
    try {
        $bytes = [Text.Encoding]::ASCII.GetBytes($command+' '+$id)
        $f.Write($bytes,0,$bytes.Length)
        $f.Flush()
        Read-MaintenanceRequest
        if ($expectRestore) {
            if (!$state.MaintenanceToken -or $script:queued -ne 1 -or $ok.WaitOne(0)) { throw 'Early or missing recovery' }
            Read-MaintenanceRequest
            if ($script:queued -ne 1) { throw 'Duplicate restoration' }
            Complete-MaintenanceRequest $true
            $pendingAction.Pipeline = $null
        }
        if (($ok.WaitOne(0) -ne ($expectExit -or $expectRestore)) -or ($reject.WaitOne(0) -eq ($expectExit -or $expectRestore)) -or
            ([bool]$state.Exiting -ne $expectExit)) { throw "Tray reply mismatch ($command, expected close=$expectExit)" }
    } finally { $f.Dispose(); $ok.Dispose(); $reject.Dispose() }
    if ([IO.File]::Exists($maintenanceRequest)) { throw 'Stale request' }
}
try {
    $releaseQuery = { param($version) Start-Sleep -Milliseconds 450; "v$version" }
    foreach ($outcome in 'v1.10.0','failure') {
        $elapsed = [Diagnostics.Stopwatch]::StartNew()
        & $checkUpdateAction
        $first = $updatePending.Pipeline
        & $checkUpdateAction
        if (!$first -or $first -ne $updatePending.Pipeline -or $checkUpdateBtn.Enabled -or $updateItem.Enabled) { throw 'Duplicate update' }
        $ticks = 0
        while ($updatePending.Pipeline -and $elapsed.ElapsedMilliseconds -lt 6000) {
            [Windows.Forms.Application]::DoEvents()
            Start-Sleep -Milliseconds 10
            $ticks++
        }
        if ($results.Count -ne 1 -or $results[0] -ne $outcome -or $ticks -lt 10 -or
            !$updateItem.Enabled -or !$checkUpdateBtn.Enabled -or $updateTimer.Enabled) { throw "Update callback $outcome failed ($ticks)" }
        $results.Clear()
        "PASS delayed update $outcome with $ticks message pumps"
        $releaseQuery = { Start-Sleep -Milliseconds 450; throw 'unavailable' }
    }
    # Drive the real WinForms timer and both update buttons with a harmless async worker.
    $releaseQuery = {
        param($version,$root,$target,$package,$pathCheck,$transfer)
        if ($package) {
            if (!$pathCheck -or $package.Version -ne '3.1.2') { throw 'Wrong handoff' }
            [Diagnostics.Process]::GetCurrentProcess()
        } else {
            $transfer.Percent = 47
            Start-Sleep -Milliseconds 350
            [pscustomobject]@{Version=$target;Received=[Diagnostics.Stopwatch]::StartNew()}
        }
    }
    Start-ReleaseQuery 'Download' '3.1.2'
    if (!$checkUpdateBtn.Enabled -or $updateItem.Text -ne 'Cancel download') { throw 'Download not cancellable' }
    Test-Reply $false
    & $checkUpdateAction
    Wait-ForUpdate
    if ($updatePending.Ready -or $updatePending.Setup -or !$updatePending.Transfer.Cancel) { throw 'Cancelled update applied' }
    $state.ModeProtection=@{Requested=$true}
    Start-ReleaseQuery 'Download' '3.1.2'
    Wait-ForUpdate
    if (!$script:hinted -or !$updatePending.Ready -or $updatePending.Setup -or !$state.ModeProtection.Requested -or
        $checkUpdateBtn.Text -ne 'Install update' -or $updatePending.Percent -ne 47) { throw 'Update disturbed active protection' }
    $state.ModeProtection=$null
    $state.ModeUnavailable=$true
    $script:hinted=$false
    & $checkUpdateAction
    if (!$script:hinted -or !$updatePending.Ready -or $updatePending.Setup) { throw 'Unknown protection was ignored' }
    $state.ModeUnavailable=$false
    & $checkUpdateAction
    Wait-ForUpdate
    if ($updatePending.Ready -or !$updatePending.Setup -or $checkUpdateBtn.Enabled) { throw 'Upgrade did not resume' }
    $updatePending.Setup.Dispose()
    $updatePending.Setup=$null
    Reset-ReleaseQuery
    Start-ReleaseQuery 'Download' '3.1.2'
    Wait-ForUpdate
    if ($updatePending.Ready -or !$updatePending.Setup -or $updateItem.Enabled) { throw 'Idle update did not start' }
    $updatePending.Setup.Dispose()
    $updatePending.Setup=$null
    Reset-ReleaseQuery
    'PASS cancellation, busy close refusal, progress, active mode deferral, explicit retry and idle handoff'
    foreach ($key in 'ActivationHold','Session','CoreRecoveryHold','Standby','SignInWait','CorePromptOpen','ModeTransitionHold') {
        $state[$key]=$true
        Test-Reply $false
        Test-Reply $false 'restore'
        $state[$key]=$null
    }
    $script:appWarning = 'tray-owned app protection'
    Test-Reply $false
    $script:appWarning = $null
    $pendingAction.Pipeline=$true
    Test-Reply $false
    $pendingAction.Pipeline=$null
    $autoTaskPending.Pipeline=$true
    Test-Reply $false
    $autoTaskPending.Pipeline=$null
    $state.ModeProtection=@{Requested=$true}
    Test-Reply $false
    $state.ModeProtection=$null
    $script:accept=$false
    Test-Reply $false 'restore'
    if ($script:queued) { throw 'Unapproved restoration' }
    $script:accept=$true
    Test-Reply $false 'restore' $true
    Test-Reply $true
    'PASS 21 maintenance rendezvous, restore consent, hold refusal and idle close checks'
} finally {
    Reset-ReleaseQuery
    $updateTimer.Dispose()
    $checkUpdateBtn.Dispose()
    $updateItem.Dispose()
    $progressLabel.Dispose()
    $form.Dispose()
}
