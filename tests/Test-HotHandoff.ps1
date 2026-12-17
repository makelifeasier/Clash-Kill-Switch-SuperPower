#Requires -Version 5.1
# Run only the live handoff logic. Fixture objects replace the tray, SCM,
# process table, controller, TUN, WFP, config store and time delays.
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
$ast=[Management.Automation.Language.Parser]::ParseFile((Join-Path $root 'ManagedCore.ps1'),[ref]$null,[ref]$null)
foreach($fn in $ast.EndBlock.Statements) {
    if ($fn -isnot [Management.Automation.Language.FunctionDefinitionAst] -or $fn.Name -notin
        'Get-ManagedCoreBaseline','Assert-VergeMode','Assert-HotSwitchHold','Assert-HotSwitchOwner',
        'Assert-HotSwitchSelection','Wait-VergeModeSaved','Switch-ManagedVergeMode') { continue }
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
        Stages=@(); Events=@(); Samples=0; Gaps=@(); Held=$false; Fingerprints=0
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
function Invoke-MihomoPipeRequest($pipe,$api,$ExpectedCoreHash) {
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
"PASS $checks offline hot handoff checks"
