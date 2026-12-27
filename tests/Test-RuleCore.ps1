#Requires -Version 5.1
# Load real decisions without starting the tray or touching Windows filtering services.
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$script:count = 0
function Check($ok,$name) { if (!$ok) { throw "Failed: $name" }; $script:count++ }
function Denied([scriptblock]$body,$name) {
    $failed = $false
    try { $null = & $body } catch { $failed = $true }
    Check $failed $name
}
function T($zh,$en) { return $en }
foreach ($file in 'Clash-Kill-Switch.ps1','ManagedCore.ps1','Tray.ps1') {
    $ast = [Management.Automation.Language.Parser]::ParseFile((Join-Path $root $file),[ref]$null,[ref]$null)
    foreach ($node in $ast.EndBlock.Statements) {
        if ($node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -in
            'Get-KillSwitchSettings','Get-DefaultKillSwitchSettings','Save-KillSwitchSettings',
            'Get-RuleCorePlan','Assert-ManagedCoreSwitchIdle','Start-RulePlan','Test-CoreMaintenanceDue') {
            . ([scriptblock]::Create($node.Extent.Text))
        }
        if ($node -is [Management.Automation.Language.AssignmentStatementAst] -and $node.Left.Extent.Text -eq '$runWorkerAction') {
            $action = $node.Right.Expression.ScriptBlock.GetScriptBlock()
        }
    }
}

$script:SettingsPath = Join-Path ([IO.Path]::GetTempPath()) ([guid]::NewGuid().ToString('N') + '.json')
try {
    Check (!(Get-KillSwitchSettings).AutoMaintainCore) 'off by default'
    foreach ($raw in '{}','{','{"AutoMaintainCore":"true"}','{"AutoMaintainCore":1}') {
        [IO.File]::WriteAllText($script:SettingsPath,$raw)
        Check (!(Get-KillSwitchSettings).AutoMaintainCore) 'no implicit consent'
    }
    $s = Get-KillSwitchSettings
    $s.AutoMaintainCore = $true
    Save-KillSwitchSettings $s
    Check (Get-KillSwitchSettings).AutoMaintainCore 'persist permission'
    $s.AutoMaintainCore = $false
    Save-KillSwitchSettings $s
    Check (!(Get-KillSwitchSettings).AutoMaintainCore) 'revoke permission'
} finally { [IO.File]::Delete($script:SettingsPath) }

$state = @{}
$pendingAction = @{}
$chkAutoMaintainCore = @{Checked=$false}
$policy = @{Ok=$true;Mode='off';Held=$false;Resident=$false;RuleBoundary=$false;ProtectionReady=$false;LegacySpecializedPolicy=$false}
$snapshot = @{Policy=$policy;CoreCompatibility='Changed';Unavailable=$false}
Check (!(Test-CoreMaintenanceDue $snapshot)) 'opt out'
$chkAutoMaintainCore.Checked = $true
Check (Test-CoreMaintenanceDue $snapshot) 'idle reset'
foreach ($key in 'Session','ActivationHold','CoreRecoveryHold','ModeTransitionHold','MaintenanceAttempted','Exiting','Standby','CorePromptOpen') {
    $state[$key]=$true
    Check (!(Test-CoreMaintenanceDue $snapshot)) "inhibit on $key"
    $state.Remove($key)
}
foreach ($value in 'Stock','Ready','RecoveryPending','Unavailable') {
    $snapshot.CoreCompatibility = $value
    Check (!(Test-CoreMaintenanceDue $snapshot)) "no background switch for $value"
}
$snapshot.CoreCompatibility = 'Changed'
foreach ($flag in 'Held','Resident','RuleBoundary','ProtectionReady','LegacySpecializedPolicy') {
    $policy[$flag]=$true
    Check (!(Test-CoreMaintenanceDue $snapshot)) "respect policy $flag"
    $policy[$flag]=$false
}
$snapshot.Unavailable=$true
Check (!(Test-CoreMaintenanceDue $snapshot)) 'missing service'
$snapshot.Unavailable=$false
$pendingAction.Pipeline=$true
Check (!(Test-CoreMaintenanceDue $snapshot)) 'no concurrent operation'
$pendingAction.Clear()

$stock = 'A' * 64
$events = [Collections.Generic.List[string]]::new()
$fixture = @{phase='Enabled';ready=$false;offline=$false;outcome='Enabled';hash=$stock}
$TrayWorkerState = @{}
function Test-ManagedCorePair { !$fixture.stale }
function Get-ManagedCorePaths { @{} }
function Get-ManagedCoreRecord { @{Phase=$fixture.phase} }
function Get-ModeProtectionController {
    if (!$fixture.ready) { throw 'No approved controller' }
    $events.Add('controller')
    @{Pipe='test';Hash='test'}
}
function Get-InstalledModeProtectionCore { @{Hash='test'} }
function Test-ModeCoreOffline { $fixture.offline }
function Get-ManagedCoreBaseline { @{Identity=@{Hash=$fixture.hash}} }
function Resolve-ManagedCorePackage { @{Hash='managed'} }
function Get-FileHash { @{Hash=$stock} }
function Assert-ManagedCoreSource($paths,$prior,$base,$vendor) {
    if ($base.Identity.Hash -cne $vendor) { throw 'Unknown core' }
}
function Invoke-ModeProtectionBroker($op,$Mode) {
    if ($op -eq 'stage') { $events.Add('stage'); return @{Held=$true} }
    $policy
}
function Exit-NamedMutex {}
function Invoke-MihomoPipeRequest($pipe,$path,$Method,$ExpectedCoreHash) {
    if ($path -eq '/configs') { return '{"mode":"rule","tun":{"enable":true}}' }
    if ($path -eq '/clashkill-interlock' -and $Method -eq 'POST') { $events.Add('confirm') }
}
function Get-SublayerAuditSummary { @{Summary='test'} }
function Invoke-ManagedCoreChange([bool]$enable,[string]$ExpectedOriginal,[switch]$Maintenance) {
    if (!$enable -or (!$Maintenance -and $ExpectedOriginal -cne $stock)) { throw 'Unauthorized' }
    $events.Add('switch')
    $fixture.ready = $fixture.outcome -eq 'Enabled'
    @{Outcome=$fixture.outcome;Hold=($fixture.outcome -eq 'RecoveryPending')}
}
function Queue-UiAction($kind,$caption,$expectedOriginal) {
    $script:queued = @{Action=$kind;Original=$expectedOriginal}
}
Add-Type @"
public class ClashKillSwitch {
    public static bool Existing;
    public bool Valid=true, Closed;
    public static bool Deny;
    public static ClashKillSwitch Last;
    public static ClashKillSwitch HoldForModeTransition(bool ignored) {
        if (Deny) throw new System.Exception("renew");
        return Last=new ClashKillSwitch();
    }
    public bool IsActivationHoldVerified() { return Valid && !Closed; }
    public void Dispose() { Closed=true; }
    public static bool IsActive() { return false; }
    public static bool ResidentHasObjects() { return false; }
    public static bool ModeInterlockHasObjects() { return false; }
    public static bool RuleBoundaryHasObjects() { return Existing; }
}
"@
$fixture.phase='Pending'
Denied { Get-RuleCorePlan } 'pending recovery'
$fixture.phase='Enabled'
$fixture.hash='other'
Denied { Get-RuleCorePlan } 'unknown core'
$fixture.hash=$stock
$policy.Mode='global'
Denied { Get-RuleCorePlan } 'active global protection'
$policy.Mode='off'
[ClashKillSwitch]::Existing=$true
Denied { Get-RuleCorePlan } 'partial WFP objects'
[ClashKillSwitch]::Existing=$false
$fixture.offline=$true
Check ((Get-RuleCorePlan) -eq 'Offline') 'offline preselection'
$fixture.offline=$false
$plan = (& $action 'CheckRuleCore' @{}).RulePlan
Check ($plan -ceq $stock -and !$events.Count) 'non-mutating preflight'
Start-RulePlan $plan
Check ($queued.Action -eq 'PrepareRuleCore' -and $queued.Original -ceq $stock) 'authorize before package download'
Check ((& $action 'PrepareRuleCore' @{} $stock).RulePlan -ceq $stock) 'prepare before blocking the network'
Denied { & $action 'PrepareRuleCore' @{} ('F'*64) } 'preparation rejects a changed source'
Denied { & $action 'MaintainManagedCore' @{AutoMaintainCore='true'} } 'reject invalid consent'
Denied { & $action 'SelectRuleProtection' @{} 'x' } 'invalid grant'
$TrayWorkerState.Session=$true
Denied { & $action 'SelectRuleProtection' @{} $plan } 'late global protection'
$TrayWorkerState.Clear()
Check (!$events.Count) 'no side effects on refusals'
foreach ($outcome in 'RolledBack','RecoveryPending') {
    $fixture.outcome=$outcome
    $events.Clear()
    $r = & $action 'SelectRuleProtection' @{} $plan
    Check ($r.Warning -and !$r.ModeProtection -and $r.CoreChange.Outcome -eq $outcome -and
        $r.CoreChange.Hold -eq ($outcome -eq 'RecoveryPending') -and ($events -join ',') -eq 'switch') "no stage on $outcome"
}
$events.Clear()
$fixture.outcome='Enabled'
$r = & $action 'SelectRuleProtection' @{} $plan
Check (($events -join ',') -eq 'switch,controller,stage,confirm') 'switch before stage, recheck before confirmation'
$events.Clear()
Start-RulePlan (Get-RuleCorePlan)
Check (!$queued.Original -and $queued.Action -eq 'SelectRuleProtection' -and ($events -join ',') -eq 'controller') 'ready core needs no switch'
$events.Clear()
$r = & $action $queued.Action @{} $queued.Original
Check (($events -join ',') -eq 'controller,stage,confirm' -and !$r.CoreChange) 'warm activation verifies the live controller without replacing it'
$events.Clear()
$fixture.ready=$false
function Get-ClientModeSnapshot { @{Mode='rule';Interlock=$false} }
Denied { & $action $queued.Action @{} $queued.Original } 'stale ready hint cannot grant a switch or stage protection'
Check (!$events.Count) 'no side effects when the live controller changed'
# Exercise the real publication and recovery paths without a production mutex, I/O or WFP.
& {
    $ast = [Management.Automation.Language.Parser]::ParseFile((Join-Path $root 'ManagedCore.ps1'),[ref]$null,[ref]$null)
    $code = $ast.Find({param($d) $d -is [Management.Automation.Language.FunctionDefinitionAst] -and $d.Name -eq 'Invoke-ManagedCoreChange'},$true).Extent.Text
    $code = $code.Replace('Global\MihomoKillSwitch.ManagedCore',[guid]::NewGuid().ToString())
    if ($code.Contains('Global\')) { throw 'Unexpected global mutex' }
    . ([scriptblock]::Create($code))
    $stock='A'*64; $managed='B'*64
    function Get-ManagedCorePaths { @{Store=$env:TEMP;Gui='gui';Live='live';Original='orig'} }
    function Get-ManagedCoreRecord { $null }
    function Get-InstalledModeProtectionCore { @{Hash=$managed} }
    function Get-ManagedCoreBaseline { @{Identity=@{Id=1;Started=2;Hash=$stock};Mode='rule';Tun=$true;Version='2.6.0'} }
    function Get-StableManagedCoreBaseline { Get-ManagedCoreBaseline }
    function Get-FileHash($LiteralPath) { if($LiteralPath -eq 'live'){@{Hash=$test.Live}}else{@{Hash=$stock}} }
    function Get-Item { @{VersionInfo=@{ProductVersion='2.6.0'}} }
    function Resolve-ManagedCorePackage { @{Hash=$managed;Path='next'} }
    function New-ManagedCoreBackupDirectory {}
    function Test-Path { $true }
    function Test-ProtectedExecutablePath { $true }
    function Assert-ManagedCoreSwitchIdle {}
    function Assert-ManagedCoreSource {}
    function Save-ManagedCoreRecord {}
    function Select-ManagedCoreApproval {}
    function Reset-ManagedCoreApproval {}
    function Stop-ManagedVerge {
        $test.Stops++
        if ($test.Stops -eq 1 -and $test.Fault -in 'lost','unrecoverable') {
            [ClashKillSwitch]::Last.Valid=$false
            [ClashKillSwitch]::Deny=($test.Fault -eq 'unrecoverable')
        }
    }
    function Start-ManagedVerge { if(![ClashKillSwitch]::Last.IsActivationHoldVerified()){$test.Unsafe=$true} }
    function Publish-ManagedVergeCore($paths,$source,$wanted,$live) {
        if(![ClashKillSwitch]::Last.IsActivationHoldVerified()){$test.Unsafe=$true}
        $test.Live=$wanted
        $test.Writes++
    }
    function Wait-ManagedCoreReady($paths,$want) {
        if ($want -eq $managed -and $test.Fault -eq 'late') { [ClashKillSwitch]::Last.Valid=$false }
    }
    # Simulate interruption between saving Pending and publishing the new core.
    & {
        . (Join-Path $root 'CoreUpdates.ps1')
        function Select-ManagedCoreApproval {}
        function Reset-ManagedCoreApproval {}
        $stock='AB30F18DBE4DAA7923CE119287E6493C190A63EB18CA12ECBC00AB2549AE7A89'
        $old='3FA902B62FDBADB5EC07E117EA5CC3831FAAE945A023D67024A602886B82790D'
        $managed='B8F0BEB054AD9871D500DD065DE346F129D0EBE792546EDF9896A28894F54536'
        $test=@{Live=$old;Stops=0;Writes=0}
        $receipt=@{Phase='Pending';Verge='2.6.0';Original=$stock;Managed=$managed;Mode='global';Tun=$true}
        function Get-ManagedCoreRecord { $receipt }
        function Get-StableManagedCoreBaseline { Get-ManagedCoreBaseline }
        function Get-ManagedCoreBaseline { @{Identity=@{Id=1;Started=2;Hash=$test.Live};Mode='global';Tun=$true;Version='2.6.0'} }
        $test.Live='C'*64
        Denied { Invoke-ManagedCoreChange $false } 'unknown core after interruption'
        $test.Live=$old
        $reply=Invoke-ManagedCoreChange $false
        Check ($reply.Outcome -eq 'Restored' -and $test.Live -ceq $stock -and $test.Writes -eq 1 -and !$test.Unsafe) 'interrupted migration restores verified vendor'
        $receipt.Phase='Enabled'
        $receipt.Managed=$old
        function Get-InstalledModeProtectionCore([switch]$Bundled) {
            if ($Bundled) { return @{Hash=$managed} }
            return @{Hash=$old}
        }
        $test.Live=$old
        $test.Writes=0
        $grant=@{AutoMaintainCore=$true;AllowCoreUpdates=$false}
        function Get-KillSwitchSettings { $grant }
        function Resolve-ManagedCorePackage { @{Hash=$managed;Path='next';Bundled=$true} }
        Denied { Invoke-ManagedCoreChange $true -Maintenance } 'legacy grant cannot migrate'
        Check ($test.Writes -eq 0) 'unapproved migration writes nothing'
        $grant.AllowCoreUpdates=$true
        $reply=Invoke-ManagedCoreChange $true -Maintenance
        Check ($reply.Outcome -eq 'Enabled' -and $test.Live -ceq $managed -and $test.Writes -eq 1 -and !$test.Unsafe) 'approved in-place interlock upgrade'
    }
    foreach ($fault in 'normal','lost','late','unrecoverable') {
        $test=@{Live=$stock;Fault=$fault;Stops=0;Writes=0}
        [ClashKillSwitch]::Deny=$false
        $reply=Invoke-ManagedCoreChange $true
        Check (!$test.Unsafe) "publication and start need verified hold ($fault)"
        switch ($fault) {
            normal { Check ($reply.Outcome -eq 'Enabled' -and $test.Live -eq $managed -and $test.Writes -eq 1) 'normal switch' }
            lost { Check ($reply.Outcome -eq 'RolledBack' -and $test.Live -eq $stock -and !$test.Writes) 'lost before publish' }
            late { Check ($reply.Outcome -eq 'RolledBack' -and $test.Live -eq $stock -and $test.Writes -eq 2) 'lost during health checks' }
            unrecoverable { Check ($reply.Outcome -eq 'RecoveryPending' -and $reply.Hold -and !$reply.Hold.Closed -and $test.Stops -eq 1 -and !$test.Writes) 'renewal unavailable' }
        }
    }
}
"PASS $script:count Rule core checks"
