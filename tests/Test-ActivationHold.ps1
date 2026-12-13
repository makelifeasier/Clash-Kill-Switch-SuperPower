#requires -Version 5.1
# Test handoff decisions without opening WFP or installing anything.
$ErrorActionPreference='Stop'
$ast=[Management.Automation.Language.Parser]::ParseFile((Join-Path (Split-Path $PSScriptRoot) 'Tray.ps1'),[ref]$null,[ref]$null)
foreach($def in $ast.EndBlock.Statements) {
    if($def -is [Management.Automation.Language.FunctionDefinitionAst] -and $def.Name -in 'Start-ActivationGuard','Test-ActivationReplacement','Enter-ActivationHold','Exit-ActivationHold','Complete-ActivationHold','Queue-UiAction') {
        . ([scriptblock]::Create($def.Extent.Text))
    }
}
function T($a,$b){$b}
Add-Type @"
public class ClashKillSwitch {
    public static bool Held;
    public static bool Rule;
    public bool Global;
    public static bool PersistentModeHoldVerified() { return Held; }
    public static bool RuleBoundaryVerified() { return Rule; }
    public bool OwnsGlobalPacketPolicy() { return Global; }
}
"@
$hold=[pscustomobject]@{Arms=0;Closes=0}
$hold|Add-Member ScriptMethod ArmPreparedHold {$this.Arms++}
$hold|Add-Member ScriptMethod Dispose {$this.Closes++}
$hold|Add-Member NoteProperty Verified $true
$hold|Add-Member ScriptMethod IsActivationHoldVerified {return $this.Verified}
$state=@{PreparedActivation=$hold;ActivationHold=$null;Standby=$false}
$chkPinUpstream=$chkPacketLayer=@{Checked=$true}
Start-ActivationGuard Validate
Start-ActivationGuard Disable
if($hold.Arms){throw 'Unexpected block'}
Start-ActivationGuard Enable
Enter-ActivationHold
if($state.PreparedActivation -or $hold.Arms -ne 1 -or $state.ActivationHold -ne $hold){throw 'Not idempotent'}
foreach($m in @($null,@{Ok=$false;Held=$true},@{Ok=$true;Held=$false;ProtectionReady=$false},@{Ok='false';Held=$true},@{Ok=$true;ProtectionReady='false'})){
    $failed=$false
    try {Complete-ActivationHold Enable @{ModeProtection=$m}} catch {$failed=$true}
    if(!$failed -or $hold.Closes -or !$state.ActivationHold){throw 'Premature release'}
}
Complete-ActivationHold Validate @{}
if($hold.Closes){throw 'Validation released hold'}
$owner=[ClashKillSwitch]::new()
$m=@{Mode='rule';Ok=$true;Held=$true;ProtectionReady=$false}
function Reject-Handoff($kind,$reply) {
    $rejected=$false
    try { Complete-ActivationHold $kind $reply } catch { $rejected=$true }
    if(!$rejected -or $hold.Closes -or !$state.ActivationHold){throw "Unsafe handoff $kind"}
}
Reject-Handoff SelectRuleProtection @{ModeProtection=$m}
Reject-Handoff Enable @{Started=@{Session=$owner}}
[ClashKillSwitch]::Held=$true
Reject-Handoff SelectGlobalProtection @{ModeProtection=$m}
if(!(Test-ActivationReplacement SelectRuleProtection @{ModeProtection=$m})){throw 'Missing service hold'}
$m.Held=$false;$m.ProtectionReady=$true;$m.RuleBoundary=$true
Reject-Handoff SelectRuleProtection @{ModeProtection=$m}
[ClashKillSwitch]::Rule=$true
Complete-ActivationHold SelectRuleProtection @{ModeProtection=$m}
if($hold.Closes -ne 1 -or $state.ActivationHold){throw 'Release failed'}
$state.PreparedActivation=$hold;$state.Standby=$true
Start-ActivationGuard DisableManagedProtection
Complete-ActivationHold DisableManagedProtection @{}
if($hold.Arms -ne 2 -or $hold.Closes -ne 1 -or !$state.ActivationHold){throw 'Standby gap'}
$hold.Verified=$false
$failed=$false
try{Start-ActivationGuard Enable}catch{$failed=$true}
if(!$failed){throw 'Lost standby trusted'}
$hold.Verified=$true
Start-ActivationGuard Enable
$owner.Global=$true
Complete-ActivationHold Enable @{Started=@{Session=$owner}}
if($hold.Arms -ne 2 -or $hold.Closes -ne 2 -or $state.ActivationHold){throw 'Standby replacement'}
$queue=(Get-Command Queue-UiAction).Definition
if($queue.IndexOf('Start-ActivationGuard') -lt 0 -or $queue.IndexOf('Start-ActivationGuard') -gt $queue.IndexOf('Get-UiSelectedSettings') -or $queue.IndexOf('Start-ActivationGuard') -gt $queue.IndexOf('Get-TrayWorker')){throw 'Preflight before activation gate'}
'PASS activation handoff and failure cases'
