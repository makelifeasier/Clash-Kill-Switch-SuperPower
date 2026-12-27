#Requires -Version 5.1
# Local fixtures only. No host WFP sessions, controller requests or mode changes.
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
foreach($path in 'Clash-Kill-Switch.ps1','Tray.ps1'){
    $ast=[Management.Automation.Language.Parser]::ParseFile((Join-Path $root $path),[ref]$null,[ref]$null)
    foreach($def in $ast.EndBlock.Statements){
        if($def -is [Management.Automation.Language.FunctionDefinitionAst] -and $def.Name -in
            'Get-ModeProtectionController','Read-MihomoConfigHeader','Get-ClientModeSnapshot','Get-ModeReadback','Test-ActiveModeReceipt','Test-ModeReadDue','Test-TunRecoveryDue','Get-ClientModeText','Get-TrayDiagnosticSummary','Get-RuleDisplay','Sync-GlobalSession','Get-CompletedTrayAction','Close-IdleTrayWorker','Get-TrayWorker','Start-TrayWorkerWarmup','Complete-TrayWorkerWarmup'){
            . ([scriptblock]::Create($def.Extent.Text))
        }
    }
}
$count=0
function Assert-Status([bool]$condition,[string]$name){if(!$condition){throw "Failed: $name"}; $script:count++}
function T($zh,$en){return $en}
function Format-TrayUpstream($s){return $s}
$fixture=[pscustomobject]@{
    LastResult='private-data'; ClientMode=@{Mode="rule";Tun=$true;TunUnverified=$false}
    ModeProtection=@{Mode="global";Held=$false;Resident=$true};ModeUnavailable=$false
    Session=$null;ActiveSettings=$null
}
$report=Get-TrayDiagnosticSummary $fixture '2.0.0'
Assert-Status ($report.Contains('Client mode = Rule') -and $report.Contains('Service mode = Global') -and !$report.Contains('private-data')) 'diagnostic whitelist'
$fixture.ClientMode.Mode="bad private-data"
$fixture.ModeProtection.Mode="private-data"
$fixture.ModeProtection.Held="private-data"
$report=Get-TrayDiagnosticSummary $fixture 'private-data'
Assert-Status (!$report.Contains('private-data') -and $report.Contains('Unknown')) 'reject freeform diagnostics'
# A local signal can only advance a status read. Modifying its contents
# cannot grant a mode switch. No filesystem watcher or host policy needed.
$hint=[IO.Path]::GetTempFileName()
try {
    $poll=@{Idle=@{IsRunning=$false;ElapsedMilliseconds=0};SignalPath=$hint}
    Assert-Status (Test-ModeReadDue $poll $true $false) 'immediate startup read'
    $poll.Idle.IsRunning=$true
    Assert-Status (!(Test-ModeReadDue $poll $true $false)) 'unchanged policy does not increase service calls'
    [IO.File]::SetLastWriteTimeUtc($hint,[datetime]::UtcNow.AddSeconds(-10))
    Assert-Status (Test-ModeReadDue $poll $true $false) 'new generation wakes resident read'
    Assert-Status (!(Test-ModeReadDue $poll $true $false)) 'one wake per hint'
    Assert-Status (Test-ModeReadDue $poll $false $true) 'explicit refresh'
    $poll.SignalPath=$null
    Assert-Status (!(Test-ModeReadDue $poll $true $false)) 'inaccessible signal does not spin'
    $poll.Idle.ElapsedMilliseconds=1200
    Assert-Status (Test-ModeReadDue $poll $true $false) 'normal polling survives missing hint'
} finally { [IO.File]::Delete($hint) }
$fixture=@{config='{"mode":"Rule","tun":{"enable":true}}';stock=$true;service='ready'}
$fixture.tunUp=$true
function Test-TunReady([switch]$RequireReading) {
    if ($fixture.unknown -and $RequireReading) { throw 'no adapter access' }
    return $fixture.tunUp
}
function Get-MihomoClientContext { @{Pipe='test'} }
& {
    function Get-InstalledModeProtectionCore { @{Hash='approved'} }
    function Invoke-MihomoPipeRequest($pipe,$api,$ExpectedCoreHash) {
        if ($pipe -ne 'test' -or $api -ne '/clashkill-interlock' -or $ExpectedCoreHash -ne 'approved') { throw 'unexpected controller request' }
        return $response
    }
    $response='{"version":1}'
    $controller=Get-ModeProtectionController
    Assert-Status ($controller.Interlock -is [bool] -and $controller.Interlock) 'integer interlock version'
    foreach ($response in '{}','{"version":null}','{"version":"1"}','{"version":true}','{"version":1.0}','{"version":[1]}','{"version":2}') {
        $rejected=$false
        try { $null=Get-ModeProtectionController } catch { $rejected=$true }
        Assert-Status $rejected "reject interlock response $response"
    }
}
function Invoke-LocalMihomoGet($client,$api) {
    if($api -ne '/configs'){throw 'unexpected API'}
    return $fixture.config
}
function Invoke-MihomoPipeGet($pipe,$api) {
    if($fixture.stock){throw 'HTTP 404'}
    if($pipe -ne 'test' -or $api -ne '/clashkill-interlock'){throw 'unexpected capability check'}
    return '{"version":1}'
}
function Invoke-ModeProtectionBroker($action) {
    if($action -ne 'status'){throw 'unexpected mutation'}
    if($fixture.service -eq 'error'){throw 'no service'}
    if($fixture.service -eq 'stale'){return @{Mode='rule';Held=$false;RuleBoundary=$true}}
    if($fixture.service -eq 'off'){return @{Mode='off';Held=$false;RuleBoundary=$false;ProtectionReady=$false}}
    return @{Mode='rule'; Held=$false; RuleBoundary=$true; ProtectionReady=$true}
}
$s=Get-ModeReadback $true
Assert-Status ($s.Client.Mode -eq 'rule' -and $s.Client.Tun -and !$s.Client.Interlock) 'stock Rule read without capability'
Assert-Status ((Get-ClientModeText $s.Client) -eq 'Rule · TUN on') 'separate routing mode display'
Assert-Status ((Get-RuleDisplay $s.Policy $s.Client).Level -ne 'ready') 'stock reply never authorizes green'
$fixture.config='{"mode":"Global","tun":{"enable":true}}'
$s=Get-ModeReadback $true
Assert-Status ($s.Client.Mode -eq 'global' -and $s.Client.Tun -and !$s.Client.Interlock) 'stock Global cannot advertise the switch to Rule'
$fixture.stock=$false
$s=Get-ModeReadback $true
Assert-Status ($s.Client.Mode -eq 'global' -and $s.Client.Interlock) 'managed Global advertises the switch back to Rule'
$previousService=$fixture.service
$fixture.service='off'
$fixture.tunUp=$false
$login=Get-ModeReadback $true $false $true
Assert-Status (!$login.Client.Tun -and $login.Client.TunUnverified -and $login.Policy.Mode -eq 'off') 'sign-in waits for Windows TUN even when policy is off'
$fixture.tunUp=$true
$login=Get-ModeReadback $true $false $true
Assert-Status ($login.Client.Tun -and !$login.Client.TunUnverified) 'sign-in sees restored TUN'
$fixture.service=$previousService
$fixture.config='{"mode":"Rule","tun":{"enable":true}}'
$s=Get-ModeReadback $true
Assert-Status ((Get-RuleDisplay $s.Policy $s.Client).Level -eq 'ready') 'verified Rule requires both sources'
$fixture.tunUp=$false
$lost=Get-ModeReadback $true
Assert-Status ($lost.Policy.ProtectionReady -and !$lost.Client.Tun -and $lost.Client.TunUnverified) 'Windows down despite core config'
Assert-Status ((Get-RuleDisplay $lost.Policy $lost.Client).Level -ne 'ready' -and
    (Get-ClientModeText $lost.Client) -eq 'Rule · TUN unavailable') 'disconnected adapter cannot show ready'
$fixture.tunUp=$true
$s=Get-ModeReadback $true
Assert-Status ((Get-RuleDisplay $s.Policy $s.Client).Level -eq 'ready' -and !$s.Client.TunUnverified) 'route recovered'
foreach($property in 'ProtectionReady','RuleBoundary','Held','LegacySpecializedPolicy'){
    $bad=$s.Policy.Clone()
    $bad[$property]=$property -in 'Held','LegacySpecializedPolicy'
    Assert-Status ((Get-RuleDisplay $bad $s.Client).Level -ne 'ready') "not ready on $property"
}
foreach($f in 'error','stale'){
    $fixture.service=$f
    $s=Get-ModeReadback $true
    Assert-Status ($s.Unavailable -and !$s.Policy -and $s.Client.Mode -eq 'rule') "controller mode survives service $f"
}
$fixture.service='ready'
$fixture.config='{"mode":"rule","tun":{"enable":false}}'
$s=Get-ModeReadback $true
Assert-Status ((Get-RuleDisplay $s.Policy $s.Client).Hint -like '*Enable TUN*') 'TUN off'
foreach($mode in 'global','direct'){
    $fixture.config='{"mode":"'+$mode+'","tun":{"enable":true}}'
    $s=Get-ModeReadback $true
    Assert-Status ($s.Client.Mode -eq $mode -and (Get-RuleDisplay $s.Policy $s.Client).Level -ne 'ready') "mode is $mode"
}
foreach($json in '{}','not JSON','{"mode":"rule","tun":{"enable":"false"}}','{"mode":"bogus","tun":{"enable":true}}'){
    $fixture.config=$json
    Assert-Status ((Get-ClientModeSnapshot).Mode -eq 'unknown') 'reject malformed controller status'
}
function Invoke-CompletionFixture($code,$expectSuccess) {
    $pipe=[PowerShell]::Create()
    try {
        $null=$pipe.AddScript($code)
        $async=$pipe.BeginInvoke()
        $success=$false
        try { $reply=Get-CompletedTrayAction $pipe $async; $success=[bool]$reply.Started }
        catch { if($expectSuccess){throw} }
        Assert-Status ($success -eq $expectSuccess) 'PowerShell completion result'
        if($expectSuccess) {
            Assert-Status ($pipe.Streams.Error.Count -eq 0 -and $reply.Started.Effective.PinUpstreamIps) 'caught fallback preserves pin'
        }
    } finally { $pipe.Dispose() }
}
Invoke-CompletionFixture 'function Read-Core {throw "stock"};try {Read-Core}catch { $fallback=$true }; @{Started=@{Effective=@{PinUpstreamIps=$true}}}' $true
Invoke-CompletionFixture 'Write-Error "failure"; @{Started=$true}' $false
Invoke-CompletionFixture 'throw "terminated"' $false
Invoke-CompletionFixture '"unexpected"' $false
Invoke-CompletionFixture '' $false
$state=@{Session=$null;SessionGeneration=0}
$session=[object]::new()
$workerState=@{Session=$session;Started=@{Session=$session;Effective=@{PinUpstreamIps=$true;PacketLayerLock=$true};TunIfIndex=7;UpstreamFingerprint='a';UpstreamSummary='masked'}}
Sync-GlobalSession
Assert-Status ($state.ActiveSettings.PinUpstreamIps -and $state.TunIfIndex -eq 7 -and $state.SessionGeneration -eq 1) 'real session wins over late action failure'
Sync-GlobalSession
Assert-Status ($state.SessionGeneration -eq 1) 'no reset on audit'
$workerState.Session=[object]::new()
Sync-GlobalSession
Assert-Status ($null -eq $state.ActiveSettings -and !$state.UpstreamFingerprint) 'no previous settings claimed for unknown session'
$workerState.Session=$null
Sync-GlobalSession
Assert-Status (!$state.ActiveSettings -and !$state.Session) 'clear on disable'
# Keep just the warm runspace after successful handoff. Never close the owner of a live mutex.
foreach ($case in 'verified','failed','held','boundary','unready','wrong-mode','no-client','locked','active') {
    $workerLifetime=@{Runspace=[PowerShell]::Create()}
    $workerState=@{Session=($case -eq 'active');Lock=($case -eq 'locked')}
    $completed=@{ClientMode=@{Mode='rule'};ModeProtection=@{Mode='rule';ProtectionReady=$true;RuleBoundary=$true;Held=$false}}
    switch ($case) {
        'failed' { $completed=$null }
        'held' { $completed.ModeProtection.Held=$true }
        'boundary' { $completed.ModeProtection.RuleBoundary=$false }
        'unready' { $completed.ModeProtection.ProtectionReady=$false }
        'wrong-mode' { $completed.ModeProtection.Mode='global' }
        'no-client' { $completed.ClientMode=$null }
    }
    try {
        Close-IdleTrayWorker $completed
        Assert-Status (($null -ne $workerLifetime.Runspace) -eq ($case -in 'verified','locked','active')) "worker lifetime $case"
    } finally { if ($workerLifetime.Runspace) { $workerLifetime.Runspace.Dispose() } }
}
# Use local runspaces. A late or failed import cannot own the worker.
function New-CoreHelperRunspace { $run=[RunspaceFactory]::CreateRunspace(); $run.Open(); return $run }
$pendingAction=@{Pipeline=$null}
$workerState=@{Session=$null;Lock=$null}
$workerLifetime=@{Runspace=$null;Warmup=$null;WarmupAttempted=$false}
$fixture.config='{"mode":"rule","tun":{"enable":true}}'
foreach($case in 'held','no-tun','unknown','unavailable','busy','locked','unpaired'){
    $bad=Get-ModeReadback $true
    $bad.CoreCompatibility='Ready'
    switch($case){
        'held'        { $bad.Policy.Held=$true }
        'no-tun'      { $bad.Client.Tun=$false }
        'unknown'     { $bad.Client.Mode='unknown' }
        'unavailable' { $bad.Unavailable=$true }
        'busy'        { $pendingAction.Pipeline=$true }
        'locked'      { $workerState.Lock=$true }
        'unpaired'    { $bad.CoreCompatibility='Changed' }
    }
    Start-TrayWorkerWarmup $bad
    Assert-Status (!$workerLifetime.WarmupAttempted) "skip worker warmup $case"
    $workerState.Lock=$pendingAction.Pipeline=$null
}
foreach($case in 'ready','error','early','exit'){
    $run=New-CoreHelperRunspace
    $pipe=[PowerShell]::Create()
    $pipe.Runspace=$run
    $signal=[Threading.ManualResetEventSlim]::new($false)
    try {
        $null=$pipe.AddScript('param($gate,$fail) $gate.Wait(5000); if ($fail) { throw "fixture" }').AddArgument($signal).AddArgument($case -eq 'error')
        $async=$pipe.BeginInvoke()
        $workerLifetime.Warmup=@{Pipeline=$pipe;Runspace=$run;Async=$async;Discard=$false}
        if ($case -eq 'early') {
            $immediate=Get-TrayWorker
            Assert-Status ($immediate -ne $run -and !$async.IsCompleted -and $workerLifetime.Warmup.Discard) 'click never waits for warmup'
        }
        $signal.Set()
        Assert-Status ($async.AsyncWaitHandle.WaitOne(5000)) 'fixture completed'
        Complete-TrayWorkerWarmup -Shutdown:($case -eq 'exit')
        Assert-Status (!$workerLifetime.Warmup -and (($workerLifetime.Runspace -eq $run) -eq ($case -eq 'ready'))) "adopt only completed worker $case"
        if ($case -eq 'early') { Assert-Status ($workerLifetime.Runspace -eq $immediate) 'late result cannot replace active worker' }
        if ($case -ne 'ready') { Assert-Status ($run.RunspaceStateInfo.State -eq 'Closed') "discard $case" }
    } finally {
        $signal.Set()
        Complete-TrayWorkerWarmup -Shutdown
        Close-IdleTrayWorker
        $signal.Dispose()
    }
}
# Feed synthetic pipe paths to the real selection code, without contacting a controller.
$defs=[Management.Automation.Language.Parser]::ParseFile((Join-Path $root 'Clash-Kill-Switch.ps1'),[ref]$null,[ref]$null)
foreach($def in $defs.EndBlock.Statements){
    if($def -is [Management.Automation.Language.FunctionDefinitionAst] -and $def.Name -in 'Get-ClashAppDataDir','Resolve-MihomoPipeName'){
        $body=$def.Extent.Text.Replace("[System.IO.Directory]::GetFiles('\\.\pipe\')",'$fakePipes')
        if($body -eq $def.Extent.Text){throw 'Pipe fixture substitution missing'}
        . ([scriptblock]::Create($body))
    }
}
& {
    function Test-Path { $false }
    $fakePipes=[string[]]@()
    Assert-Status ($null -eq (Resolve-MihomoPipeName)) 'no live pipe'
    $fakePipes=[string[]]@('\\.\pipe\VeRgE-Mihomo-A')
    Assert-Status ((Resolve-MihomoPipeName) -ceq 'VeRgE-Mihomo-A') 'single live pipe'
    $fakePipes+='\\.\pipe\other','\\.\pipe\verge-mihomo-bad name'
    Assert-Status ((Resolve-MihomoPipeName) -ceq 'VeRgE-Mihomo-A') 'ignore unrelated and invalid pipes'
    $fakePipes+='\\.\pipe\verge-mihomo-b'
    $rejected=$false
    try { Resolve-MihomoPipeName } catch { $rejected=$_.Exception.Message -like 'Multiple Mihomo controllers*' }
    Assert-Status $rejected 'ambiguous controllers'
    $fakePipes+='\\.\pipe\verge-mihomo-production-01'
    Assert-Status ((Resolve-MihomoPipeName) -ceq 'verge-mihomo-production-01') 'unique production pipe'
    function Test-Path($LiteralPath) { $LiteralPath -match '\\(FlClash|mihomo-party)$' }
    $fakePipes=[string[]]@('\\.\pipe\FlClash-1')
    Assert-Status ((Get-ClashAppDataDir) -like '*\FlClash') 'one active client'
    $fakePipes+='\\.\pipe\mihomo-party-2'
    $rejected=$false
    try { Get-ClashAppDataDir } catch { $rejected=$_.Exception.Message -like 'Multiple active Mihomo clients*' }
    Assert-Status $rejected 'ambiguous clients'
}
# Simulate Verge replacing its runtime YAML during controller discovery.
$file=Join-Path ([IO.Path]::GetTempPath()) ([guid]::NewGuid().ToString('N')+'.yaml')
$replacement=$file+'.new'
try {
    [IO.File]::WriteAllLines($file,[string[]](1..42))
    [IO.File]::WriteAllText($replacement,'next-generation')
    $header=@(Read-MihomoConfigHeader $file | ForEach-Object {
        if ($_ -eq '1') { [IO.File]::Replace($replacement,$file,[NullString]::Value) }
        $_
    })
    Assert-Status ($header.Count -eq 40 -and $header[39] -eq '40') 'limit reads to the original header'
    Assert-Status ((Read-MihomoConfigHeader $file) -eq 'next-generation') 'atomic replacement allowed while reading'
} finally {
    [IO.File]::Delete($file)
    [IO.File]::Delete($replacement)
}
# Only sustained failure of a requested and protected TUN may schedule a restart.
function Test-VergeTunRequested { $fixture.savedTun }
function Invoke-ModeProtectionBroker($action) {
    if($action -ne 'status'){throw 'unexpected mutation'}
    return @{Ok=$true;Mode=$fixture.mode;Held=$false;RuleBoundary=($fixture.mode -eq 'rule');ProtectionReady=$true
        Resident=$false;ResidentActive=$false;ResidentVerified=$false;LegacySpecializedPolicy=$false;AwaitingGlobal=$false;Requested=$null}
}
$fixture.stock=$false
$fixture.tunUp=$false
$fixture.savedTun=$true
$pendingAction=@{}
foreach ($target in 'rule','global') {
    $fixture.mode=$target
    $fixture.config='{"mode":"'+$target+'","tun":{"enable":true}}'
    $workerState=@{}
    if ($target -eq 'global') { $workerState=@{Session=@{};Started=@{Effective=@{PinUpstreamIps=$true;PacketLayerLock=$true};UpstreamFingerprint='fixture'}} }
    $fixture.unknown=$true
    $unreadable=Get-ModeReadback $true
    Assert-Status (!$unreadable.TunRecoveryRequested -and $unreadable.Client.TunUnverified) "unknown adapter $target"
    $fixture.unknown=$false
    $s=Get-ModeReadback $true
    $s.CoreCompatibility='Ready'
    Assert-Status ($s.Client.TunUnverified -and $s.TunRecoveryRequested) "saved and live TUN $target"
    $state=@{}
    Assert-Status (!(Test-TunRecoveryDue $s)) "skip one failed poll $target"
    Assert-Status (!(Test-TunRecoveryDue $s)) "debounce $target"
    $state.TunFailureSince=[datetime]::UtcNow.AddSeconds(-4)
    Assert-Status (Test-TunRecoveryDue $s) "recover once $target"
    $state.TunRetryAfter=[datetime]::UtcNow.AddMinutes(-10)
    Assert-Status (!(Test-TunRecoveryDue $s)) "no repeated recovery $target"
    $s.Client.Tun='false'
    Assert-Status (!(Test-TunRecoveryDue $s) -and $state.TunFailureAttempted) "text cannot reset retry guard $target"
    $s.Client.Tun=$true
    $s.Client.TunUnverified=$false
    Assert-Status (!(Test-TunRecoveryDue $s) -and !$state.TunFailureAttempted) "valid route resets retry guard $target"
    $s.Client.Tun=$false
    $s.Client.TunUnverified=$true
    foreach($flag in 'ActivationHold','Standby','ModeTransitionHold','Exiting','CorePromptOpen','CoreRecoveryHold') {
        $state=@{TunFailureMode=$target;TunFailureSince=[datetime]::UtcNow.AddSeconds(-5)}
        $state[$flag]=$true
        Assert-Status (!(Test-TunRecoveryDue $s)) "skip $target $flag"
    }
    foreach($fault in 'held','unavailable','unpaired','saved-off','runtime-off','healthy','mode','unsigned','text-interlock','null-tun','text-unverified','missing-read-status') {
        $state=@{TunFailureMode=$target;TunFailureSince=[datetime]::UtcNow.AddSeconds(-5)}
        $fixture.savedTun=($fault -ne 'saved-off')
        $candidate=Get-ModeReadback $true
        $candidate.CoreCompatibility='Ready'
        switch($fault) {
            'held' {$candidate.Policy.Held=$true}
            'unavailable' {$candidate.Unavailable=$true}
            'unpaired' {$candidate.CoreCompatibility='Changed'}
            'runtime-off' {$candidate.Client.TunUnverified=$false}
            'healthy' {$candidate.Client.Tun=$true}
            'mode' {$candidate.Client.Mode='direct'}
            'unsigned' {$candidate.Client.Interlock=$false}
            'text-interlock' {$candidate.Client.Interlock='false'}
            'null-tun' {$candidate.Client.Tun=$null}
            'text-unverified' {$candidate.Client.TunUnverified='false'}
            'missing-read-status' {$candidate.Unavailable=$null}
        }
        Assert-Status (!(Test-TunRecoveryDue $candidate)) "inhibit $target $fault"
    }
}
"PASS $count tray status and mode readback checks"
