#Requires -Version 5.1
# Pure compatibility and polling tests. No service or WFP calls.
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
. (Join-Path $root 'ManagedCore.ps1')
$script:count=0
function Check($ok,$case) { if (!$ok) { throw "Failed $case" }; $script:count++ }
function Get-ManagedCorePaths { return @{} }
function Get-ManagedCoreRecord($paths) { return $script:record }
function Get-InstalledModeProtectionCore { return @{Hash='managed'} }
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
$script:record=@{Phase='Enabled'}
Check ((Get-ManagedCoreCompatibility) -eq 'Changed') 'official stock replaced managed core'
$script:active='managed'
$script:interface=$true
Check ((Get-ManagedCoreCompatibility) -eq 'Ready') 'matching hash and interface'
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

function Start-Sleep([int]$Milliseconds) {}
function Invoke-MihomoPipeRequest { return '{"mode":"rule","tun":{"enable":true}}' }
function Test-TunReady { return $true }
$script:observations=0
function Get-ManagedCoreIdentity($paths) {
    ++$script:observations
    $pidSample=if ($script:observations -eq 1) { 10 } else { 20 }
    return @{Id=$pidSample;Started=$pidSample;Pipe='fixture';Hash='expected'}
}
Wait-ManagedCoreReady @{} 'expected' 'rule' $true $false
Check ($script:observations -eq 4) 'restart resets the consecutive healthy observations'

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
"PASS $script:count managed core compatibility checks"
