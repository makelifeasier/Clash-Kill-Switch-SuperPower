#Requires -Version 5.1
# Run only the live handoff logic. Fixture objects replace the tray, SCM,
# process table, controller, TUN, WFP, config store and time delays.
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
$ast=[Management.Automation.Language.Parser]::ParseFile((Join-Path $root 'ManagedCore.ps1'),[ref]$null,[ref]$null)
foreach($fn in $ast.EndBlock.Statements) {
    if ($fn -isnot [Management.Automation.Language.FunctionDefinitionAst] -or $fn.Name -notin
        'Get-ManagedCoreBaseline','Assert-VergeMode','Assert-HotSwitchHold','Assert-HotSwitchOwner',
        'Assert-HotSwitchSelection','Wait-VergeModeSaved','Switch-ManagedVergeMode','Restore-ManagedTun') { continue }
    $text=$fn.Extent.Text
    # Never touch the installed application's lock or wait in real time for a failed save.
    if ($fn.Name -eq 'Switch-ManagedVergeMode') {
        $text=$text.Replace("'Global\MihomoKillSwitch.ManagedCore'",'[guid]::NewGuid().ToString()')
        if ($text.Contains('Global\')) { throw 'Unexpected switch mutex' }
    }
    if ($fn.Name -eq 'Wait-VergeModeSaved') {
        $text=$text.Replace('[Diagnostics.Stopwatch]::StartNew()','$f.Clock')
    }
    . ([scriptblock]::Create($text))
}
$main=[Management.Automation.Language.Parser]::ParseFile((Join-Path $root 'Clash-Kill-Switch.ps1'),[ref]$null,[ref]$null)
foreach ($fn in $main.EndBlock.Statements) {
    if ($fn -is [Management.Automation.Language.FunctionDefinitionAst] -and $fn.Name -eq 'Test-ActiveModeReceipt') {
        . ([scriptblock]::Create($fn.Extent.Text))
    }
}
$script:checks=0
function Check($ok,$label) { if (!$ok) { throw "Failed: $label" }; $script:checks++ }
function T($zh,$en) { $en }
function New-Fixture($from,$fault='') {
    $time=[datetime]::UtcNow
    $outer=[pscustomobject]@{Verified=$true}
    $outer|Add-Member ScriptMethod IsActivationHoldVerified { return $this.Verified }
    $script:TrayWorkerState=@{ActivationHold=$outer}
    $script:f=@{
        Fault=$fault; Current=$from; Saved=$from; Clock=@{ElapsedMilliseconds=0}
        Gui=@{Id=11;StartTime=$time;HasExited=$false}
        Service=@{Id=22;StartTime=$time;HasExited=$false}
        Core=@{Id=33;Started=$time.Ticks;Pipe='test';Hash=('AB'*32)}
        Controller=@{Pipe='test';Hash=('AB'*32);Interlock=$true}
        Stages=@(); Events=@(); Reads=0; Samples=0; Gaps=@(); Held=$false; Fingerprints=0
    }
}
function Get-ManagedCorePaths { @{Gui='gui';Installer='setup';ServiceImage='svc';Live='live';Original='stock';Package='pkg'} }
function Test-ProtectedExecutablePath($path,[switch]$RequireTrustedAncestors) { $true }
function Get-Item($LiteralPath) { @{VersionInfo=@{ProductVersion='2.6.0'}} }
function Get-ManagedCoreRecord { @{} }
function Test-ManagedCorePair { $f.Fault -ne 'unpaired' }
function Test-TunReady { !($f.Samples -and $f.Fault -eq 'tun') }
function Get-ManagedVergeProcess {
    if (!$f.Samples) { return $f.Gui }
    $gui=$f.Gui.Clone()
    if ($f.Fault -eq 'gui-pid') { $gui.Id++ }
    if ($f.Fault -eq 'gui-time') { $gui.StartTime=$gui.StartTime.AddSeconds(1) }
    return $gui
}
function Get-ManagedVergeService {
    $svc=@{ProcessId=22;State='Running';StartName='LocalSystem';PathName='svc'}
    if ($f.Samples -and $f.Fault -eq 'service-pid') { $svc.ProcessId++ }
    if ($f.Samples -and $f.Fault -eq 'service-path') { $svc.PathName='changed' }
    return $svc
}
function Get-Process($Id,$ErrorAction) {
    if (!$f.Samples) { return $f.Service }
    $svc=$f.Service.Clone()
    $svc.Id=$Id
    if ($f.Fault -eq 'service-time') { $svc.StartTime=$svc.StartTime.AddSeconds(1) }
    return $svc
}
function Get-ManagedCoreIdentity {
    $id=$f.Core.Clone()
    if ($f.Samples) {
        switch ($f.Fault) {
            'core-pid' { $id.Id++ }
            'core-time' { $id.Started++ }
            'core-pipe' { $id.Pipe='TEST' }
            'core-hash' { $id.Hash='CD'*32 }
        }
    }
    return $id
}
function Get-ModeProtectionController {
    $f.Samples++
    $f.Events+='read'
    $result=$f.Controller.Clone()
    if ($f.Fault -eq 'controller-pipe') { $result.Pipe='other' }
    if ($f.Fault -eq 'interlock') { $result.Interlock=$false }
    if ($f.Fault -eq 'gui-exit') { $f.Gui.HasExited=$true }
    if ($f.Fault -eq 'service-exit') { $f.Service.HasExited=$true }
    return $result
}
function Invoke-MihomoPipeRequest($pipe,$api,$ExpectedCoreHash,$Method) {
    if ($api -ceq '/clashkill-interlock' -and $pipe -ceq 'test' -and $Method -ceq 'POST' -and $ExpectedCoreHash -ceq $f.Core.Hash) {
        $f.Held=$false
        return
    }
    if ($pipe -cne 'test' -or $api -cne '/configs' -or $ExpectedCoreHash -cne $f.Core.Hash) { throw 'unexpected request' }
    $mode=if ($f.Samples -and $f.Fault -eq 'runtime') { 'direct' } else { $f.Current }
    return '{"mode":"'+$mode+'","tun":{"enable":true}}'
}
function Get-VergeModePreference {
    if ($f.Fault -eq 'initial-mismatch' -or ($f.Fault -eq 'late-save' -and $f.Samples -eq 3)) { return @{Mode='direct'} }
    return @{Mode=$f.Saved}
}
function Get-HotSwitchSelection {
    $f.Fingerprints++
    if ($f.Fault -eq 'empty') { return '' }
    if ($f.Fault -eq 'drift' -and $f.Samples -eq 3) { return 'BB'*32 }
    return 'AA'*32
}
function Set-VerifiedModeHold($target) { $f.Stages+=$target; $f.Held=$true; $f.Events+='stage' }
function Invoke-VergeModeMenu($gui,$from,$target) {
    if (!$f.Held -or $gui.Id -ne 11 -or $from -ne $f.Current -or $from -eq $target) { throw 'bad menu request' }
    $f.Events+='menu'
    $f.Held=$false # Model an immediate acknowledgement from the core.
    if ($f.Fault -eq 'menu') { throw 'menu unavailable' }
    $f.Current=$target
    if ($f.Fault -ne 'save') { $f.Saved=$target }
    if ($f.Fault -eq 'lost-hold') { $TrayWorkerState.ActivationHold.Verified=$false }
}
function Start-Sleep($Milliseconds) { $f.Clock.ElapsedMilliseconds+=5000 }
function Close-HotSwitchConnections {
    $f.Events+='drain'
    if ($f.Fault -eq 'drain') { throw 'old sockets remain' }
}
function Wait-ManagedCoreSample($elapsed,$interval) { $f.Gaps+=$interval }

foreach($from in 'rule','global') {
    foreach($target in 'global','rule') {
        New-Fixture $from
        $receipt=Switch-ManagedVergeMode $f.Controller $target
        $order=if ($target -eq $from) { 'stage,drain,read,read,read' } else { 'stage,menu,drain,read,read,read' }
        Check (($f.Events -join ',') -ceq $order -and ($f.Stages -join ',') -ceq $target) "handoff $from to $target"
        Check (($f.Gaps -join ',') -ceq '700,700' -and $f.Fingerprints -eq 4) 'three spaced checks'
        Check ($f.Current -ceq $target -and $f.Saved -ceq $target -and $receipt.HotSwitch) 'verified ticket'
        $view=Assert-VergeMode $receipt $target -PassThru
        Check ($view.Mode -ceq $target -and $view.Tun -and $view.Interlock -and $f.Fingerprints -eq 5) 'final readback'
        foreach ($late in 'drift','core-time','gui-time','service-time','runtime','tun') {
            $f.Fault=$late
            $rejected=$false
            try { $null=Assert-VergeMode $receipt $target -PassThru } catch { $rejected=$true }
            Check $rejected "reject late change $late"
        }
    }
}
foreach($fault in 'no-hold','invalid-hold','initial-mismatch','unpaired','empty') {
    New-Fixture 'rule' $fault
    if ($fault -eq 'no-hold') { $TrayWorkerState.ActivationHold=$null }
    if ($fault -eq 'invalid-hold') { $TrayWorkerState.ActivationHold.Verified=$false }
    $rejected=$false
    try { $null=Switch-ManagedVergeMode $f.Controller 'global' } catch { $rejected=$true }
    Check ($rejected -and !$f.Events.Count) "reject before staging $fault"
}
foreach($fault in 'menu','save','lost-hold','drain','gui-pid','gui-time','gui-exit','service-pid','service-time','service-path',
    'service-exit','core-pid','core-time','core-pipe','core-hash','controller-pipe','interlock','tun','runtime','late-save','drift') {
    New-Fixture 'global' $fault
    $rejected=$false
    try { $null=Switch-ManagedVergeMode $f.Controller 'rule' } catch { $rejected=$true }
    Check ($rejected -and $f.Held -and ($f.Stages -join ',') -ceq 'rule,rule') "fail closed $fault"
    if ($fault -in 'menu','save','lost-hold') { Check ($f.Events -notcontains 'drain') "no early disconnect $fault" }
    if ($fault -in 'late-save','drift') { Check ($f.Samples -eq 3) "third sample $fault" }
}
# Exercise the installed tray worker's ordering, not a mock of its final decision.
# A slow diagnostic may finish after TUN, the selected proxy or the live core changed.
$tray=[Management.Automation.Language.Parser]::ParseFile((Join-Path $root 'Tray.ps1'),[ref]$null,[ref]$null)
$action=($tray.EndBlock.Statements | Where-Object {
    $_ -is [Management.Automation.Language.AssignmentStatementAst] -and $_.Left.Extent.Text -eq '$runWorkerAction'
}).Right.Expression.ScriptBlock.GetScriptBlock()
function Get-SublayerAuditSummary([switch]$Chinese,$PendingAudit) {
    $f.Fault=$f.AfterAudit
    $f.Audits++
    @{Summary='fixture'}
}
function Invoke-ModeProtectionBroker($what) {
    if ($what -ne 'status') { throw 'unexpected broker call' }
    $f.Reads++
    $resident=$f.Fault -eq 'manual-resident'
    $policy=@{Mode=$f.Current;ProtectionReady=(!$f.Held);Held=$f.Held;Ok=$true;RuleBoundary=($f.Current -eq 'rule')
        Resident=$resident;ResidentVerified=$resident;ResidentActive=($resident -and !$f.Held);LegacySpecializedPolicy=$false
        Requested=$null;AwaitingGlobal=$false}
    switch ($f.Fault) {
        'pending-preflight' { if ($f.Reads -eq 2) { $policy.Requested='rule' } }
        'hold-lost' { if ($f.Held -and !$f.Stops) { $policy.Held=$false } }
        'pending-restart' { if ($f.Restarts) { $policy.Requested='global' } }
        'post-resident' { if ($f.Restarts -and !$f.Held) { $policy.Resident='false' } }
        'post-boundary' { if ($f.Restarts -and !$f.Held) { $policy.RuleBoundary=!$policy.RuleBoundary } }
        'post-unknown' { if ($f.Restarts -and !$f.Held) { $policy.Held=$null } }
    }
    return $policy
}
function Save-KillSwitchSettings {}
function Enter-NamedMutex { 'fake' }
function Exit-NamedMutex {}
function Start-Protection { @{Session=@{}} }
foreach ($target in 'rule','global') {
    $from=if ($target -eq 'rule') { 'global' } else { 'rule' }
    $kind=if ($target -eq 'rule') { 'SelectRuleProtection' } else { 'SelectGlobalProtection' }
    foreach ($late in 'none','drift','core-time','gui-time','service-time','runtime','tun') {
        New-Fixture $from
        $f.AfterAudit=$late
        $f.Audits=0
        # Treat the initial controller selection separately from the three spaced samples.
        $f.Samples=-1
        $options=@{SwitchVergeMode=$true;PinUpstreamIps=$true;PacketLayerLock=$true}
        $failure=$null
        try { $answer=& $action $kind $options '' } catch { $failure=$_.Exception.Message }
        Check ($f.Audits -eq 1) "single diagnostic before final receipt for $target ($late) $failure"
        if ($late -eq 'none') {
            Check (!$failure -and $answer.ClientMode.Mode -eq $target -and !$f.Held) "clean worker takeover for $target $failure"
        } else {
            Check ($failure -and $f.Held -and $TrayWorkerState.ActivationHold.Verified) "late $late during $target audit cannot release"
        }
    }
}
# Exercise the actual queued action with simulated WFP, services and selection.
# Recovery never writes the user's profile or applies pending UI edits.
function Get-HotSwitchSelection($controller,[switch]$AcrossRestart) {
    if ($AcrossRestart) {
        if ($f.Restarts -and $f.Fault -eq 'selector-after') { return 'changed' }
        return 'selectors'
    }
    return ('{0:X64}' -f $f.Restarts)
}
function Save-KillSwitchSettings { throw 'no settings writes' }
function Test-VergeTunRequested { $f.Fault -ne 'saved-off' }
function Test-TunReady([switch]$RequireReading) {
    if ($RequireReading -and $f.Fault -eq 'read-failed') { throw 'adapter status unavailable' }
    return ($f.Restarts -or $f.Fault -eq 'already-up')
}
function Stop-ManagedVerge($paths,[switch]$ModeSwitch,$ExpectedOwner) {
    if (!$f.Held -or !$ModeSwitch -or $ExpectedOwner.Gui.Id -ne 11 -or !$TrayWorkerState.ActivationHold.Verified) { throw 'unprotected stop' }
    $f.Stops++
}
function Start-ManagedVerge($paths,[switch]$ModeSwitch) {
    if (!$f.Held -or !$ModeSwitch -or $f.Stops -ne 1) { throw 'unprotected start' }
    $f.Restarts++
    $f.Core.Id++
    if ($f.Fault -eq 'lost-outer') { $TrayWorkerState.ActivationHold.Verified=$false }
    if ($f.Fault -eq 'restart') { throw 'restart failed' }
}
function Wait-ManagedCoreReady($paths,$hash,$mode,$tun,$managed,[switch]$ModeSwitch) {
    if (!$ModeSwitch -or !$tun -or !$managed -or $mode -ne $f.Current -or $hash -cne $f.Core.Hash) { throw 'wrong replacement' }
    if ($f.Fault -eq 'not-ready') { throw 'TUN unavailable' }
}
function New-TestPolicy {
    $owner=[pscustomobject]@{ActiveSlot=0;Disposed=$false}
    $owner|Add-Member ScriptMethod OwnsGlobalPacketPolicy { return !$this.Disposed }
    $owner|Add-Member ScriptMethod Dispose { $this.Disposed=$true }
    return @{Session=$owner;TunIfIndex=100;UpstreamFingerprint='locked';Effective=@{PinUpstreamIps=$true;PacketLayerLock=$true;AllowLan=$false}}
}
function Start-Protection($validate,$settings,$slot) {
    if ($validate -or $settings.AllowLan -or $slot -ne 1 -or !$f.Held) { throw 'invalid rebind' }
    $fresh=New-TestPolicy
    if ($f.Fault -eq 'pin-drift') { $fresh.UpstreamFingerprint='wrong' }
    if ($f.Fault -eq 'tun-index') { $fresh.TunIfIndex++ }
    return $fresh
}
function Get-ValidatedTunAdapter { @{ifIndex=100} }
foreach($target in 'rule','global') {
    $faults=@('ok','already-up','manual','manual-resident','stale-manual','stale-core','stale-resident','pending-preflight',
        'hold-lost','read-failed','pending-restart','post-resident','post-boundary','post-unknown','unpaired','saved-off','restart','not-ready','lost-outer','selector-after','controller-pipe')
    if ($target -eq 'global') { $faults+=@('pin-drift','tun-index') }
    foreach($fault in $faults) {
        New-Fixture $target $fault
        $f.Restarts=0
        $f.Stops=0
        if ($target -eq 'global') {
            $TrayWorkerState.Started=New-TestPolicy
            $TrayWorkerState.Session=$TrayWorkerState.Started.Session
        }
        $TrayWorkerState.ActivationId='current'
        $answer=$null
        $err=$null
        $opts=@{AllowLan=$true}
        if ($fault -in 'manual','manual-resident','stale-manual','stale-core','stale-resident') {
            $opts.ConfirmedRecovery=@{Selection='0'*64;CoreHash=$f.Core.Hash;Resident=($fault -eq 'manual-resident')}
            if ($fault -eq 'stale-manual') { $opts.ConfirmedRecovery.Selection='1'*64 }
            if ($fault -eq 'stale-core') { $opts.ConfirmedRecovery.CoreHash='2'*64 }
            if ($fault -eq 'stale-resident') { $opts.ConfirmedRecovery.Resident=$true }
        }
        try { $answer=& $action RecoverTun $opts $target } catch { $err=$_.Exception.Message }
        if ($fault -in 'ok','already-up','manual','manual-resident') {
            Check (!$err -and $answer.ActivationId -ceq 'current' -and $answer.RecoveredTun -and
                $answer.ClientMode.Mode -eq $target -and $answer.ModeProtection.ProtectionReady -and !$f.Held -and
                $f.Restarts -eq [int]($fault -in 'ok','manual','manual-resident')) "TUN recovery $target $fault ($err)"
        } else {
            Check ($err -and !$answer -and (!$f.Stops -or $f.Held) -and $f.Restarts -le 1) "TUN recovery safe failure $target $fault"
            if ($fault -in 'unpaired','saved-off','controller-pipe','stale-manual','stale-core','stale-resident','pending-preflight','hold-lost') {
                Check (!$f.Stops) "no restart $fault"
                if ($fault -ne 'hold-lost') { Check (!$f.Stages.Count) "no staging $fault" }
            }
            if ($fault -eq 'read-failed') { Check (!$f.Stops -and $f.Held) 'unreadable TUN never triggers restart' }
            if ($fault -in 'pending-restart','post-resident','post-boundary','post-unknown') {
                Check ($f.Restarts -eq 1 -and $f.Held -and $TrayWorkerState.ActivationHold.Verified) "both holds kept after $fault"
            }
        }
    }
}
# A managed mode may take over after the standalone release prompt.
foreach ($mode in 'global','rule') {
    New-Fixture $mode
    $owner=New-TestPolicy
    $TrayWorkerState.Session=$owner.Session
    $failed=$false
    try { $null=& $action Disable @{} 'off' } catch { $failed=$true }
    Check ($failed -and $f.Reads -eq 1 -and !$owner.Session.Disposed -and $TrayWorkerState.Session) "service took over $mode before release"
}
"PASS $checks offline hot handoff checks"
