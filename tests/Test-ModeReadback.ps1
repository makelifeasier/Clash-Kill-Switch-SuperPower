#Requires -Version 5.1
# Local fixtures only. No host WFP sessions, controller requests or mode changes.
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
foreach($path in 'Clash-Kill-Switch.ps1','Tray.ps1'){
    $ast=[Management.Automation.Language.Parser]::ParseFile((Join-Path $root $path),[ref]$null,[ref]$null)
    foreach($def in $ast.EndBlock.Statements){
        if($def -is [Management.Automation.Language.FunctionDefinitionAst] -and $def.Name -in
            'Read-MihomoConfigHeader','Get-ClientModeSnapshot','Get-ModeReadback','Get-ClientModeText','Get-RuleDisplay','Sync-GlobalSession','Get-CompletedTrayAction','Close-IdleTrayWorker','Get-TrayWorker','Start-TrayWorkerWarmup','Complete-TrayWorkerWarmup'){
            . ([scriptblock]::Create($def.Extent.Text))
        }
    }
}
$count=0
function Assert-Status([bool]$condition,[string]$name){if(!$condition){throw "Failed: $name"}; $script:count++}
function T($zh,$en){return $en}
function Format-TrayUpstream($s){return $s}
$fixture=@{config='{"mode":"Rule","tun":{"enable":true}}';stock=$true;service='ready'}
function Get-MihomoClientContext { @{Pipe='test'} }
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
$fixture.config='{"mode":"Rule","tun":{"enable":true}}'
$s=Get-ModeReadback $true
Assert-Status ((Get-RuleDisplay $s.Policy $s.Client).Level -eq 'ready') 'verified Rule requires both sources'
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
"PASS $count tray status and mode readback checks"
