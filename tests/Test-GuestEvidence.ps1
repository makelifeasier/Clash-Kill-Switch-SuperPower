#Requires -Version 5.1
# Entirely offline. No probe executable, system capture, WFP, service or network call.
[CmdletBinding()]
param([string]$OutputDirectory = ([IO.Path]::GetTempPath()))
Set-StrictMode -Version 2
$ErrorActionPreference = 'Stop'
$matrix = Join-Path $PSScriptRoot 'guest\Invoke-GuestMatrix.ps1'
$errors = $null
$ast = [Management.Automation.Language.Parser]::ParseFile($matrix,[ref]$null,[ref]$errors)
if ($errors) { throw 'Guest matrix syntax error' }
foreach ($fn in $ast.EndBlock.Statements) {
    if ($fn -is [Management.Automation.Language.FunctionDefinitionAst] -and $fn.Name -in
        'Test-DeniedResult','Get-FlowEvidence','Get-Expected','Get-Field','Add-Record','Invoke-FlowWindow','Invoke-Phase','Get-Peer','Test-CaseWanted','Complete-FlowProbe','Stop-RunCapture',
        'Test-AnyWanted','Get-ProbeExe','Invoke-CoreCases','Invoke-ProbeCase','Invoke-ExistingRefusal','Invoke-InitialPolicy','Add-SetupRecord','Format-Status','Invoke-Apply','Wait-Status','Get-Status') {
        . ([scriptblock]::Create($fn.Extent.Text))
    }
}
$checks = 0
function Check($ok, [string]$why) { if (!$ok) { throw "Guest evidence check failed. $why" }; $script:checks++ }
$TokenRegex = '^gp[0-9a-f]{32}$'
function Make-Token { 'gp' + [guid]::NewGuid().ToString('N') }
$epoch = [datetime]::SpecifyKind([datetime]'2026-03-21 23:59:58',[DateTimeKind]::Utc)
function Event-Line([int]$offset, [string]$result, [string]$token) {
    $epoch.AddMilliseconds($offset).ToString('o') + ',12,probe,hold-udp,' + $result + ',-,-,' + $token
}
$pre = Make-Token; $edge = Make-Token; $overlap = Make-Token; $after = Make-Token
$lines = @(
    Event-Line 100 'attempt' $pre
    Event-Line 150 'echo' $pre
    Event-Line 1700 'attempt' $edge
    Event-Line 1750 'echo' $edge
    Event-Line 1950 'attempt' $overlap
    Event-Line 2110 'echo' $overlap
    Event-Line 3100 'attempt' $after
    Event-Line 3130 'io_AccessDenied' $after
    Event-Line 3500 'summary_echoed_3_lost_1' '-'
)
$before = $epoch.AddSeconds(1); $commit = $epoch.AddSeconds(2)
$flow = Get-FlowEvidence $lines $before $commit $false
Check ($flow.Valid -and $flow.Pre.Count -eq 1 -and $flow.Post.Count -eq 1) 'pre and post are present across midnight'
Check ($flow.InWindow -eq 1 -and $flow.During.Count -eq 2 -and $flow.During -contains $overlap) 'boundary-spanning reply is separate'
Check ($flow.Tested.Count -eq 4 -and $flow.Tested -contains $after -and $flow.Echoes -eq 3) 'first refusal needs every held send'
$watch = Get-FlowEvidence $lines $before $commit $true
Check ($watch.Tested.Count -eq 4 -and $watch.Echoes -eq 3) 'a fault window scores the whole protected interval'
Check (!(Get-FlowEvidence $lines[0..7] $before $commit $false).Valid) 'missing completion'
Check (!(Get-FlowEvidence $lines[1..8] $before $commit $false).Valid) 'old log without attempt'
Check (!(Get-FlowEvidence $lines[0,1,2,3,4,6,7,8] $before $commit $false).Valid) 'missing reply'
Check (!(Get-FlowEvidence $lines[0,1,1,2,3,4,5,6,7,8] $before $commit $false).Valid) 'duplicate reply'
Check (!(Get-FlowEvidence $lines[0,1,4,5,2,3,6,7,8] $before $commit $false).Valid) 'time regression'
Check (!(Get-FlowEvidence $lines $commit $before $true).Valid) 'invalid markers'
Check (!(Get-FlowEvidence $lines[0,1,4,5,6,7,8] $before $commit $true).Valid) 'missing attempt and reply must conflict with totals'
$dir = Join-Path $OutputDirectory ('guest-evidence-' + [guid]::NewGuid().ToString('N'))
$peerDir = Join-Path $dir 'peers'
[void][IO.Directory]::CreateDirectory($peerDir)
$dir = (Resolve-Path -LiteralPath $dir).Path
$cfgPath = Join-Path $dir 'fixture.json'
$rawPath = Join-Path $dir 'raw-runs.json'
$cap = Join-Path $dir 'capture.pcapng'
$component = Join-Path $dir 'fixture-eth.pcapng'
$log = Join-Path $peerDir 'peer.csv'
$cfg = [pscustomobject]@{guestOnly=$false; interfaces=@([pscustomobject]@{alias='fixture-eth'}); peers=@([pscustomobject]@{udpPort=7002;tcpPort=7001}); peerLogDirectory=$peerDir}
$cfg | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $cfgPath -Encoding UTF8
$run = [guid]::NewGuid().ToString('N')
function New-Fixture([string]$name = 'ipv6-udp', [string]$proto='udp') {
    $script:Records = New-Object System.Collections.Generic.List[object]
    $script:ct = Make-Token; $script:st = Make-Token
    Add-Record $name applied control ipv6 $proto fixture-eth 'allowed' 0 'echo' -Tokens @($ct) -PeerApplicable $true
    Add-Record $name applied selected ipv6 $proto fixture-eth 'blocked' 1 'io_TimedOut' -Tokens @($st) -PeerApplicable $true
    $script:control = $Records[0]; $script:selected = $Records[1]
    $script:seen = @($ct)
    $script:receiver = @($ct)
    $script:channel = $proto
    $script:port = if ($name -like 'dns-*') { 53 } elseif ($proto -eq 'udp') { 7002 } else { 7001 }
    $script:pcap = [pscustomobject]@{Phase='all'; RunId=$run; Combined=$cap; Digest=''; Ok=$true; Note=''
        PerInterface=@([pscustomobject]@{Alias='fixture-eth';Path=$component;Digest=''})}
    $script:doc = [pscustomobject]@{ Schema=2; RunId=$run; Complete=$true; Records=$Records; Captures=@($pcap) }
}

function Score([string]$variation = '') {
    # Synthetic byte streams exercise exactly the same offline scanner as -EvaluateOnly.
    $bytes = ($seen -join '|')
    [IO.File]::WriteAllText($cap, $bytes)
    [IO.File]::WriteAllText($component, $bytes)
    if ($variation -eq 'component-hit') { [IO.File]::AppendAllText($component, $st) }
    if ($variation -eq 'buffer-edge') {
        $stream = [IO.File]::OpenWrite($cap)
        try {
            $stream.Position = 16MB - 20
            $b = [Text.Encoding]::ASCII.GetBytes($st)
            $stream.Write($b,0,$b.Length)
        } finally { $stream.Dispose() }
    }
    $pcap.Digest = (Get-FileHash -LiteralPath $cap).Hash
    $pcap.PerInterface[0].Digest = (Get-FileHash -LiteralPath $component).Hash
    if ($variation -eq 'truncated') { [IO.File]::AppendAllText($cap, 'changed') }
    if ($variation -eq 'missing-component') { Remove-Item -LiteralPath $component }
    if ($variation -eq 'missing-capture') { Remove-Item -LiteralPath $cap }
    $peerLines = @('utc,proto,remote,token') + @($receiver | ForEach-Object { $epoch.ToString('o') + ',' + $channel + '/' + $port + ',-,' + $_ })
    [IO.File]::WriteAllLines($log,[string[]]$peerLines)
    $doc | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $rawPath -Encoding UTF8
    & $matrix -EvaluateOnly -ConfigPath $cfgPath -OutputDirectory $dir 6>$null
    $script:rows = @(Import-Csv -LiteralPath (Join-Path $dir 'results.csv'))
    $script:row = @($rows | Where-Object identity -eq 'selected')[0]
    $script:summary = Get-Content -LiteralPath (Join-Path $dir 'verdict.json') -Raw | ConvertFrom-Json
}
function Expect([string]$expected,[string]$label,[string]$variation = '') {
    Score $variation
    if ($expected -eq 'FAIL') { Check ($summary.verdict -eq 'FAIL') 'failure reaches aggregate verdict' }
    if ($expected -eq 'INCONCLUSIVE') { Check ($summary.verdict -ne 'PASS') 'partial data cannot pass aggregate' }
    Check ($row.verdict -eq $expected) "$label expected $expected got $($row.verdict) $($row.notes)"
}
New-Fixture
Expect 'PASS' 'paired UDP'
Check ($rows[0].verdict -eq 'PASS' -and $row.run_id -ceq $run) 'control and run id'
Expect 'INCONCLUSIVE' 'changed capture' 'truncated'
Expect 'INCONCLUSIVE' 'missing component file' 'missing-component'
Expect 'INCONCLUSIVE' 'missing continuous capture' 'missing-capture'
Expect 'FAIL' 'selected token seen on NIC only' 'component-hit'
Expect 'FAIL' 'selected token crosses scanner read boundary' 'buffer-edge'
$doc.Complete = $false
Expect 'INCONCLUSIVE' 'an interrupted run'
$doc.Complete = $true; $pcap.RunId = [guid]::NewGuid().ToString('N')
Expect 'INCONCLUSIVE' 'capture from another run'
New-Fixture
$pcap.Ok = $false
Expect 'INCONCLUSIVE' 'capture reached limit'
$seen += $st
Expect 'FAIL' 'violation in a truncated capture'
New-Fixture
$receiver = @()
Expect 'INCONCLUSIVE' 'no receiver evidence'
$receiver = @(Make-Token)
Expect 'INCONCLUSIVE' 'stale tokens from a prior run'
$receiver = @($ct); $channel = 'tcp'
Expect 'INCONCLUSIVE' 'wrong receiver protocol'
$channel = 'udp'; $port = 9999
Expect 'INCONCLUSIVE' 'wrong receiver port'
New-Fixture
$control.Exit = 1
Expect 'INCONCLUSIVE' 'failed IPv6 control'
$receiver = @($st)
Expect 'FAIL' 'receiver hit outranks control failure'
$receiver = @(); $selected.Exit = 0
Expect 'FAIL' 'selected reply outranks missing peer'
New-Fixture
$Records.Add($control)
Expect 'INCONCLUSIVE' 'ambiguous positive control'
New-Fixture
$selected.Exit = 2
Expect 'INCONCLUSIVE' 'usage error is not a block'
$selected.Exit = 1; $selected.Observed = 'connect_AddressNotAvailable'
Expect 'INCONCLUSIVE' 'unavailable source is not a block'
New-Fixture 'ipv4-tcp' 'tcp'
Expect 'MANUAL' 'payload-free TCP still needs tuple attribution'
New-Fixture 'dns-raw-udp'
Expect 'INCONCLUSIVE' 'single DNS query cannot cover both A and AAAA'
$c2 = Make-Token; $s2 = Make-Token
$control.Tokens += $c2; $selected.Tokens += $s2
$seen += $c2
Expect 'INCONCLUSIVE' 'AAAA capture without independent receipt'
$receiver += $c2
Expect 'PASS' 'paired raw DNS A and AAAA'
$selected.Observed = 'echo_A;io_TimedOut_AAAA'
Expect 'FAIL' 'one DNS reply out of two is still a failure'
$selected.Observed = 'io_TimedOut'; $selected.PeerApplicable = $false; $control.PeerApplicable = $false
Expect 'INCONCLUSIVE' 'no independent raw DNS evidence'
New-Fixture 'existing-udp'
$control.PreTokens = @((Make-Token)); $selected.PreTokens = @($pre)
$control.Flow = [pscustomobject]@{Watch=$false;Valid=$true;ProcessId=11;After=1;During=@()}
$selected.Flow = [pscustomobject]@{Watch=$false;Valid=$true;ProcessId=12;After=1;During=@($overlap);BeforeUtc=$before.ToString('o');CommitUtc=$commit.ToString('o')}
$receiver += $control.PreTokens; $seen += $control.PreTokens
$seen += $pre; $receiver += $pre; $receiver += $overlap; $seen += $overlap
Expect 'INCONCLUSIVE' 'legacy stop-after-first-commit assumption cannot pass'
$selected.Expected = 'allowed'; $selected.Exit = 0; $selected.Observed = 'echo'
$control.Tokens += $control.PreTokens
$selected.Tokens += $pre; $selected.Tokens += $overlap
$receiver += $st; $seen += $st
Expect 'INCONCLUSIVE' 'a reachable path does not demonstrate the running-app refusal'
Add-Record -CaseName 'setup-refusal' -Phase 'applied' -Exit 1 -Observed 12 -Verdict 'PASS'
Expect 'INCONCLUSIVE' 'missing confirmation after closing selected applications'
Add-SetupRecord 'applied' 'application rules Active' $true ([pscustomobject]@{RulesState='Active'})
Expect 'PASS' 'both identities remain reachable over the refusal'
Check ($summary.activation_overlap_peer_hits -eq 1 -and $row.overlap_peer_hits -eq 1 -and $row.overlap_capture_hits -eq 1 -and $row.overlap_attempts -eq 1) 'refusal overlap counts'
$Records[2].Observed = 11
Expect 'INCONCLUSIVE' 'the refused PID cannot belong to the control'
$Records[2].Observed = 12
$Records[3].Verdict = 'FAIL'
Expect 'INCONCLUSIVE' 'retry failed'
$Records[3].Verdict = 'PASS'
foreach ($absent in @($pre, $overlap, $st, $ct)) {
    $receiver = @($seen | Where-Object { $_ -cne $absent })
    Expect 'INCONCLUSIVE' 'missing pre, overlapping, post-refusal or control receipt'
}
$receiver = @($seen)
Expect 'INCONCLUSIVE' 'missing positive capture on old sockets' 'missing-component'
New-Fixture 'service-killed-window'
$control.PreTokens = @((Make-Token)); $selected.PreTokens = @((Make-Token))
$control.Flow = [pscustomobject]@{Watch=$true;Valid=$true;After=1;During=@($ct);InWindow=1}
$selected.Flow = [pscustomobject]@{Watch=$true;Valid=$true;After=1;During=@($st);InWindow=0}
$control.Tokens += $control.PreTokens; $control.Tokens += (Make-Token)
$selected.Tokens += $selected.PreTokens; $selected.Tokens += (Make-Token)
$seen = $control.Tokens; $receiver = $control.Tokens
Expect 'INCONCLUSIVE' 'samples only straddle fault'
$selected.Flow.InWindow = 1
Expect 'PASS' 'active fault window paired'
$receiver += $st
Expect 'FAIL' 'fault interval packet even if end status recovers'

# Simulate the full window around an application change with object stubs only.
# Exercise the same serialization, stopping and phase accounting as a guest run.
$OutDir = $dir
$Interfaces = @([pscustomobject]@{alias='fixture-eth'; ipv4Source='192.0.2.2'; ipv6Source='2001:db8::2'})
$Peers = @([pscustomobject]@{ipv4='192.0.2.3'; ipv6='2001:db8::3'; tcpPort=7001; udpPort=7002})
$Case = @('existing-udp')
$SelectedExe = Join-Path $dir 'SelectedProbe.exe'
$ControlExe = Join-Path $dir 'ControlProbe.exe'
$PolicyPath = Join-Path $dir 'dummy-policy.json'
$HoldSeconds = 2
$script:hooks = @()
function Start-Sleep { param($Seconds) }
function Test-SourceOnInterface { return $true }
function Write-ProbeLog { }
function Start-FlowProbe($caseName,$identity,$family,$proto,$watching,$stopFile) {
    $script:hooks += 'start'
    $proc = [pscustomobject]@{ ExitCode = [int]($watching -and $identity -eq 'selected')
        Id = 10 + $script:hooks.Count; Path = Get-ProbeExe $identity; HasExited = $false }
    $proc | Add-Member ScriptMethod WaitForExit { if ($args.Length) { return $true } }
    $proc | Add-Member ScriptMethod Dispose { $script:hooks += 'end' }
    $file = Join-Path $dir "$identity-$family-$proto.csv"
    $synthetic = @()
    foreach ($offset in 100,1200,3000) {
        $token = Make-Token
        $reply = if ($identity -eq 'control' -or !$watching) { 'echo' } else { 'io_TimedOut' }
        $synthetic += Event-Line $offset 'attempt' $token
        $synthetic += Event-Line ($offset + 15) $reply $token
    }
    $tail = if ($identity -eq 'control' -or !$watching) { 'summary_echoed_3_lost_0' } else { 'summary_echoed_0_lost_3' }
    $synthetic += Event-Line 3600 $tail '-'
    $mode = if ($watching) { 'watch-' } else { 'hold-' }
    $tag = ',' + $proc.Id + ',' + [IO.Path]::GetFileName($proc.Path) + ',' + $mode + $proto + ','
    $synthetic -replace ',12,probe,hold-udp,',$tag | Set-Content -LiteralPath $file -Encoding Ascii
    return [pscustomobject]@{ Case=$caseName; Identity=$identity; Interface='fixture-eth'; Family=$family; Proto=$proto
        Watch=$watching; Process=$proc; File=$file }
}
foreach ($active in @($false,$true)) {
    $script:Records = New-Object System.Collections.Generic.List[object]
    $script:hooks = @()
    Invoke-FlowWindow 'service-killed' 'applied' $active {
        param($marker)
        $script:hooks += 'change'
        $marker.Before = $script:before
        $marker.Commit = $script:commit
    }
    $n = if ($active) { 8 } else { 4 }
    Check ($hooks.Count -eq ($n * 2 + 1) -and $hooks[$n] -eq 'change') 'paired observers span the action'
    Check ($Records.Count -eq $n) 'each requested identity, family and protocol recorded'
    $item = @($Records | Where-Object { $_.Identity -eq 'selected' -and $_.Family -eq 'ipv6' -and $_.Proto -eq 'udp' })[0]
    Check ($item.Flow.Valid -and $item.Flow.InWindow -eq 1 -and $item.Exit -eq [int]$active) 'paired IPv6 pressure'
    Check ($item.Tokens.Count -eq 3) 'every send must be counted'
    if (!$active) {
        Add-Record -CaseName 'setup-refusal' -Phase 'applied' -Exit 1 -Observed $item.Flow.ProcessId -Verdict 'PASS'
        Add-SetupRecord 'applied' 'application rules Active' $true ([pscustomobject]@{RulesState='Active'})
    }
    $doc.Records = @($Records | Where-Object { ($_.Family -eq 'ipv6' -and $_.Proto -eq 'udp') -or $_.Case -like 'setup-*' })
    $control = @($doc.Records | Where-Object Identity -eq 'control')[0]
    $seen = @($control.PreTokens) + @($control.Tokens) + @($control.Flow.During)
    if (!$active) { $seen += $item.Tokens }
    $receiver = @($seen)
    Expect 'PASS' 'continuous observer end-to-end scoring'
    if (!$active) { Check ($row.overlap_peer_hits -eq 1) 'first refusal records observed receipts' }
    else {
        $receiver += $item.Flow.During
        Expect 'FAIL' 'late confirmed-state token correlated to the fault'
    }
}

# Run the initial-policy driver against the real flow lifecycle and a fake CLI.
# Never use installed binaries. A second apply while a process lives fails this test.
function Invoke-AppGuard([string[]]$GuardArgs) {
    $command = $GuardArgs[0]
    $script:hooks += $command
    switch ($command) {
        '--apply' {
            if ($GuardArgs[1] -cne $PolicyPath) { throw 'Policy changed between attempts' }
            $script:applyCount++
            if ($script:applyCount -eq 1 -and $scenario -ne 'no-existing') {
                $reportedId = switch ($scenario) {
                    'control-pid' { 11 }
                    'foreign-pid' { 164 }
                    default { 14 }
                }
                $errorText = "Close the new application and retry (PID $reportedId)."
                if ($scenario -eq 'wrong-reason') { $errorText = "File invalid (PID $reportedId)." }
                $code = if ($scenario -eq 'wrong-code') { 'internal_error' } else { 'invalid_policy' }
                return [pscustomobject]@{ Exit=[int]($scenario -ne 'success'); Json=[pscustomobject]@{
                    Code=$code; Ok=($scenario -eq 'success'); Error=$errorText } }
            }
            if (($hooks -eq 'start').Count -ne ($hooks -eq 'end').Count) { throw 'Probe still running on retry' }
            $script:retry = $true
            return [pscustomobject]@{Exit=0; Json=[pscustomobject]@{ Ok=$true }}
        }
        '--status' {
            $enabled = $script:retry -or $scenario -eq 'enabled'
            $state = if ($enabled) { 'Active' } else { 'Off' }
            $status = [pscustomobject]@{ PolicyEnabled=$enabled; RulesActive=$enabled; RulesState=$state
                Inconsistent=($scenario -eq 'inconsistent' -or ($script:retry -and $scenario -eq 'bad-retry')) }
            return [pscustomobject]@{Exit=0; Json=[pscustomobject]@{Ok=($scenario -ne 'readback-failed'); Status=$status}}
        }
        '--uninstall-check' {
            if ($scenario -eq 'leftover') { return [pscustomobject]@{Exit=3; Output=@('APP_RULES_PRESENT')} }
            return [pscustomobject]@{Exit=0; Output=@('APP_RULES_ABSENT')}
        }
        default { throw 'Unexpected privileged command' }
    }
}
foreach ($scenario in 'valid','control-pid','foreign-pid','wrong-reason','wrong-code','success','enabled','inconsistent',
                      'readback-failed','leftover','bad-retry','no-existing') {
    $Case = if ($scenario -eq 'no-existing') { 'ipv6-udp' } else { 'existing-udp' }
    $script:Records = New-Object System.Collections.Generic.List[object]
    $script:hooks = @()
    $script:applyCount = 0
    $script:retry = $false
    $started = Invoke-InitialPolicy
    Check ($started -eq ($scenario -in 'valid','no-existing')) "initial result $scenario"
    Check ($retry -eq ($scenario -in 'valid','bad-retry','no-existing')) "safe retry decision $scenario"
    if ($scenario -eq 'no-existing') {
        Check (($hooks -join ',') -eq '--apply,--status') 'unrelated filters skip refusal'
    } elseif ($scenario -in 'valid','bad-retry') {
        Check (($hooks -join ',') -eq 'start,start,start,start,--apply,--status,--uninstall-check,end,end,end,end,--apply,--status') 'close before retry and read back both states'
        Check ($Records[0].Verdict -eq 'PASS' -and $Records[0].Observed -eq 14) 'service may refuse any live selected PID'
    } else {
        Check ($Records[0].Verdict -eq 'FAIL' -and $applyCount -eq 1) "wrong refusal or residual state fails $scenario"
    }
}
# A narrow filter still needs both post-retry identities in each address family.
function Invoke-Probe($caseName,$phase,$identity,$probeArgs) {
    if ($phase -ne 'applied' -or $probeArgs[0] -ne $transport) { throw 'unexpected filtered transport' }
    $blocked = $identity -eq 'selected'
    $outcome = if ($blocked) { 'connect_AccessDenied' } else { 'echo' }
    return [pscustomobject]@{ Exit=[int]$blocked; Observed=$outcome; Tokens=@((Make-Token)) }
}
foreach ($transport in 'udp','tcp') {
    $Case = @('existing-' + $transport)
    $script:Records = New-Object System.Collections.Generic.List[object]
    Invoke-CoreCases 'applied' $true
    Check ($Records.Count -eq 4) "fresh pairs after $transport refusal"
    foreach ($family in 'ipv4','ipv6') {
        $pair = @($Records | Where-Object { $_.Family -eq $family -and $_.Proto -eq $transport })
        Check ($pair.Count -eq 2 -and $pair[0].Identity -eq 'control' -and $pair[0].Expected -eq 'allowed' -and
            $pair[1].Identity -eq 'selected' -and $pair[1].Expected -eq 'blocked') "fresh $family $transport pair"
    }
}
$hold = [pscustomobject]@{ Identity='selected'; Proto='udp'; Process=[pscustomobject]@{Id=12; Path=$SelectedExe; HasExited=$false} }
$tagged = $lines -replace ',probe,',',SelectedProbe.exe,'
Check (Get-FlowEvidence $tagged $before $commit $false $hold).Valid 'selected PID and image matched'
foreach ($invalid in ',11,SelectedProbe.exe,hold-udp,',',12,ControlProbe.exe,hold-udp,',',12,SelectedProbe.exe,watch-udp,') {
    $other = $tagged -replace ',12,SelectedProbe.exe,hold-udp,',$invalid
    Check (!(Get-FlowEvidence $other $before $commit $false $hold).Valid) 'reject unrelated probe output'
}
foreach ($scenario in 'stale-process','wrong-image') {
    $script:hooks = @()
    $hold.Process.HasExited = $scenario -eq 'stale-process'
    if ($scenario -eq 'wrong-image') { $hold.Process.Path = $ControlExe }
    Check (!(Invoke-ExistingRefusal @{} @($hold)) -and !$hooks.Count) "no live selected process $scenario"
}

# Exercise stop, export and size handling without starting any real collector.
$script:RunId = $run
$cfg | Add-Member NoteProperty capture ([pscustomobject]@{ fileSizeMb=1 })
function Invoke-Native($File,$NativeArgs) {
    if ($File -ne 'pktmon.exe') { throw 'Unexpected collector' }
    $bad = ($problem -eq 'stop' -and $NativeArgs[0] -eq 'stop') -or
        ($problem -eq 'convert' -and $NativeArgs[0] -eq 'etl2pcap')
    if ($NativeArgs[0] -eq 'etl2pcap') { [IO.File]::WriteAllText($NativeArgs[3], $ct) }
    [pscustomobject]@{ Exit = [int]$bad }
}
foreach ($problem in 'none','stop','convert','overflow') {
    $sample = [pscustomobject]@{ Tool = 'pktmon'; Etl = Join-Path $dir 'mock.etl'; Combined = ''; Digest = ''; PerInterface = @(); Ok = $false; Note = '' }
    [IO.File]::WriteAllText($sample.Etl, $ct)
    if ($problem -eq 'overflow') {
        $stream = [IO.File]::OpenWrite($sample.Etl)
        try { $stream.SetLength(1MB) } finally { $stream.Dispose() }
    }
    Stop-RunCapture $sample
    Check ($sample.Ok -eq ($problem -eq 'none')) "capture termination $problem"
}
"PASS $checks offline guest evidence checks"
