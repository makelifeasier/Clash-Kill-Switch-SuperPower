#Requires -Version 5.1
# Pure compatibility and polling tests. No service or WFP calls.
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
. (Join-Path $root 'ManagedCore.ps1')
$script:count=0
function Check($ok,$case) { if (!$ok) { throw "Failed $case" }; $script:count++ }
function Get-ManagedCorePaths { return @{} }
function Get-ManagedCoreRecord($paths) { return $script:record }
function Get-InstalledModeProtectionCore { if ($script:damaged) {throw 'cache missing'}; return @{Hash='managed'} }
function Get-Item { @{VersionInfo=@{ProductVersion=$script:version}} }
function Get-FileHash { @{Hash=$script:original} }
$script:version='2.6.0'
$script:original='stock'
function Get-ManagedCoreIdentity($paths) {
    if (!$script:active) { throw 'No running core' }
    return @{Hash=$script:active}
}
function Get-ModeProtectionController {
    if (!$script:interface) { throw 'No compatible interface' }
    return @{Pipe='fixture'}
}
$script:record=$null
$script:active='stock'
Check ((Get-ManagedCoreCompatibility) -eq 'Stock') 'never configured'
$script:record=@{Phase='Enabled';Verge='2.6.0';Original='stock';Managed='managed'}
Check ((Get-ManagedCoreCompatibility) -eq 'Changed') 'official stock replaced managed core'
$script:active='managed'
$script:interface=$true
Check ((Get-ManagedCoreCompatibility) -eq 'Ready') 'matching hash and interface'
$script:version='2.6.1'
Check ((Get-ManagedCoreCompatibility) -eq 'Changed') 'new GUI with old managed service'
$script:version='2.6.0'
$script:original='replaced'
Check ((Get-ManagedCoreCompatibility) -eq 'Changed') 'new vendor with old managed service'
$script:original='stock'
$script:damaged=$true
Check ((Get-ManagedCoreCompatibility) -eq 'RecoveryPending') 'missing selected download offers recovery'
$script:damaged=$false
$script:interface=$false
Check ((Get-ManagedCoreCompatibility) -eq 'Unavailable') 'hash alone does not imply readiness'
$script:record.Phase='Pending'
$script:active=$null
Check ((Get-ManagedCoreCompatibility) -eq 'RecoveryPending') 'failed startup still offers recovery'

$ast=[Management.Automation.Language.Parser]::ParseFile((Join-Path $root 'Clash-Kill-Switch.ps1'),[ref]$null,[ref]$null)
$fn=$ast.EndBlock.Statements | Where-Object { $_ -is [Management.Automation.Language.FunctionDefinitionAst] -and $_.Name -eq 'Get-ModeReadback' }
. ([scriptblock]::Create($fn.Extent.Text))
function Get-ClientModeSnapshot { return @{Mode='global';Tun=$true} }
function Invoke-ModeProtectionBroker($action) { return @{Mode='off';Held=$false;RuleBoundary=$false;ProtectionReady=$false} }
$script:readCount=0
function Get-ManagedCoreCompatibility { ++$script:readCount; return $script:detected }
$script:detected='Ready'
Check ((Get-ModeReadback $true).CoreCompatibility -eq 'Ready') 'background read'
$script:detected='Changed'
Check ((Get-ModeReadback $true).CoreCompatibility -eq 'Ready' -and $script:readCount -eq 1) 'bounded polling interval'
$script:LastManagedCoreCheck=[datetime]::UtcNow.AddSeconds(-12)
Check ((Get-ModeReadback $true).CoreCompatibility -eq 'Changed' -and $script:readCount -eq 2) 'detect newly updated core'
Check ($null -eq (Get-ModeReadback $false).CoreCompatibility) 'portable mode does not poll'

# Exact-key local queries must be fresh and must not accept a different service.
$script:reads=0
function New-CimInstance($ClassName,$Key,$Property,[switch]$ClientOnly,$ErrorAction) {
    if (!$ClientOnly -or $ClassName -ne 'Win32_Service' -or $Key -ne 'Name' -or $Property.Name -cne 'clash_verge_service') {
        throw 'Only construct a local service key'
    }
    $Property
}
function Get-CimInstance($InputObject,$ErrorAction) {
    if ($InputObject.Name -cne 'clash_verge_service') { throw 'Expected instance lookup' }
    $script:reads++
    if ($script:reads -eq 1) { return @{Name=$InputObject.Name;State='Running'} }
    if ($script:reads -eq 2) { return @{Name=$InputObject.Name;State='Stopped'} }
    if ($script:reads -eq 3) { return @{Name='other'} }
    return $null
}
Check ((Get-ManagedVergeService).State -eq 'Running') 'service identified'
Check ((Get-ManagedVergeService).State -eq 'Stopped') 'fresh service status'
foreach ($bad in 'wrong name','absent') {
    $rejected=$false
    try { $null=Get-ManagedVergeService } catch { $rejected=$_.Exception.Message -like '*could not be identified*' }
    Check $rejected "reject service $bad"
}

$script:waits=@()
function Start-Sleep([int]$Milliseconds) { $script:waits+=$Milliseconds }
Wait-ManagedCoreSample 190 400
Wait-ManagedCoreSample 700 700
Wait-ManagedCoreSample 900 700
Wait-ManagedCoreSample 115 700
Check (($script:waits -join ',') -eq '210,585') 'do not sleep twice for time already spent checking'
function Invoke-MihomoPipeRequest { return '{"mode":"rule","tun":{"enable":true}}' }
function Get-ManagedCorePipeOwner($pipe) {
    return @{Id=$active.Id;StartTime=[datetime]::new($active.Started,[DateTimeKind]::Utc);Path=$paths.Live}
}
function Test-TunReady { return $true }
function Get-ManagedRuntimeStamp { return 1 }
function Get-ManagedVergeProcess($paths) {
    return @{Id=5;StartTime=[datetime]::new(0,[DateTimeKind]::Utc);HasExited=$false}
}
$script:observations=0
function Get-ManagedCoreIdentity($paths) {
    ++$script:observations
    $pidSample=if ($script:observations -eq 1) { 10 } else { 20 }
    return @{Id=$pidSample;Started=$pidSample;Pipe='fixture';Hash='expected'}
}
Wait-ManagedCoreReady @{} 'expected' 'rule' $true $false
Check ($script:observations -eq 4) 'restart resets the consecutive healthy observations'

# A bad observation resets the streak even when the process never changes.
$script:observations=0
function Get-ManagedCoreIdentity($paths) {
    ++$script:observations
    $hash=if ($script:observations -eq 3) { 'wrong' } else { 'expected' }
    return @{Id=1;Started=1;Pipe='fixture';Hash=$hash}
}
$script:interface=$true
Wait-ManagedCoreReady @{} 'expected' 'rule' $true $true
Check ($script:observations -eq 6) 'require three consecutive healthy observations after a bad hash'

# Service startup can yield a fully working controller before the GUI replaces it.
$script:observations=0
$script:stampReads=0
function Get-ManagedRuntimeStamp {
    ++$script:stampReads
    if ($script:stampReads -le 2) { return 9 }
    return 16
}
function Get-ManagedVergeProcess($paths) {
    $start=if ($script:observations -lt 5) { 12 } else { 13 }
    return @{Id=5;StartTime=[datetime]::new($start,[DateTimeKind]::Utc);HasExited=$false}
}
function Get-ManagedCoreIdentity($paths) {
    ++$script:observations
    $start=if ($script:observations -le 3) { 15 } else { 20 }
    return @{Id=$start;Started=$start;Pipe='fixture';Hash='expected'}
}
Wait-ManagedCoreReady @{} 'expected' 'rule' $true $true
Check ($script:observations -eq 8 -and $script:stampReads -eq 11) 'no probe before runtime publication, ignore interim core, reset on GUI restart'

$script:observations=0
$script:finalReads=0
function Get-ManagedCorePipeOwner($pipe) {
    $script:finalReads++
    $id=if ($script:finalReads -eq 1) { 30 } else { 20 }
    return @{Id=$id;StartTime=[datetime]::new($id,[DateTimeKind]::Utc);Path=$paths.Live}
}
Wait-ManagedCoreReady @{Live='fixture'} 'expected' 'rule' $true $true
Check ($script:observations -eq 11 -and $script:finalReads -eq 2) 'same hash PID change on last read requires three new samples'

# A transient TUN reading cannot become the rollback target.
$script:samples=0
$script:unstable=$false
function Get-ManagedCoreBaseline($paths) {
    $script:samples++
    $n=$script:samples
    $id=if ($n -le 2) { 1 } else { 2 }
    $on=if ($script:unstable) { $n % 2 -eq 0 } else { $n -ne 3 }
    @{Identity=@{Id=$id;Started=$id;Hash='fixture'};Mode='rule';Tun=$on}
}
$stable=Get-StableManagedCoreBaseline @{}
Check ($stable.Tun -and $stable.Identity.Id -eq 2 -and $script:samples -eq 6) 'stable TUN and process required'
$script:samples=0
$script:unstable=$true
function T($zh,$en) { $en }
$stopped=$false
try { $null=Get-StableManagedCoreBaseline @{} } catch { $stopped=$_.Exception.Message -like 'Core, mode or TUN is not stable*' }
Check ($stopped -and $script:samples -eq 6) 'unstable TUN rejected before any write'

# Exercise Windows' actual file replacement with a temporary test record.
function Set-ManagedCoreBackupOwner($path) {}
function Test-ProtectedExecutablePath($path,[switch]$RequireTrustedAncestors) { $true }
$scratch=Join-Path ([IO.Path]::GetTempPath()) ([guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($scratch)
$recordPaths=@{Store=$scratch;Record=(Join-Path $scratch 'switch.json')}
try {
    Save-ManagedCoreRecord $recordPaths @{Phase='Pending'}
    Save-ManagedCoreRecord $recordPaths @{Phase='Enabled'}
    $saved=(Get-Content -LiteralPath $recordPaths.Record -Raw)|ConvertFrom-Json
    Check ($saved.Phase -eq 'Enabled' -and @(Get-ChildItem -LiteralPath $scratch).Count -eq 1) 'atomic record replacement'
} finally {
    [IO.File]::Delete($recordPaths.Record)
    [IO.Directory]::Delete($scratch)
}
# Only the exact root field may be changed. Never touch nested keys or comments.
$sample = [string][char]0xFEFF + "mode: 'rule'  # saved" + [Environment]::NewLine + '  mode: direct'
$modeField = Read-VergeModeText $sample
Check ($modeField.Value -ceq 'rule' -and ($sample.Remove($modeField.Index,$modeField.Length).Insert($modeField.Index,'global') -ceq $sample.Replace("'rule'","'global'"))) 'exact mode field and BOM'
foreach ($bad in @('  mode: rule', 'mode: not-global', 'mode: [global]', ('mode: rule'+[char]10+'mode: global'),('mode: rule'+[char]10+'"mode": global'))) {
    $denied=$false
    try { $null=Read-VergeModeText $bad } catch { $denied=$true }
    Check $denied 'missing or ambiguous mode rejected'
}
function Get-VergeModePreference { @{Mode=$script:persisted} }
function Invoke-MihomoPipeRequest { $script:runtime }
function Test-TunReady { $script:tunUp }
$script:persisted='global'
$script:tunUp=$true
$script:runtime='{"mode":"global","tun":{"enable":true}}'
Assert-VergeMode @{} 'global'
foreach($scenario in 'verge-rule','core-rule','tun-down','missing','weak') {
    $script:persisted=if($scenario -eq 'verge-rule'){'rule'}else{'global'}
    $script:tunUp=$scenario -ne 'tun-down'
    $script:runtime=switch($scenario){
        'core-rule' { '{"mode":"rule","tun":{"enable":true}}' }
        'weak' { '{"mode":"global","tun":{"enable":"true"}}' }
        'missing' { '{"mode":"global"}' }
        default { '{"mode":"global","tun":{"enable":true}}' }
    }
    $denied=$false
    try { Assert-VergeMode @{} 'global' } catch { $denied=$true }
    Check $denied "no Global handoff on mismatch $scenario"
}
"PASS $script:count managed core compatibility checks"
