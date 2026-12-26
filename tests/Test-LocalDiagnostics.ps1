#Requires -Version 5.1
# Offline fixtures only. The confirmation dialog and all actions are replaced by recorders.
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$wanted = 'Test-ActiveModeReceipt','Test-TunReady','Get-ValidatedTunAdapter','Format-ProtectionDiagnosis','Format-LocalReport','Get-ProtectionDiagnosis','Get-CoreHelperFunctions',
    'New-CoreHelperRunspace','Test-TunRecoveryDue','Test-ManualTunRecovery','Request-ManualTunRecovery',
    'Request-ProtectionRelease','Start-LocalRead'
foreach ($file in 'Clash-Kill-Switch.ps1','Tray.ps1') {
    $ast = [Management.Automation.Language.Parser]::ParseFile((Join-Path $root $file),[ref]$null,[ref]$null)
    foreach ($f in $ast.EndBlock.Statements) {
        if ($f -is [Management.Automation.Language.FunctionDefinitionAst] -and $f.Name -in $wanted) {
            . ([scriptblock]::Create($f.Extent.Text.Replace('$PSScriptRoot','$root')))
        }
    }
}
$passed=0
function Check([bool]$ok, [string]$message) {
    if (!$ok) { throw "Local diagnosis failed - $message" }
    $script:passed++
}
function T($zh,$en) { $en }
function Format-TrayUpstream { throw 'no external probes' }
function Show-ActionStage($text) { $script:note=$text }
function Confirm-ProtectionChange($msg,$title) {
    $script:prompt=$msg
    $script:asked++
    if ($script:changed) { $modeRead.Generation++ }
    if ($script:replaced) { $state.Session=@{} }
    if ($script:rebound) { $workerState.Session=$state.Session=@{} }
    return $script:confirm
}
function Queue-UiAction($kind,$caption,$expectedOriginal,$ConfirmedRecovery) {
    $script:queued += "$kind/$expectedOriginal/$($ConfirmedRecovery.Selection)"
    $script:receipt=$ConfirmedRecovery
}
function Reset-Fixture([string]$mode) {
    $script:state=@{ModeProtection=@{Mode=$mode}}
    $script:workerState=@{}
    if ($mode -eq 'global') {
        $state.Session=@{}
        $workerState.Session=$state.Session
        $workerState.Started=@{Effective=@{PinUpstreamIps=$true;PacketLayerLock=$true};UpstreamFingerprint='never print me'}
    }
    $script:policy=@{Mode=$mode;Ok=$true;Resident=$false;ProtectionReady=$true;Held=$false;RuleBoundary=($mode -eq 'rule');LegacySpecializedPolicy=$false
        Requested=$null;AwaitingGlobal=$false;ResidentVerified=$false;ResidentActive=$false}
    $state.ModeProtection=$policy.Clone()
    $script:client=@{Mode=$mode;Tun=$false;TunUnverified=$true;Interlock=$true}
    $script:reading=@{CoreHash='B'*64;Selection='A'*64;Snapshot=@{Policy=$policy;Client=$client;Unavailable=$false;CoreCompatibility='Ready';TunRecoveryRequested=$true}}
    $script:modeRead=@{Generation=11}
    $script:localRead=@{Generation=11;Kind='Repair'}
    $script:pendingAction=@{}
    $script:managedModeInstalled=$true
    $script:confirm=$false
    $script:changed=$script:replaced=$script:rebound=$false
    $script:asked=0
    $script:queued=@()
}

foreach ($lang in $true,$false) {
    Reset-Fixture 'global'
    $app=@{PolicyEnabled=$true;Inconsistent=$false;RulesActive=$true;StrictExit=$true;StrictState='Ready';ProxyPathVerified=$true
        Hosting='Persistent';RulesState='Active';ExitVerificationScope='ObserverRequestOnly';StrictIsolated=$false
        StrictSuccesses=2;LaunchPathVerified=$true;ProxyListenerVerified=$true
        Dns='SYSTEM_DNS_RESTRICTED: PRIVATE';SystemDnsRouteVerified=$true;DnsListenerVerified=$true;LastError='PRIVATE'}
    $client.Tun=$true
    $client.TunUnverified=$false
    $ok = Format-ProtectionDiagnosis $lang $policy $client $app $true 'Recorded' $false
    $text = Format-LocalReport $ok $lang
    Check ($text -notmatch 'PRIVATE' -and $text -match '核验站|observer request only' -and $text -match '公网未测|Public path untested') 'strict scope and local IPv6'
    $fixed = Format-ProtectionDiagnosis $lang $policy $client $app $true 'NoAlert' $false $true
    $drift = Format-ProtectionDiagnosis $lang $policy $client $app $true 'Review' $false $false
    Check ($fixed.Browser -ne $drift.Browser -and $fixed.Upstream -ne $drift.Upstream -and $fixed.Upstream -ne $ok.Upstream) 'three upstream outcomes and privacy drift'
    $untrusted = Format-ProtectionDiagnosis $lang $policy $client $app $true 'Recorded' $false 'CoreUnverified'
    Check ($untrusted.Upstream -match '权限|permissions' -and $untrusted.Upstream -ne $drift.Upstream) 'unverified pipe distinct from selector failure'
    foreach ($fault in 'Resident','ResidentActive','RuleBoundary','AwaitingGlobal','LegacySpecializedPolicy','Requested') {
        $conflict=$policy.Clone()
        $conflict[$fault]=if ($fault -eq 'Requested') { $false } else { $true }
        $unknown=Format-ProtectionDiagnosis $lang $conflict $client $app $true 'NoAlert' $false $true
        Check ($unknown.Machine -ne $ok.Machine -and $unknown.Upstream -ne $fixed.Upstream) "machine conflict $fault"
    }
    foreach ($fault in 'StrictSuccesses','StrictIsolated','LaunchPathVerified','ProxyListenerVerified','ExitVerificationScope','Hosting','RulesState') {
        $conflict=$app.Clone()
        $conflict[$fault]=switch($fault) {
            'StrictSuccesses' { '2' }
            'StrictIsolated' { $true }
            'Hosting' { 'Session' }
            default { $false }
        }
        $unknown=Format-ProtectionDiagnosis $lang $policy $client $conflict $true 'NoAlert' $false
        Check ($unknown.Application -ne $ok.Application) "app conflict $fault"
    }
    $incomplete=$policy.Clone()
    $incomplete.Remove('Requested')
    Check (!(Test-ActiveModeReceipt $incomplete $policy.Mode)) 'missing transition flag'
    $asJson=$policy|ConvertTo-Json -Compress|ConvertFrom-Json
    Check (Test-ActiveModeReceipt $asJson 'global') 'real JSON receipt'
    $client.Mode='PRIVATE'
    $policy.Mode='PRIVATE'
    $app.Hosting='Session'
    $app.StrictState='PRIVATE'
    $app.Dns='PRIVATE'
    $bad = Format-ProtectionDiagnosis $lang $policy $client $app $null 'PRIVATE' $true
    $text = Format-LocalReport $bad $lang
    Check ($text -notmatch 'PRIVATE' -and $text -match '暂停敏感|Pause sensitive') 'untrusted fields and combined faults'
    Check ($bad.Core -ne $ok.Core -and $bad.Machine -ne $ok.Machine -and $bad.Application -ne $ok.Application -and $bad.Dns -ne $ok.Dns) 'separate failures'
    $unknown = Format-ProtectionDiagnosis $lang $null $null $null $null 'Unknown' $false
    Check ($unknown.Machine -match '未知|unknown' -and $unknown.Application -match '未知|unknown') 'missing readings never report ready'
    $policy.Mode='rule'
    $policy.RuleBoundary=$true
    $policy.ProtectionReady='false'
    $app.StrictState='Isolated'
    $app.StrictIsolated='false'
    $bad = Format-ProtectionDiagnosis $lang $policy $client $app 'true' 'Pending' $true
    Check ($bad.Machine -notmatch 'DIRECT' -and $bad.Application -notmatch '已隔离|policy isolated' -and $bad.IPv6 -match '未知|unknown') 'wrongly typed flags'
    $policy.ProtectionReady=$true
    $client.Mode='rule'
    $app.StrictIsolated=$true
    $app.ProxyPathVerified=$app.LaunchPathVerified=$false
    $app.StrictSuccesses=0
    $app.Dns='NOT_PROTECTED: PRIVATE'
    $rule = Format-ProtectionDiagnosis $lang $policy $client $app $false 'Absent' $true
    Check ($rule.Machine -match 'DIRECT' -and $rule.Application -match '已隔离|policy isolated' -and $rule.Dns -match '未启用|off') 'rule, isolation and separate DNS'
}
foreach ($mode in 'global','rule') {
    foreach ($bad in 'stale','busy','offline','held','secondFault','userOff','ambiguous','lostOwner','mismatch','pending','changed','untrusted','healthy','coreHash','cachedResident','staleHold','stringResident','pendingFalse','awaiting') {
        Reset-Fixture $mode
        switch ($bad) {
            'stale' { $modeRead.Generation++ }
            'busy' { $pendingAction.Pipeline=$true }
            'offline' { $reading.Snapshot.Unavailable=$true }
            'held' { $policy.Held=$true }
            'secondFault' { $policy.ProtectionReady=$false; $reading.Snapshot.CoreCompatibility='Changed' }
            'userOff' { $reading.Snapshot.TunRecoveryRequested=$false }
            'ambiguous' { $client.Interlock='true' }
            'lostOwner' { $policy.RuleBoundary=$false; $workerState.Session=$null }
            'mismatch' { $client.Mode='direct' }
            'pending' { $policy.Requested='global' }
            'changed' { $reading.Selection='' }
            'coreHash' { $reading.CoreHash=$null }
            'cachedResident' { $state.ModeProtection.Resident=$state.ModeProtection.ResidentActive=$state.ModeProtection.ResidentVerified=$true }
            'staleHold' { $state.ModeProtection.Held=$true }
            'stringResident' { $policy.ResidentActive='false' }
            'pendingFalse' { $policy.Requested=$false }
            'awaiting' { $policy.AwaitingGlobal=$true }
            'untrusted' { $policy.LegacySpecializedPolicy=$true }
            'healthy' { $client.Tun=$true; $client.TunUnverified=$false }
        }
        $confirm=$true
        Request-ManualTunRecovery $reading
        Check (!$asked -and !$queued.Count) "refuse $mode $bad"
    }
    Reset-Fixture $mode
    Request-ManualTunRecovery $reading
    Check ($asked -eq 1 -and !$queued.Count -and $state.TunFailureAttempted) 'cancel without an automatic retry'
    Reset-Fixture $mode
    $changed=$confirm=$true
    Request-ManualTunRecovery $reading
    Check ($asked -eq 1 -and !$queued.Count) 'stale confirmation'
    Reset-Fixture $mode
    $replaced=$confirm=$true
    Request-ManualTunRecovery $reading
    Check ($asked -eq 1 -and !$queued.Count) 'changed session while confirming TUN recovery'
    Reset-Fixture $mode
    $rebound=$confirm=$true
    Request-ManualTunRecovery $reading
    Check ($asked -eq 1 -and !$queued.Count) 'rebound session while confirming TUN recovery'
    Reset-Fixture $mode
    $confirm=$true
    Request-ManualTunRecovery $reading
    $pendingAction.Pipeline=$true
    Request-ManualTunRecovery $reading
    Check ($queued.Count -eq 1 -and $queued[0] -ceq "RecoverTun/$mode/$($reading.Selection)") 'only recover once, no disable'
    Check ($receipt.CoreHash -ceq $reading.CoreHash -and $receipt.Resident -is [bool] -and !$receipt.Resident) 'bind the core and resident receipt'
    Reset-Fixture $mode
    Request-ProtectionRelease $mode
    Check ($asked -eq 1 -and $prompt -match 'real IP' -and !$queued.Count) 'explicit release risk, cancelled'
    $confirm=$true
    Request-ProtectionRelease $mode
    Check ($queued.Count -eq 1 -and $queued[0] -ceq "DisableManagedProtection/$mode/") 'explicit release only'
    Reset-Fixture $mode
    $changed=$confirm=$true
    Request-ProtectionRelease $mode
    Check (!$queued.Count) 'changed during release confirmation'
}
Reset-Fixture 'off'
$state.Session=@{}
$confirm=$true
$state.ModeUnavailable=$true
Request-ProtectionRelease session
Check (!$queued.Count) 'do not release a standalone session with unknown managed ownership'
$state.ModeUnavailable=$false
$replaced=$true
Request-ProtectionRelease session
Check (!$queued.Count) 'session changed during confirmation'
Reset-Fixture 'off'
$state.Session=@{}
Request-ProtectionRelease session
Check (!$queued.Count) 'cancel session release'
$confirm=$true
Request-ProtectionRelease session
Check ($queued.Count -eq 1 -and $queued[0] -ceq 'Disable/off/') 'session only'
$queued=@()
$managedModeInstalled=$false
$state.ModeProtection=$null
Request-ProtectionRelease session
Check ($queued.Count -eq 1 -and $queued[0] -ceq 'Disable//') 'standalone without a service'

# Paired /1 routes must belong to the same address family on one adapter.
$TunAlias='Meta'
function Get-NetAdapter {
    if ($script:readFault -eq 'denied') { throw 'access denied' }
    if ($script:readFault -eq 'absent') { return }
    $dev=[pscustomobject]@{Name='Meta';Status='Up';InterfaceDescription='Meta';ifIndex=7}
    if ($script:readFault -eq 'multiple') { $dev }
    if ($script:readFault -eq 'disabled') { $dev.Status='Disabled' }
    if ($script:readFault -eq 'disconnected') { $dev.Status='Disconnected' }
    $dev
}
function Get-NetRoute {
    if ($script:readFault -eq 'routes') { throw 'routes inaccessible' }
    foreach ($prefix in $script:routes) {
        [pscustomobject]@{AddressFamily=$(if ($prefix.Contains(':')) { 'IPv6' } else { 'IPv4' });DestinationPrefix=$prefix}
    }
}
foreach ($case in '0.0.0.0/1','::/1','0.0.0.0/1,8000::/1','0.0.0.0/0','::/0','0.0.0.0/1,128.0.0.0/1','::/1,8000::/1') {
    $script:routes=$case.Split(',')
    $verified=$false
    try { $verified=(Get-ValidatedTunAdapter).ifIndex -eq 7 } catch {}
    Check ($verified -eq ($case -match '/0$|,128|^::/1,8000')) "TUN route pair $case"
}

foreach ($script:readFault in 'denied','multiple','disabled','routes','absent','disconnected','ok') {
    $decision=$null
    try { $decision=Test-TunReady -RequireReading } catch {}
    if ($readFault -in 'absent','disconnected') { Check ($decision -is [bool] -and !$decision) "repair allowed $readFault" }
    elseif ($readFault -eq 'ok') { Check ($decision -is [bool] -and $decision) 'paired route ready' }
    else { Check ($null -eq $decision) "no restart for $readFault" }
}

# Use the real tray runspace loader. Replace every external read with controlled fixtures.
$coreScriptPath=Join-Path $root 'Clash-Kill-Switch.ps1'
$SettingsPath=Join-Path $root 'settings.json'
$IsZh=$false
$TunAlias='Meta'
$ClashExe=$CageExe=$MihomoConfig=$null
$ExplicitClashExe=$ExplicitCageExe=$false
$run=New-CoreHelperRunspace $false
$pipe=[PowerShell]::Create()
try {
    $pipe.Runspace=$run
    [void]$pipe.AddScript({
        function Test-ProtectedExecutablePath { $false }
        function Get-ClientModeSnapshot { throw 'PRIVATE-client' }
        function Get-ValidatedTunAdapter { throw 'unexpected route read' }
        function Test-Path { $false }
        Format-LocalReport (Get-ProtectionDiagnosis $IsZh $true) $IsZh
    }.ToString(),$true)
    $answer=$pipe.Invoke()
    Check (!$pipe.Streams.Error.Count -and $answer.Count -eq 1 -and $answer[0] -match 'Tray app session' -and $answer[0] -notmatch 'PRIVATE') 'runspace and no-network fallback'
} finally { $pipe.Dispose(); $run.Dispose() }
"PASS $passed offline diagnosis and recovery checks"
