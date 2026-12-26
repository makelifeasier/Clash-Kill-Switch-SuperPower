#requires -Version 5.1
# Test handoff decisions without opening WFP or installing anything.
$ErrorActionPreference='Stop'
$main=[Management.Automation.Language.Parser]::ParseFile((Join-Path (Split-Path $PSScriptRoot) 'Clash-Kill-Switch.ps1'),[ref]$null,[ref]$null)
foreach($fn in $main.EndBlock.Statements) {
    if ($fn -is [Management.Automation.Language.FunctionDefinitionAst] -and $fn.Name -eq 'Test-ActiveModeReceipt') {
        . ([scriptblock]::Create($fn.Extent.Text))
    }
}
$ast=[Management.Automation.Language.Parser]::ParseFile((Join-Path (Split-Path $PSScriptRoot) 'Tray.ps1'),[ref]$null,[ref]$null)
foreach($def in $ast.EndBlock.Statements) {
    if($def -is [Management.Automation.Language.FunctionDefinitionAst] -and $def.Name -in 'Start-ActivationGuard','Test-ActivationReplacement','Enter-ActivationHold','Exit-ActivationHold','Complete-ActivationHold','Queue-UiAction','Get-RuleDisplay','Get-SignInDecision','Start-SignInCheck','Complete-SignInCheck') {
        . ([scriptblock]::Create($def.Extent.Text))
    }
}
function T($a,$b){$b}
Add-Type @"
public class ClashKillSwitch {
    public static bool Held;
    public static bool ModeInterlockHasObjects() { return Held; }
    public static bool Rule;
    public static bool ResidentHasObjects() { return false; }
    public static bool ResidentActive() { return false; }
    public static bool ResidentRuleActive() { return false; }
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
$workerState=@{}
$chkPinUpstream=$chkPacketLayer=@{Checked=$true}
Start-ActivationGuard Validate
Start-ActivationGuard Disable
if($hold.Arms){throw 'Unexpected block'}
Start-ActivationGuard Enable
Enter-ActivationHold
if($state.PreparedActivation -or $hold.Arms -ne 1 -or $state.ActivationHold -ne $hold){throw 'Not idempotent'}
foreach($m in @($null,@{Ok=$false;Held=$true},@{Ok=$true;Held=$false;ProtectionReady=$false},@{Ok='false';Held=$true},@{Ok=$true;ProtectionReady='false'})){
    $failed=$false
    try {Complete-ActivationHold Enable @{ModeProtection=$m;ActivationId=$workerState.ActivationId}} catch {$failed=$true}
    if(!$failed -or $hold.Closes -or !$state.ActivationHold){throw 'Premature release'}
}
Complete-ActivationHold Validate @{}
if($hold.Closes){throw 'Validation released hold'}
$owner=[ClashKillSwitch]::new()
$m=@{Mode='rule';Ok=$true;Held=$true;ProtectionReady=$false;LegacySpecializedPolicy=$false
    Resident=$false;ResidentVerified=$false;ResidentActive=$false;Requested=$null;AwaitingGlobal=$false}
function Reject-Handoff($kind,$reply) {
    $rejected=$false
    try { Complete-ActivationHold $kind $reply } catch { $rejected=$true }
    if(!$rejected -or $hold.Closes -or !$state.ActivationHold){throw "Unsafe handoff $kind"}
}
Reject-Handoff SelectRuleProtection @{ModeProtection=$m;ActivationId=$workerState.ActivationId}
Reject-Handoff Enable @{Started=@{Session=$owner};ActivationId=$workerState.ActivationId}
[ClashKillSwitch]::Held=$true
Reject-Handoff SelectGlobalProtection @{ModeProtection=$m;ActivationId=$workerState.ActivationId}
if(!(Test-ActivationReplacement SelectRuleProtection @{ModeProtection=$m})){throw 'Missing service hold'}
$m.Held=$false;$m.ProtectionReady=$true;$m.RuleBoundary=$true
Reject-Handoff SelectRuleProtection @{ModeProtection=$m;ActivationId=$workerState.ActivationId}
[ClashKillSwitch]::Rule=$true
Start-ActivationGuard SelectRuleProtection
$stale=$workerState.ActivationId
Start-ActivationGuard SelectRuleProtection
Reject-Handoff SelectRuleProtection @{ModeProtection=$m;ActivationId=$stale}
Reject-Handoff SelectRuleProtection @{ModeProtection=$m}
$hold.Verified=$false
Reject-Handoff SelectRuleProtection @{ModeProtection=$m;ActivationId=$workerState.ActivationId}
$hold.Verified=$true
Reject-Handoff SelectRuleProtection @{ModeProtection=$m;ActivationId=$workerState.ActivationId}
[ClashKillSwitch]::Held=$false
Complete-ActivationHold SelectRuleProtection @{ModeProtection=$m;ActivationId=$workerState.ActivationId}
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
Complete-ActivationHold Enable @{Started=@{Session=$owner};ActivationId=$workerState.ActivationId}
if($hold.Arms -ne 2 -or $hold.Closes -ne 2 -or $state.ActivationHold){throw 'Standby replacement'}
$state.Standby=$false
$state.PreparedActivation=$hold
Start-ActivationGuard RecoverTun
$receipt=@{ActivationId=$workerState.ActivationId;ModeProtection=$m;ClientMode=@{Mode='rule';Tun=$true;Interlock=$true};RecoveredTun=$true}
foreach($fault in 'stale','no-tun','mode','unconfirmed','held','text-tun','text-interlock','resident-mismatch','pending','legacy','awaiting','text-mode') {
    $bad=$receipt.Clone()
    $bad.ClientMode=$receipt.ClientMode.Clone()
    $bad.ModeProtection=$m.Clone()
    switch ($fault) {
        'stale' {$bad.ActivationId=$stale}
        'no-tun' {$bad.ClientMode.Tun=$false}
        'mode' {$bad.ClientMode.Mode='global'}
        'unconfirmed' {$bad.RecoveredTun=$false}
        'held' {$bad.ModeProtection.Held=$true}
        'text-tun' {$bad.ClientMode.Tun='false'}
        'text-interlock' {$bad.ClientMode.Interlock='false'}
        'resident-mismatch' {$bad.ModeProtection.Resident=$true}
        'pending' {$bad.ModeProtection.Requested='global'}
        'legacy' {$bad.ModeProtection.LegacySpecializedPolicy=$true}
        'awaiting' {$bad.ModeProtection.AwaitingGlobal=$true}
        'text-mode' {$bad.ClientMode.Mode=@('rule')}
    }
    $failed=$false
    try { Complete-ActivationHold RecoverTun $bad } catch { $failed=$true }
    if(!$failed -or $hold.Closes -ne 2 -or !$state.ActivationHold){throw "Unverified TUN recovery $fault"}
}
Complete-ActivationHold RecoverTun $receipt
if($state.ActivationHold -or $hold.Closes -ne 3){throw 'TUN recovery did not hand off'}
$queue=(Get-Command Queue-UiAction).Definition
if($queue.IndexOf('Start-ActivationGuard') -lt 0 -or $queue.IndexOf('Start-ActivationGuard') -gt $queue.IndexOf('Get-UiSelectedSettings') -or $queue.IndexOf('Start-ActivationGuard') -gt $queue.IndexOf('Get-TrayWorker')){throw 'Preflight before activation gate'}
# Simulate sign-in, delayed TUN, failure, explicit release and late callbacks.
Add-Type -AssemblyName System.Drawing
$AutoEnable=$true
$managedModeInstalled=$true
$pendingAction=@{Pipeline=$null}
$progressLabel=@{}
$state=@{PreparedActivation=$hold;ActivationHold=$null;Standby=$false}
$hold.Verified=$true
$before=$hold.Arms
function Show-ActionStage($text) {}
function Update-TrayState {}
$script:automatic=0
function Queue-UiAction($kind,$caption) {
    if($kind -ne 'Enable' -or !$state.ActivationHold) {throw 'Automatic activation without guard'}
    $script:automatic++
}
$view=@{Client=@{Mode='global';Tun=$false;Interlock=$true};Policy=@{Mode='off';Held=$false;Resident=$false};Unavailable=$false}
Start-SignInCheck
Start-SignInCheck
if(!$state.SignInWait -or $hold.Arms -ne $before+1){throw 'Sign-in hold was not acquired exactly once'}
Complete-SignInCheck $view
$view.Client.Tun=$true
$view.Unavailable=$true
Complete-SignInCheck $view
$view.Unavailable=$false
$view.Client.Mode='rule'
Complete-SignInCheck $view
if($script:automatic -or !$state.ActivationHold){throw 'Early activation or changed mode'}
$view.Client.Mode='global'
Complete-SignInCheck $view
Complete-SignInCheck $view
if($script:automatic -ne 1 -or $state.SignInWait){throw 'Late client was not activated once'}
$state.SignInWait=[Diagnostics.Stopwatch]::StartNew()
Exit-ActivationHold
Complete-SignInCheck $view
if($script:automatic -ne 1 -or $state.SignInWait){throw 'Canceled request reactivated'}
$state.ActivationHold=$hold
$state.SignInWait=@{Elapsed=@{TotalSeconds=91}}
Complete-SignInCheck $view
if(!$state.ActivationHold -or $script:automatic -ne 1 -or $state.SignInWait){throw 'Timeout released guard'}
$view.Policy.Resident=$true
if((Get-SignInDecision $view $true $false) -ne 'Standby'){throw 'Resident standby lost'}
$view.Policy.Mode='rule'
$view.Client.Mode='rule'
$view.Policy.ProtectionReady=$true
if((Get-SignInDecision $view $true $false) -ne 'Wait'){throw 'Rule boundary missing'}
$view.Policy.RuleBoundary=$true
foreach($flag in 'Requested','LegacySpecializedPolicy') {
    $view.Policy[$flag]=$true
    if((Get-SignInDecision $view $true $false) -ne 'Wait'){throw "Invalid Rule state at sign-in: $flag"}
    $view.Policy.Remove($flag)
}
if((Get-SignInDecision $view $true $false) -ne 'Enable'){throw 'Ready Rule could not resume'}
$view.Policy.Held=$true
if((Get-SignInDecision $view $true $false) -ne 'Wait'){throw 'Unverified Rule treated as active'}
'PASS activation handoff, delayed sign-in, cancellation, timeout and failure cases'
