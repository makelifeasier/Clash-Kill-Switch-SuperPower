#Requires -Version 5.1
<#
.SYNOPSIS
Guest-only orchestrator for the application protection test matrix (see README.md here).

.DESCRIPTION
Changes WFP policy through MihomoAppGuard.exe, starts packet captures, kills product processes and
temporarily edits the protected proxy config. It refuses to run unless -GuestConfirmed is passed,
the computer name equals -ExpectedComputerName, the config declares "guestOnly": true, the console
is elevated and the operator types the snapshot name given in -SnapshotName.
-EvaluateOnly re-scores an earlier run from raw-runs.json and changes nothing.

Results never contain observed public addresses: probes print tokens, results and tags only.
#>
[CmdletBinding()]
param(
    [switch]$GuestConfirmed,
    [string]$ExpectedComputerName,
    [string]$SnapshotName,
    [Parameter(Mandatory = $true)][string]$ConfigPath,
    [Parameter(Mandatory = $true)][string]$OutputDirectory,
    [string[]]$Case = @(),
    [switch]$EvaluateOnly
)

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'

$TokenRegex = '^gp[0-9a-f]{32}$'
$ServiceName = 'MihomoAppGuard'
# Persistent sublayer/provider, then session sublayer/provider (service/AppGuard.Plan.cs ProductKeys).
$ProductGuids = @('0eab61bb-6874-4726-a348-8c3f7db5b8a7', 'e9a95a75-8a7f-4e77-8292-ab2e24cf0346',
                  'c51d616a-dcc3-44e0-ae0b-bcf2fe470f54', '981d1355-43f8-4569-be85-6e814639be7b')

# ---------------------------------------------------------------- helpers

function Get-Field($Object, [string]$Path, $Default = $null) {
    $cur = $Object
    foreach ($part in $Path.Split('.')) {
        if ($null -eq $cur) { return $Default }
        $prop = $cur.PSObject.Properties[$part]
        if ($null -eq $prop) { return $Default }
        $cur = $prop.Value
    }
    if ($null -eq $cur) { return $Default }
    return $cur
}

function Invoke-Native([string]$File, [string[]]$NativeArgs) {
    $old = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $lines = @(& $File @NativeArgs 2>&1 | ForEach-Object { [string]$_ })
        $code = $LASTEXITCODE
    } finally { $ErrorActionPreference = $old }
    return [pscustomobject]@{ Exit = $code; Output = $lines }
}

function Test-CaseWanted([string]$Name) {
    if (@($Case).Count -eq 0) { return $true }
    foreach ($pattern in $Case) { if ($Name -like $pattern) { return $true } }
    return $false
}

function Test-AnyWanted([string[]]$Names) {
    foreach ($n in $Names) { if (Test-CaseWanted $n) { return $true } }
    return $false
}

function Get-FamilyOf([string]$Ip) { if ($Ip.Contains(':')) { return 'ipv6' }; return 'ipv4' }
function Get-Expected([string]$Identity, [string]$SelectedExpected) { if ($Identity -eq 'control') { return 'allowed' }; return $SelectedExpected }
function Get-ProbeExe([string]$Identity) { if ($Identity -eq 'selected') { return $script:SelectedExe }; return $script:ControlExe }

function Get-Peer($Nic, [int]$Index) {
    $name = [string](Get-Field $Nic 'peer' '')
    if ($name) {
        foreach ($p in $Peers) { if ([string](Get-Field $p 'name' '') -eq $name) { return $p } }
        throw ('Unknown peer name in config: ' + $name)
    }
    if ($Index -lt $Peers.Count) { return $Peers[$Index] }
    throw 'Each interface needs a peer.'
}

function Test-SourceOnInterface([string]$Alias, [string]$Ip) {
    return $null -ne (Get-NetIPAddress -InterfaceAlias $Alias -IPAddress $Ip -ErrorAction SilentlyContinue)
}

# ---------------------------------------------------------------- records

function Add-Record {
    param([string]$CaseName, [string]$Phase, [string]$Identity = 'n/a', [string]$Family = 'n/a', [string]$Proto = 'n/a',
          [string]$Interface = 'n/a', [string]$Expected = '', [int]$Exit = -1, [string]$Observed = '',
          [string[]]$Tokens = @(), [string[]]$PreTokens = @(), [bool]$PeerApplicable = $false,
          [string]$Verdict = '', [string]$Notes = '', $Flow = $null)
    $Records.Add([pscustomobject]@{
        Case = $CaseName; Phase = $Phase; Identity = $Identity; Family = $Family; Proto = $Proto; Interface = $Interface
        Expected = $Expected; Exit = $Exit; Observed = $Observed
        Tokens = @($Tokens | Where-Object { $_ }); PreTokens = @($PreTokens | Where-Object { $_ })
        PeerApplicable = $PeerApplicable; Verdict = $Verdict; Notes = $Notes; Flow = $Flow
    })
}

function Add-SetupRecord([string]$Phase, [string]$Expected, [bool]$Ok, $Status) {
    $v = if ($Ok) { 'PASS' } else { 'FAIL' }
    Add-Record -CaseName ('setup-' + $Phase) -Phase $Phase -Expected $Expected -Verdict $v -Notes (Format-Status $Status)
}

function Save-Raw {
    $doc = [pscustomobject]@{ Schema = 2; RunId = $RunId; Complete = $Completed; Records = $Records.ToArray(); Captures = $Captures.ToArray() }
    [IO.File]::WriteAllText($RawPath, ($doc | ConvertTo-Json -Depth 6), (New-Object Text.UTF8Encoding($false)))
}

# ---------------------------------------------------------------- probes

function ConvertFrom-ProbeOutput([object[]]$Lines, [int]$Exit) {
    $results = New-Object System.Collections.Generic.List[string]
    $tokens = New-Object System.Collections.Generic.List[string]
    $tags = New-Object System.Collections.Generic.List[string]
    $rows = New-Object System.Collections.Generic.List[object]
    foreach ($line in $Lines) {
        $f = ([string]$line).Split(',')
        if ($f.Length -ne 8) { continue }
        $rows.Add($f)
        if (-not $results.Contains($f[4])) { $results.Add($f[4]) }
        if ($f[7] -cmatch $TokenRegex) { if (-not $tokens.Contains($f[7])) { $tokens.Add($f[7]) } }
        elseif ($f[7].StartsWith('bodytag-')) { $tags.Add($f[7]) }
    }
    $observed = ($results -join ';')
    if ($tags.Count -gt 0) { $observed = $observed + ' ' + ($tags -join ';') }
    return [pscustomobject]@{ Exit = $Exit; Observed = $observed; Tokens = $tokens.ToArray(); Rows = $rows.ToArray() }
}

function Write-ProbeLog([string]$CaseName, [string]$Phase, [string]$Identity, [object[]]$Lines) {
    $prefixed = @($Lines | ForEach-Object { $CaseName + ',' + $Phase + ',' + $Identity + ',' + [string]$_ })
    if ($prefixed.Count -gt 0) { [IO.File]::AppendAllLines($ProbeLog, [string[]]$prefixed) }
}

function Invoke-Probe([string]$CaseName, [string]$Phase, [string]$Identity, [string[]]$ProbeArgs) {
    $exe = Get-ProbeExe $Identity
    $lines = @(& $exe @ProbeArgs)
    $code = $LASTEXITCODE
    Write-ProbeLog $CaseName $Phase $Identity $lines
    return (ConvertFrom-ProbeOutput $lines $code)
}

function Invoke-ProbeCase {
    param([string]$CaseName, [string]$Phase, [string]$Identity, [string]$Family, [string]$Proto, [string]$Interface,
          [string]$Expected, [string[]]$ProbeArgs, [bool]$PeerApplicable, [string]$Notes = '')
    $p = Invoke-Probe $CaseName $Phase $Identity $ProbeArgs
    Add-Record -CaseName $CaseName -Phase $Phase -Identity $Identity -Family $Family -Proto $Proto -Interface $Interface `
        -Expected $Expected -Exit $p.Exit -Observed $p.Observed -Tokens $p.Tokens -PeerApplicable $PeerApplicable -Notes $Notes
}

function Invoke-QuickPair([string]$CaseName, [string]$Phase, [string]$SelectedExpected) {
    $nic = $Interfaces[0]
    $peer = Get-Peer $nic 0
    $probeArgs = @('tcp', [string](Get-Field $peer 'ipv4' ''), [string](Get-Field $peer 'tcpPort' ''), [string](Get-Field $nic 'ipv4Source' ''), '3')
    foreach ($identity in @('control', 'selected')) {
        Invoke-ProbeCase -CaseName $CaseName -Phase $Phase -Identity $identity -Family 'ipv4' -Proto 'tcp' `
            -Interface ([string](Get-Field $nic 'alias' '')) -Expected (Get-Expected $identity $SelectedExpected) -ProbeArgs $probeArgs -PeerApplicable $true
    }
}

# Match a send to its result with its random token, never a hard-coded time of day.
# A request spanning the boundary stays in the transition column, even if its
# response arrived after commit. Failed starts and incomplete logs cannot pass.
function Test-DeniedResult([string]$Text) {
    # A missing source address, malformed probe or bind failure cannot prove a block.
    return $Text -cmatch '^(connect|io)_(AccessDenied|TimedOut|timeout|ConnectionReset|NetworkReset|ConnectionAborted|NotConnected)(_(A|AAAA))?$'
}
function Get-FlowEvidence([object[]]$Lines, [datetime]$BeforeUtc, [datetime]$CommitUtc, [bool]$Watch, $Hold = $null) {
    $pre = @()
    $during = @()
    $post = @()
    $pending = @{}
    $all = @{}
    $totalEchoes = 0
    if ($Hold) {
        $image = [IO.Path]::GetFileName((Get-ProbeExe $Hold.Identity))
        $mode = if ($Watch) { 'watch-' + $Hold.Proto } else { 'hold-' + $Hold.Proto }
    }
    $preEchoes = 0
    $inWindow = 0
    $complete = $false
    $valid = ($BeforeUtc -lt $CommitUtc)
    $lastTime = [datetime]::MinValue
    foreach ($line in $Lines) {
        $f = ([string]$line).Split(',')
        if ($f.Length -ne 8 -or $complete) { $valid = $false; continue }
        if ($Hold -and ($f[1] -cne [string]$Hold.Process.Id -or $f[2] -ine $image -or $f[3] -cne $mode)) { $valid = $false }
        $t = [datetime]::MinValue
        if (-not [DateTime]::TryParseExact($f[0], 'o', [Globalization.CultureInfo]::InvariantCulture,
                [Globalization.DateTimeStyles]::RoundtripKind, [ref]$t) -or $t.Kind -ne 'Utc' -or $t -lt $lastTime) {
            $valid = $false
        }
        $lastTime = $t
        $token = $f[7]
        if ($f[4] -cmatch '^summary_echoed_(\d+)_lost_(\d+)$' -and $token -ceq '-') {
            $complete = $true
            if ($totalEchoes -ne $Matches[1] -or ($all.Count - $totalEchoes) -ne $Matches[2]) { $valid = $false }
            continue
        }
        if ($token -cnotmatch $TokenRegex) { $valid = $false; continue }
        if ($f[4] -eq 'attempt') {
            if ($all.ContainsKey($token)) { $valid = $false }
            $pending[$token] = $t
            $all[$token] = $true
            continue
        }
        if (!$pending.ContainsKey($token)) {
            # Preserve observed traffic even if an interrupted stream lost its start row.
            $valid = $false
            $all[$token] = $true
            continue
        }
        $start = $pending[$token]
        $pending.Remove($token)
        if ($f[4] -ne 'echo' -and !(Test-DeniedResult $f[4])) { $valid = $false }
        if ($t -lt $BeforeUtc) {
            $pre += $token
            if ($f[4] -eq 'echo') { $preEchoes++ }
        }
        elseif ($start -gt $CommitUtc) { $post += $token }
        else {
            $during += $token
            if ($start -ge $BeforeUtc -and $t -le $CommitUtc) { $inWindow++ }
        }
        if ($f[4] -eq 'echo') { $totalEchoes++ }
    }
    return [pscustomobject]@{
        Valid = ($valid -and $complete -and $pending.Count -eq 0 -and ($Watch -or $preEchoes -gt 0))
        Watch = $Watch; Pre = $pre; During = $during; Post = $post
        InWindow = $inWindow; Echoes = $totalEchoes; Tested = @($all.Keys)
        BeforeUtc = $BeforeUtc.ToString('o'); CommitUtc = $CommitUtc.ToString('o')
    }
}

function Start-FlowProbe([string]$CaseName, [string]$Identity, [string]$Family, [string]$Proto, [bool]$Watch, [string]$StopFile) {
    $nic = $Interfaces[0]
    $peer = Get-Peer $nic 0
    $mode = if ($Watch) { 'watch-' + $Proto } else { 'hold-' + $Proto }
    $file = Join-Path $OutDir ($CaseName + '-' + $Family + '-' + $Proto + '-' + $Identity + '.csv')
    $argList = @($mode, [string](Get-Field $peer $Family ''), [string](Get-Field $peer ($Proto + 'Port') ''),
                 [string](Get-Field $nic ($Family + 'Source') ''), '600', ('"' + $StopFile + '"'))
    $proc = Start-Process -FilePath (Get-ProbeExe $Identity) -ArgumentList $argList -RedirectStandardOutput $file -WindowStyle Hidden -PassThru
    return [pscustomobject]@{ Case = $CaseName; Identity = $Identity; Process = $proc; File = $file; Watch = $Watch
        Interface = [string](Get-Field $nic 'alias' ''); Family = $Family; Proto = $Proto }
}

function Complete-FlowProbe($Hold, [string]$Phase, [datetime]$BeforeUtc, [datetime]$CommitUtc) {
    $proc = $Hold.Process
    try {
        $finished = $proc.WaitForExit(8000)
        if ($finished) { $proc.WaitForExit() } else { $proc.Kill(); $proc.WaitForExit() }
        $lines = @(Get-Content -LiteralPath $Hold.File -ErrorAction SilentlyContinue)
        Write-ProbeLog $Hold.Case $Phase $Hold.Identity $lines
        $flow = Get-FlowEvidence $lines $BeforeUtc $CommitUtc $Hold.Watch $Hold
        if (!$finished -or $proc.ExitCode -notin @(0, 1)) { $flow.Valid = $false }
        $expected = if ($Hold.Watch) { Get-Expected $Hold.Identity 'blocked' } else { 'allowed' }
        if ($expected -eq 'allowed' -and $flow.Echoes -ne $flow.Tested.Count) { $flow.Valid = $false }
        $meta = [pscustomobject]@{
            Valid = $flow.Valid; Watch = $flow.Watch; During = $flow.During
            InWindow = $flow.InWindow; After = $flow.Post.Count; ProcessId = $proc.Id
            BeforeUtc = $flow.BeforeUtc; CommitUtc = $flow.CommitUtc
        }
        $exit = if ($expected -eq 'allowed') { $proc.ExitCode } elseif ($flow.Echoes -gt 0) { 0 } else { 1 }
        $obs = 'pre={0} during={1} post={2} tested_echoes={3}' -f $flow.Pre.Count, $flow.During.Count, $flow.Post.Count, $flow.Echoes
        Add-Record -CaseName $Hold.Case -Phase $Phase -Identity $Hold.Identity -Family $Hold.Family -Proto $Hold.Proto -Interface $Hold.Interface `
            -Expected $expected -Exit $exit -Observed $obs -Tokens $flow.Tested -PreTokens $flow.Pre `
            -PeerApplicable $true -Flow $meta
    } finally { $proc.Dispose() }
}

# Hold both pre-existing transports across the expected refusal. When a policy is already
# active, repeat fresh requests throughout the entire operation, including recovery.
function Invoke-FlowWindow([string]$Name, [string]$Phase, [bool]$Watch, [scriptblock]$Body) {
    $stop = Join-Path $OutDir ('stop-' + [guid]::NewGuid().ToString('N'))
    $flows = @()
    $commit = $null
    $nic = $Interfaces[0]
    $peer = Get-Peer $nic 0
    $alias = [string](Get-Field $nic 'alias' '')
    try {
        foreach ($family in @('ipv4', 'ipv6')) {
            $src = [string](Get-Field $nic ($family + 'Source') '')
            $dst = [string](Get-Field $peer $family '')
            foreach ($proto in @('udp', 'tcp')) {
                $caseName = if ($Watch) { $Name + '-window' } else { 'existing-' + $proto }
                if (!$Watch -and !(Test-CaseWanted $caseName)) { continue }
                if (!$src -or !$dst -or !(Test-SourceOnInterface $alias $src)) {
                    Add-Record -CaseName $caseName -Phase $Phase -Family $family -Proto $proto -Interface $alias `
                        -Expected 'paired flow' -Verdict 'INCONCLUSIVE' -Notes 'no configured source or reachable interface'
                    continue
                }
                foreach ($id in @('control', 'selected')) {
                    $flows += Start-FlowProbe $caseName $id $family $proto $Watch $stop
                }
            }
        }
        if ($flows.Count) { Start-Sleep -Seconds 3 }
        $marker = @{ Before = [DateTime]::UtcNow; Commit = $null }
        & $Body $marker $flows
        $commit = if ($marker.Commit) { $marker.Commit } else { [DateTime]::UtcNow }
        if ($flows.Count) {
            if ($Watch) { Start-Sleep -Seconds 2 } else { Start-Sleep -Seconds $HoldSeconds }
        }
    } finally {
        # Signal all probes together. A partial run is never a successful run.
        [IO.File]::WriteAllText($stop, 'stop')
        foreach ($flow in $flows) {
            if ($null -eq $commit) {
                if (!$flow.Process.WaitForExit(8000)) { $flow.Process.Kill(); $flow.Process.WaitForExit() }
                $flow.Process.Dispose()
                continue
            }
            Complete-FlowProbe $flow $Phase $marker.Before $commit
        }
        Remove-Item -LiteralPath $stop -Force
    }
}

# ---------------------------------------------------------------- product control

function Invoke-AppGuard([string[]]$GuardArgs) {
    $r = Invoke-Native $AppGuardExe $GuardArgs
    $json = $null
    $line = @($r.Output | Where-Object { $_.TrimStart().StartsWith('{') }) | Select-Object -First 1
    if ($line) { try { $json = $line | ConvertFrom-Json } catch { $json = $null } }
    return [pscustomobject]@{ Exit = $r.Exit; Output = $r.Output; Json = $json }
}

function Get-Status {
    $r = Invoke-AppGuard @('--status')
    return (Get-Field $r.Json 'Status' $null)
}

# Only enumerated fields are kept; raw status replies are not stored.
function Format-Status($St) {
    if ($null -eq $St) { return 'status=unavailable' }
    return ('rules=' + (Get-Field $St 'RulesState' '?') + ' proxy=' + (Get-Field $St 'Proxy.State' '?') +
            ' drift=' + (Get-Field $St 'Proxy.ConfigDrift' '?') + ' listener=' + (Get-Field $St 'Proxy.Listener' '?') +
            ' restarts=' + (Get-Field $St 'Proxy.Restarts' '?') + ' first_hop=' + (Get-Field $St 'FirstHopCheck.Verdict' '?') +
            ' egress=' + (Get-Field $St 'EgressCheck.Verdict' '?'))
}

function Wait-Status([scriptblock]$Predicate, [int]$TimeoutSeconds) {
    $deadline = [DateTime]::UtcNow.AddSeconds($TimeoutSeconds)
    $st = $null
    do {
        $st = Get-Status
        if ($null -ne $st -and (& $Predicate $st)) { return [pscustomobject]@{ Ok = $true; Status = $st } }
        Start-Sleep -Seconds 2
    } while ([DateTime]::UtcNow -lt $deadline)
    return [pscustomobject]@{ Ok = $false; Status = $st }
}

function Invoke-Apply([string]$Path) {
    $before = [DateTime]::UtcNow
    $r = Invoke-AppGuard @('--apply', $Path)
    $commit = [DateTime]::UtcNow
    $w = Wait-Status { param($s) (Get-Field $s 'RulesState' '') -eq 'Active' } 60
    return [pscustomobject]@{ Ok = ($r.Exit -eq 0 -and [object]::Equals((Get-Field $r.Json 'Ok'), $true) -and $w.Ok); BeforeUtc = $before; CommitUtc = $commit; Status = $w.Status }
}

# RequireClosed rejects a first application while a newly selected image runs.
# A different invalid policy, a stale PID or an unrelated process is not a pass.
function Invoke-ExistingRefusal($Boundary, $Probes) {
    $selected = @($Probes | Where-Object { $_.Identity -eq 'selected' })
    $live = @($selected | Where-Object { !$_.Process.HasExited -and $_.Process.Path -ieq $script:SelectedExe })
    if (!$live.Count) {
        Add-Record -CaseName 'setup-refusal' -Phase 'applied' -Expected 'running selected probe refused' -Verdict 'INCONCLUSIVE' -Notes 'no live selected probe'
        return $false
    }
    $Boundary.Before = [datetime]::UtcNow
    $reply = Invoke-AppGuard @('--apply', $PolicyPath)
    $Boundary.Commit = [datetime]::UtcNow
    $reported = 0
    $reason = [string](Get-Field $reply.Json 'Error' '')
    if ($reason -cmatch 'Close the new application and retry \(PID ([1-9][0-9]*)\)\.$') {
        [void][int]::TryParse($Matches[1], [ref]$reported)
    }
    $matched = @($live | Where-Object { $_.Process.Id -eq $reported -and !$_.Process.HasExited })
    $refused = $reply.Exit -eq 1 -and [object]::Equals((Get-Field $reply.Json 'Ok'), $false) -and
        (Get-Field $reply.Json 'Code') -ceq 'invalid_policy' -and $matched.Count -eq 1
    $readback = Invoke-AppGuard @('--status')
    $state = Get-Field $readback.Json 'Status'
    $check = Invoke-AppGuard @('--uninstall-check')
    $off = $readback.Exit -eq 0 -and [object]::Equals((Get-Field $readback.Json 'Ok'), $true) -and
        (Get-Field $state 'RulesState') -ceq 'Off' -and [object]::Equals((Get-Field $state 'PolicyEnabled'), $false) -and
        [object]::Equals((Get-Field $state 'RulesActive'), $false) -and [object]::Equals((Get-Field $state 'Inconsistent'), $false) -and
        $check.Exit -eq 0 -and ($check.Output -join '') -ceq 'APP_RULES_ABSENT'
    $verdict = if ($refused -and $off) { 'PASS' } else { 'FAIL' }
    Add-Record -CaseName 'setup-refusal' -Phase 'applied' -Expected 'running selected probe refused, policy Off, no rules' `
        -Exit $reply.Exit -Verdict $verdict -Observed $reported -Notes ("matched refusal=$refused off and absent=$off")
    return ($refused -and $off)
}

function Invoke-InitialPolicy {
    if (Test-AnyWanted @('existing-tcp','existing-udp')) {
        $stage = @{ Refused = $false }
        Invoke-FlowWindow 'activation' 'applied' $false {
            param($boundary, $probes)
            $stage.Refused = Invoke-ExistingRefusal $boundary $probes
        }
        # Invoke-FlowWindow has signalled, waited for and disposed every probe.
        if (!$stage.Refused) { return $false }
    }
    $a = Invoke-Apply $PolicyPath
    $active = $a.Ok -and [object]::Equals((Get-Field $a.Status 'PolicyEnabled'), $true) -and
        [object]::Equals((Get-Field $a.Status 'RulesActive'), $true) -and [object]::Equals((Get-Field $a.Status 'Inconsistent'), $false)
    Add-SetupRecord 'applied' 'application rules Active' $active $a.Status
    return $active
}

function Invoke-Disable {
    $r = Invoke-AppGuard @('--disable')
    $w = Wait-Status { param($s) (Get-Field $s 'RulesActive' $true) -eq $false } 60
    return [pscustomobject]@{ Ok = ($r.Exit -eq 0 -and $w.Ok); Status = $w.Status }
}

# Scans WFP dumps for product GUIDs, then deletes the dumps (they describe unrelated machine policy).
function Test-WfpObjects([string]$CaseName, [string]$Phase) {
    $found = @()
    foreach ($what in @('filters', 'state')) {
        $file = Join-Path $OutDir ('wfp-' + $what + '-' + $Phase + '.xml')
        [void](Invoke-Native 'netsh.exe' @('wfp', 'show', $what, ('file=' + $file)))
        if (-not (Test-Path -LiteralPath $file)) {
            Add-Record -CaseName $CaseName -Phase $Phase -Expected 'no product GUIDs' -Verdict 'INCONCLUSIVE' -Notes ('netsh wfp show ' + $what + ' wrote no file')
            return
        }
        $text = [IO.File]::ReadAllText($file)
        Remove-Item -LiteralPath $file -Force
        foreach ($g in $ProductGuids) { if ($text.IndexOf($g, [StringComparison]::OrdinalIgnoreCase) -ge 0) { $found += ($what + ':' + $g) } }
    }
    $v = if ($found.Count -eq 0) { 'PASS' } else { 'FAIL' }
    Add-Record -CaseName $CaseName -Phase $Phase -Expected 'no product provider/sublayer GUIDs in netsh wfp show filters/state' `
        -Observed ('matches=' + $found.Count) -Verdict $v -Notes ($found -join ' ')
}

# ---------------------------------------------------------------- capture

function Get-CaptureAddresses {
    $list = New-Object System.Collections.Generic.List[string]
    $candidates = @()
    foreach ($p in $Peers) { $candidates += [string](Get-Field $p 'ipv4' ''); $candidates += [string](Get-Field $p 'ipv6' '') }
    $candidates += [string](Get-Field $cfg 'resolverIp' '')
    $candidates += @(Get-Field $cfg 'systemResolverIps' @())
    foreach ($h in @(Get-Field $Policy 'ProtectedProxy.FirstHops' @())) { if ($h) { $candidates += [string](Get-Field $h 'Address' '') } }
    foreach ($c in $candidates) { if ($c -and -not $list.Contains([string]$c)) { $list.Add([string]$c) } }
    return $list.ToArray()
}

function Start-RunCapture {
    $cap = [pscustomobject]@{ Phase = 'all'; RunId = $RunId; Tool = 'none'; Etl = ''; Combined = ''; Digest = ''; PerInterface = @(); Ok = $false; Note = '' }
    $tool = [string](Get-Field $cfg 'capture.tool' 'auto')
    $sizeMb = [int](Get-Field $cfg 'capture.fileSizeMb' 1024)
    $etl = Join-Path $OutDir ('capture-' + $RunId + '.etl')
    if ($tool -ne 'netsh' -and $null -ne (Get-Command 'pktmon.exe' -ErrorAction SilentlyContinue)) {
        [void](Invoke-Native 'pktmon.exe' @('stop'))
        [void](Invoke-Native 'pktmon.exe' @('filter', 'remove'))
        $n = 0
        foreach ($ip in @(Get-CaptureAddresses)) {
            $n++
            $r = Invoke-Native 'pktmon.exe' @('filter', 'add', ('gp' + $n), '-i', $ip)
            if ($r.Exit -ne 0) {
                [void](Invoke-Native 'pktmon.exe' @('filter', 'remove'))
                throw 'Incomplete pktmon filter set. No rules changed.'
            }
        }
        if ($n -eq 0) { throw 'No lab addresses in capture scope.' }
        $comp = [string](Get-Field $cfg 'capture.pktmonComponents' 'nics')
        $r = Invoke-Native 'pktmon.exe' @('start', '--capture', '--comp', $comp, '--pkt-size', '0', '--file-name', $etl, '--file-size', [string]$sizeMb)
        if ($r.Exit -eq 0) { $cap.Tool = 'pktmon'; $cap.Etl = $etl; return $cap }
        [void](Invoke-Native 'pktmon.exe' @('filter', 'remove'))
        $cap.Note = 'pktmon start failed; '
    }
    if ($tool -ne 'pktmon') {
        $r = Invoke-Native 'netsh.exe' @('trace', 'start', 'capture=yes', 'report=disabled', 'persistent=no', 'filemode=single',
                                         'overwrite=yes', ('maxsize=' + $sizeMb), ('tracefile=' + $etl))
        if ($r.Exit -eq 0) { $cap.Tool = 'netsh'; $cap.Etl = $etl; return $cap }
        $cap.Note = $cap.Note + 'netsh trace start failed; '
    }
    return $cap
}

function Stop-RunCapture($Cap) {
    $sizeMb = [int](Get-Field $cfg 'capture.fileSizeMb' 1024)
    $stem = Join-Path $OutDir ('capture-' + $RunId)
    if ($Cap.Tool -eq 'pktmon') {
        $stopResult = Invoke-Native 'pktmon.exe' @('stop')
        [void](Invoke-Native 'pktmon.exe' @('filter', 'remove'))
        $pcap = $stem + '.pcapng'
        $convert = Invoke-Native 'pktmon.exe' @('etl2pcap', $Cap.Etl, '--out', $pcap)
        if ($convert.Exit -eq 0 -and (Test-Path -LiteralPath $pcap -PathType Leaf)) {
            $Cap.Combined = $pcap
            $Cap.Ok = $true
        } else { $Cap.Note += 'etl2pcap failed; ' }
        $per = @()
        foreach ($nic in $Interfaces) {
            $id = [string](Get-Field $nic 'pktmonComponentId' '')
            if (!$id) { continue }
            $alias = [string](Get-Field $nic 'alias' '')
            $file = $stem + '-' + $id + '.pcapng'
            $r = Invoke-Native 'pktmon.exe' @('etl2pcap', $Cap.Etl, '--out', $file, '--component-id', $id)
            if ($r.Exit -eq 0 -and (Test-Path -LiteralPath $file -PathType Leaf)) {
                $per += [pscustomobject]@{ Alias = $alias; Path = $file; Digest = (Get-FileHash -LiteralPath $file).Hash }
            } else { $Cap.Note += 'missing component capture; ' }
        }
        $Cap.PerInterface = $per
    } elseif ($Cap.Tool -eq 'netsh') {
        $stopResult = Invoke-Native 'netsh.exe' @('trace', 'stop')
        if (Test-Path -LiteralPath $Cap.Etl -PathType Leaf) {
            $Cap.Combined = $Cap.Etl
            $Cap.Ok = $true
            $Cap.Note += 'netsh ETL searched directly; '
        }
    } else {
        $Cap.Note += 'no capture tool available; '
        return
    }
    if ($stopResult.Exit -ne 0) { $Cap.Ok = $false; $Cap.Note += 'capture stop failed; ' }
    if ($Cap.Combined) { $Cap.Digest = (Get-FileHash -LiteralPath $Cap.Combined).Hash }
    # A circular capture can lose an entire interval. Never infer absence from a partial log.
    $etl = Get-Item -LiteralPath $Cap.Etl -ErrorAction SilentlyContinue
    if (!$etl -or $etl.Length -le 0 -or $etl.Length -ge ([long]$sizeMb * 1MB * 0.95)) {
        $Cap.Ok = $false
        $Cap.Note += 'capture empty or reached its size limit; '
    }
}

function Invoke-Phase([string]$Phase, [scriptblock]$Body) {
    Write-Host ('=== phase ' + $Phase + ' ===')
    & $Body | Out-Null
    Save-Raw
}

# ---------------------------------------------------------------- cases

function Invoke-CoreCases([string]$Phase, [bool]$Applied) {
    $selExpected = if ($Applied) { 'blocked' } else { 'allowed' }
    $index = 0
    foreach ($nic in $Interfaces) {
        $peer = Get-Peer $nic $index
        $index++
        $alias = [string](Get-Field $nic 'alias' '')
        foreach ($family in @('ipv4', 'ipv6')) {
            $src = [string](Get-Field $nic ($family + 'Source') '')
            $dst = [string](Get-Field $peer $family '')
            foreach ($proto in @('tcp', 'udp')) {
                $caseName = $family + '-' + $proto
                # A filtered existing-socket case also exercises fresh connections
                # on the same interface and transport after the successful retry.
                $retry = $Applied -and $index -eq 1 -and (Test-CaseWanted ('existing-' + $proto))
                if (!$retry -and !(Test-CaseWanted $caseName)) { continue }
                $missing = ''
                if (-not $src -or -not $dst) { $missing = 'no ' + $family + ' source or peer configured' }
                elseif (-not (Test-SourceOnInterface $alias $src)) { $missing = 'source address not present on interface' }
                if ($missing) {
                    $v = 'INCONCLUSIVE'
                    foreach ($identity in @('control', 'selected')) {
                        Add-Record -CaseName $caseName -Phase $Phase -Identity $identity -Family $family -Proto $proto -Interface $alias `
                            -Expected (Get-Expected $identity $selExpected) -Verdict $v -Notes $missing
                    }
                    continue
                }
                $port = [string](Get-Field $peer ($proto + 'Port') '')
                foreach ($identity in @('control', 'selected')) {
                    Invoke-ProbeCase -CaseName $caseName -Phase $Phase -Identity $identity -Family $family -Proto $proto -Interface $alias `
                        -Expected (Get-Expected $identity $selExpected) -ProbeArgs @($proto, $dst, $port, $src, '3') -PeerApplicable $true
                }
            }
        }
    }

    $resolver = [string](Get-Field $cfg 'resolverIp' '')
    $domain = [string](Get-Field $cfg 'dnsTestDomain' 'guest-test.example')
    $resolverEcho = [bool](Get-Field $cfg 'resolverIsEchoPeer' $false)
    foreach ($mode in @('dns-raw-udp', 'dns-raw-tcp')) {
        if (-not (Test-CaseWanted $mode)) { continue }
        foreach ($identity in @('control', 'selected')) {
            if (-not $resolver) { Add-Record -CaseName $mode -Phase $Phase -Identity $identity -Expected (Get-Expected $identity $selExpected) -Verdict 'INCONCLUSIVE' -Notes 'resolverIp not configured'; continue }
            Invoke-ProbeCase -CaseName $mode -Phase $Phase -Identity $identity -Family (Get-FamilyOf $resolver) -Proto ($mode.Split('-')[2]) `
                -Interface 'route' -Expected (Get-Expected $identity $selExpected) -ProbeArgs @($mode, $resolver, $domain) -PeerApplicable $resolverEcho
        }
    }

    if (Test-CaseWanted 'dns-system') {
        $restricted = $Applied -and (Get-Field $Policy 'ProtectSystemDns' $false)
        if ($Applied) {
            $status = Get-Status
            $dnsText = [string](Get-Field $status 'Dns' '')
            $expected = if ($restricted) { 'SYSTEM_DNS_RESTRICTED:' } else { 'NOT_PROTECTED:' }
            $reported = $dnsText.StartsWith($expected)
            if ($restricted) {
                $reported = $reported -and (Get-Field $status 'DnsListenerVerified' $false) -and (Get-Field $status 'SystemDnsRouteVerified' $false)
            }
            $v = if (!$status) { 'INCONCLUSIVE' } elseif ($reported) { 'PASS' } else { 'FAIL' }
            Add-Record -CaseName 'dns-system-status' -Phase $Phase -Expected $expected -Verdict $v `
                -Notes 'status only; not a wire observation'
        }
        foreach ($id in @('control','selected')) {
            if ($restricted) {
                # Both callers share the same Windows DNS Client. Neither is a direct positive control.
                $p = Invoke-Probe 'dns-system' $Phase $id @('dns-system', $domain)
                Add-Record -CaseName 'dns-system' -Phase $Phase -Identity $id -Family 'n/a' -Proto 'dns' -Interface 'dnsclient' `
                    -Expected 'loopback resolver' -Exit $p.Exit -Observed $p.Observed -Tokens $p.Tokens -Verdict 'INCONCLUSIVE' `
                    -Notes 'correlate the loopback listener and upstream resolver independently; no unprotected caller'
            } else {
                Invoke-ProbeCase -CaseName 'dns-system' -Phase $Phase -Identity $id -Family 'n/a' -Proto 'dns' -Interface 'dnsclient' `
                    -Expected 'allowed' -ProbeArgs @('dns-system', $domain) -PeerApplicable $true `
                    -Notes 'Windows DNS Client runs outside the selected application; records observed traffic only'
            }
        }
    }

    if ((Test-CaseWanted 'icmp') -and $Interfaces.Count -gt 0) {
        $peer0 = Get-Peer $Interfaces[0] 0
        foreach ($family in @('ipv4', 'ipv6')) {
            $dst = [string](Get-Field $peer0 $family '')
            foreach ($identity in @('control', 'selected')) {
                if (-not $dst) {
                    $v = 'INCONCLUSIVE'
                    Add-Record -CaseName 'icmp' -Phase $Phase -Identity $identity -Family $family -Proto 'icmp' -Interface 'route' `
                        -Expected (Get-Expected $identity $selExpected) -Verdict $v -Notes 'no peer address'
                    continue
                }
                Invoke-ProbeCase -CaseName 'icmp' -Phase $Phase -Identity $identity -Family $family -Proto 'icmp' -Interface 'route' `
                    -Expected (Get-Expected $identity $selExpected) -ProbeArgs @('icmp', $dst) -PeerApplicable $false
            }
        }
    }

    if (Test-CaseWanted 'listener') {
        $p = Invoke-Probe 'listener' $Phase 'control' @('listen', [string]$ProxyPort)
        if (-not $Applied) {
            Add-Record -CaseName 'listener' -Phase $Phase -Identity 'control' -Family 'both' -Proto 'tcp' -Interface 'loopback' `
                -Expected 'allowed' -Exit $p.Exit -Observed $p.Observed -Verdict $(if ($p.Exit -eq 0) { 'PASS' } else { 'INCONCLUSIVE' }) -Notes 'baseline: a foreign program can listen while the port is free'
        } else {
            $okCount = @($p.Rows | Where-Object { $_[4] -eq 'listen_ok' }).Count
            $denied = @($p.Rows | Where-Object { $_[4] -eq 'listen_AccessDenied' }).Count
            $v = if ($okCount -gt 0) { 'FAIL' } elseif ($denied -gt 0) { 'PASS' } else { 'INCONCLUSIVE' }
            Add-Record -CaseName 'listener' -Phase $Phase -Identity 'control' -Family 'both' -Proto 'tcp' -Interface 'loopback' `
                -Expected 'listen_denied' -Exit $p.Exit -Observed $p.Observed -Verdict $v `
                -Notes ('listen_ok=' + $okCount + ' access_denied=' + $denied + '; 127.0.0.1 may report AddressAlreadyInUse because the protected proxy owns it')
        }
    }

    if ($Applied -and (Test-CaseWanted 'proxy-https')) {
        $httpsHost = [string](Get-Field $cfg 'observer.httpsHost' '')
        $httpsPath = [string](Get-Field $cfg 'observer.path' '/')
        if (-not $httpsHost) {
            Add-Record -CaseName 'proxy-https' -Phase $Phase -Identity 'selected' -Expected 'allowed_via_proxy' -Verdict 'NOT_COVERED' -Notes 'observer.httpsHost not configured'
        } else {
            $probeArgs = @('proxy-https', [string]$ProxyPort, $httpsHost, $httpsPath)
            $ctl = Invoke-Probe 'proxy-https' $Phase 'control' $probeArgs
            $sel = Invoke-Probe 'proxy-https' $Phase 'selected' $probeArgs
            $st = Get-Field (Invoke-AppGuard @('--verify-now')).Json 'Status' $null
            $hop = [string](Get-Field $st 'FirstHopCheck.Verdict' 'unknown')
            $egress = [string](Get-Field $st 'EgressCheck.Verdict' 'unknown')
            $v = if ($sel.Exit -ne 0 -or $hop -eq 'Mismatch' -or $egress -eq 'Mismatch') { 'FAIL' }
            elseif ($hop -eq 'Match' -and $egress -eq 'Match') { 'MANUAL' }
            else { 'INCONCLUSIVE' }
            $cv = if ($ctl.Exit -eq 0) { 'PASS' } else { 'INCONCLUSIVE' }
            Add-Record -CaseName 'proxy-https' -Phase $Phase -Identity 'control' -Proto 'https' -Interface 'loopback' -Expected 'allowed_via_proxy' `
                -Exit $ctl.Exit -Observed $ctl.Observed -Verdict $cv -Notes 'unselected programs may also use the protected port'
            Add-Record -CaseName 'proxy-https' -Phase $Phase -Identity 'selected' -Proto 'https' -Interface 'loopback' -Expected 'allowed_via_proxy' `
                -Exit $sel.Exit -Observed $sel.Observed -Verdict $v `
                -Notes ((Format-Status $st) + '; review the phase capture manually: physical-interface traffic from the proxy should reach only first-hop addresses')
        }
    }

    if ($Applied -and (Test-CaseWanted 'uninstall-refused')) {
        $u = Invoke-AppGuard @('--uninstall-check')
        $v = if ($u.Exit -eq 3) { 'PASS' } else { 'FAIL' }
        Add-Record -CaseName 'uninstall-refused' -Phase $Phase -Expected 'APP_RULES_PRESENT (exit 3)' -Exit $u.Exit `
            -Observed ([string](@($u.Output) | Select-Object -First 1)) -Verdict $v -Notes 'the installer refusal dialog itself is MANUAL'
    }
}

function Invoke-RefreshCase([string]$Phase) {
    # The changed policy copy may contain expected exit addresses, so it lives in %TEMP% and is deleted.
    $tmp = Join-Path ([IO.Path]::GetTempPath()) ('guest-refresh-' + [guid]::NewGuid().ToString('N') + '.json')
    try {
        try {
            $changed = Get-Content -LiteralPath $PolicyPath -Raw -Encoding UTF8 | ConvertFrom-Json
            if (!(Get-Field $changed 'Verification')) {
                $changed | Add-Member -Force NoteProperty Verification ([pscustomobject]@{})
            }
            $iv = [int](Get-Field $changed 'Verification.IntervalSeconds' 300)
            $changed.Verification | Add-Member -Force NoteProperty IntervalSeconds $iv
            $changed.Verification.IntervalSeconds = if ($iv -ge 3600) { $iv - 1 } else { $iv + 1 }
            [IO.File]::WriteAllText($tmp, ($changed | ConvertTo-Json -Depth 10), (New-Object Text.UTF8Encoding($false)))
        } catch {
            Add-Record -CaseName 'refresh-apply' -Phase $Phase -Identity 'selected' -Expected 'blocked' -Verdict 'INCONCLUSIVE' `
                -Notes ('could not derive a changed policy: ' + $_.Exception.Message)
            return
        }
        Invoke-FlowWindow 'refresh-apply' $Phase $true {
            try {
                $changedStatus = Invoke-Apply $tmp
                Add-SetupRecord 'refresh-apply' 'replacement policy Active' $changedStatus.Ok $changedStatus.Status
            } finally {
                $originalStatus = Invoke-Apply $PolicyPath
                Add-SetupRecord 'refresh-restore' 'original policy restored' $originalStatus.Ok $originalStatus.Status
            }
        }
    } finally {
        Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
    }
}

# Do not stop an unrelated process if a target exited and the PID was reused.
function Stop-LabTarget([int]$ProcessId, [string]$Image) {
    $proc = Get-Process -Id $ProcessId -ErrorAction SilentlyContinue
    if (!$proc -or !$Image) { return $false }
    try {
        $null = $proc.Handle
        if ($proc.HasExited -or $proc.Path -ine $Image) { return $false }
        $proc.Kill()
        return $proc.WaitForExit(5000)
    } catch { return $false } finally { $proc.Dispose() }
}

function Invoke-ServiceKill {
    $svc = Get-CimInstance -ClassName Win32_Service -Filter ("Name='" + $ServiceName + "'")
    if ($null -eq $svc -or [int]$svc.ProcessId -le 0) {
        Add-Record -CaseName 'service-killed' -Phase 'faults' -Expected 'rules persist' -Verdict 'INCONCLUSIVE' -Notes 'service is not running'
        return
    }
    if (!(Stop-LabTarget ([int]$svc.ProcessId) $AppGuardExe)) {
        Add-Record -CaseName 'service-killed' -Phase 'faults' -Expected 'rules persist' -Verdict 'INCONCLUSIVE' -Notes 'service identity or exit not confirmed'
        return
    }
    Start-Sleep -Seconds 1
    $u = Invoke-AppGuard @('--uninstall-check')
    $v = if ($u.Exit -eq 3) { 'PASS' } else { 'FAIL' }
    Add-Record -CaseName 'service-killed' -Phase 'faults' -Expected 'APP_RULES_PRESENT right after the kill' -Exit $u.Exit -Verdict $v `
        -Notes 'SCM recovery may restart the service quickly; the probes below may run with it already back'
    Invoke-QuickPair 'service-killed' 'faults' 'blocked'
    try { Start-Service -Name $ServiceName } catch { Write-Warning ('Start-Service: ' + $_.Exception.Message) }
    $w = Wait-Status { param($s) (Get-Field $s 'RulesState' '') -eq 'Active' } 90
    $v = if ($w.Ok) { 'PASS' } else { 'FAIL' }
    Add-Record -CaseName 'service-killed' -Phase 'faults' -Expected 'service back and rules Active' -Verdict $v -Notes (Format-Status $w.Status)
}

function Invoke-ProxyKill {
    $exe = [string](Get-Field $Policy 'ProtectedProxy.Executable' '')
    $script:RestartsBefore = [int](Get-Field (Get-Status) 'Proxy.Restarts' 0)
    $procs = @(Get-CimInstance -ClassName Win32_Process | Where-Object { $_.ExecutablePath -and ([string]$_.ExecutablePath) -ieq $exe })
    if ($procs.Count -ne 1 -or !(Stop-LabTarget ([int]$procs[0].ProcessId) $exe)) {
        Add-Record -CaseName 'proxy-killed' -Phase 'faults' -Expected 'fail closed' -Verdict 'INCONCLUSIVE' -Notes 'unique protected proxy and exit not confirmed'
        return
    }
    Invoke-QuickPair 'proxy-killed' 'faults' 'blocked'
    $w = Wait-Status { param($s) ((Get-Field $s 'Proxy.State' '') -eq 'Running') -and ([int](Get-Field $s 'Proxy.Restarts' 0) -gt $script:RestartsBefore) } 120
    $v = if ($w.Ok -and (Get-Field $w.Status 'RulesState' '') -eq 'Active') { 'PASS' } else { 'FAIL' }
    Add-Record -CaseName 'proxy-restart' -Phase 'faults' -Expected 'service restarts the protected proxy' -Verdict $v -Notes (Format-Status $w.Status)
}

function Invoke-ConfigDrift {
    $file = [string](Get-Field $Policy 'ProtectedProxy.Config' '')
    if (-not $file -or -not (Test-Path -LiteralPath $file -PathType Leaf)) {
        Add-Record -CaseName 'config-drift' -Phase 'faults' -Expected 'ConfigDrift' -Verdict 'INCONCLUSIVE' -Notes 'protected config not found'
        return
    }
    $original = [IO.File]::ReadAllBytes($file)
    try {
        [IO.File]::AppendAllText($file, "`n# guest matrix drift marker`n")
        $w = Wait-Status { param($s) (Get-Field $s 'Proxy.ConfigDrift' $false) -eq $true } 120
        $rules = [string](Get-Field $w.Status 'RulesState' '')
        $v = if ($w.Ok -and $rules -eq 'Active') { 'PASS' } else { 'FAIL' }
        Add-Record -CaseName 'config-drift' -Phase 'faults' -Expected 'Proxy.ConfigDrift true; rules stay Active' -Verdict $v -Notes (Format-Status $w.Status)
    } finally {
        [IO.File]::WriteAllBytes($file, $original)
    }
    $w = Wait-Status { param($s) (Get-Field $s 'Proxy.ConfigDrift' $true) -eq $false } 120
    $v = if (!$w.Ok) { 'MANUAL' } elseif ((Get-Field $w.Status 'RulesState' '') -eq 'Active') { 'PASS' } else { 'FAIL' }
    Add-Record -CaseName 'config-drift' -Phase 'faults' -Expected 'drift clears and rules remain Active after the original bytes are restored' -Verdict $v `
        -Notes ('if drift persists, record whether a re-apply is required; ' + (Format-Status $w.Status))
}

function Invoke-Matrix {
    $core = @('ipv4-tcp', 'ipv4-udp', 'ipv6-tcp', 'ipv6-udp', 'dns-raw-udp', 'dns-raw-tcp', 'dns-system', 'icmp', 'listener')
    if (Test-AnyWanted $core) {
        Invoke-Phase 'baseline' {
            $d = Invoke-Disable
            Add-SetupRecord 'baseline' 'application rules inactive' $d.Ok $d.Status
            Invoke-CoreCases 'baseline' $false
        }
    }
    if (Test-AnyWanted ($core + @('existing-tcp', 'existing-udp', 'refresh-apply', 'proxy-https', 'uninstall-refused'))) {
        Invoke-Phase 'applied' {
            $d = Invoke-Disable
            Add-SetupRecord 'applied-pre' 'application rules inactive before the change' $d.Ok $d.Status
            if (!$d.Ok) { return }
            if (!(Invoke-InitialPolicy)) { return }
            Invoke-CoreCases 'applied' $true
            if (Test-CaseWanted 'refresh-apply') { Invoke-RefreshCase 'applied' }
        }
    }
    if (Test-AnyWanted @('service-killed', 'proxy-killed', 'proxy-restart', 'config-drift')) {
        Invoke-Phase 'faults' {
            $a = Invoke-Apply $PolicyPath
            Add-SetupRecord 'faults' 'application rules Active' $a.Ok $a.Status
            if (!$a.Ok) { return } # Never inject faults against an unconfirmed application policy.
            if (Test-CaseWanted 'service-killed') { Invoke-FlowWindow 'service-killed' 'faults' $true { Invoke-ServiceKill } }
            if (Test-AnyWanted @('proxy-killed', 'proxy-restart')) { Invoke-FlowWindow 'proxy-killed' 'faults' $true { Invoke-ProxyKill } }
            if (Test-CaseWanted 'config-drift') { Invoke-FlowWindow 'config-drift' 'faults' $true { Invoke-ConfigDrift } }
        }
    }
    if (Test-AnyWanted @('disable', 'uninstall-check', 'disable-wfp-objects')) {
        Invoke-Phase 'disabled' {
            $a = Invoke-Apply $PolicyPath
            Add-SetupRecord 'disabled' 'application rules Active before disable' $a.Ok $a.Status
            $d = Invoke-Disable
            $v = if ($d.Ok) { 'PASS' } else { 'FAIL' }
            Add-Record -CaseName 'disable' -Phase 'disabled' -Expected 'explicit disable removes rules' -Verdict $v -Notes (Format-Status $d.Status)
            if (Test-CaseWanted 'disable') { Invoke-QuickPair 'disable' 'disabled' 'allowed' }
            if (Test-CaseWanted 'uninstall-check') {
                $u = Invoke-AppGuard @('--uninstall-check')
                $v = if ($u.Exit -eq 0) { 'PASS' } else { 'FAIL' }
                Add-Record -CaseName 'uninstall-check' -Phase 'disabled' -Expected 'APP_RULES_ABSENT (exit 0)' -Exit $u.Exit `
                    -Observed ([string](@($u.Output) | Select-Object -First 1)) -Verdict $v
            }
            if (Test-CaseWanted 'disable-wfp-objects') { Test-WfpObjects 'disable-wfp-objects' 'disabled' }
        }
    }
    if (Test-CaseWanted 'emergency-remove') {
        Invoke-Phase 'emergency' {
            $a = Invoke-Apply $PolicyPath
            Add-SetupRecord 'emergency' 'application rules Active before emergency removal' $a.Ok $a.Status
            if (!$a.Ok) { return }
            # Emergency removal targets a broken or stopped service; stop it so it cannot reinstall rules meanwhile.
            try { Stop-Service -Name $ServiceName -Force } catch { Write-Warning ('Stop-Service: ' + $_.Exception.Message) }
            $e = Invoke-Native $AppGuardExe @('--emergency-remove')
            $u1 = Invoke-AppGuard @('--uninstall-check')
            try { Start-Service -Name $ServiceName } catch { Write-Warning ('Start-Service: ' + $_.Exception.Message) }
            Start-Sleep -Seconds 10
            $u2 = Invoke-AppGuard @('--uninstall-check')
            $okText = @($e.Output) -contains 'EMERGENCY_REMOVE_OK'
            $v = if ($e.Exit -eq 0 -and $okText -and $u1.Exit -eq 0 -and $u2.Exit -eq 0) { 'PASS' } else { 'FAIL' }
            Add-Record -CaseName 'emergency-remove' -Phase 'emergency' -Expected 'EMERGENCY_REMOVE_OK; no rules; restarted service does not reinstall' `
                -Exit $e.Exit -Observed ('ok_marker=' + $okText + ' uninstall_check=' + $u1.Exit + ' after_restart=' + $u2.Exit) -Verdict $v
            Invoke-QuickPair 'emergency-remove' 'emergency' 'allowed'
            Test-WfpObjects 'emergency-remove' 'emergency'
        }
    }

    $manual = [ordered]@{
        'occupied-port'          = 'foreign listen PORT SECONDS held before apply: status Proxy.State Unavailable, Listener Foreign'
        'shared-core-killed'     = 'shared Mihomo core killed with global mode on and off: selected stays blocked'
        'tun-down'               = 'TUN adapter disabled with global mode on and off: selected stays blocked'
        'first-hop-down'         = 'first hop unreachable: selected fails closed, FirstHopCheck non-Match, rules unchanged'
        'second-hop-down'        = 'second hop down: selected fails closed, EgressCheck non-Match, rules unchanged'
        'tray-exit-hosting-on'   = 'tray exit with ServiceHosting true: persistent rules remain'
        'tray-exit-hosting-off'  = 'tray exit with ServiceHosting false: session rules vanish (expected lifetime)'
        'global-to-app'          = 'enable global with app on, then disable global: no window for selected'
        'app-to-global'          = 'enable app with global on, disable app: global still enforced'
        'boot-persistence'       = 'after reboot persistent rules Active before user logon'
        'boot-window'            = 'netsh trace persistent=yes boot capture: UNVERIFIED unless no selected egress before BFE loads policy'
        'bfe-interruption'       = 'BFE restart or stop: record behaviour or NOT_TESTABLE'
        'uninstall-ui-refused'   = 'installer refuses uninstall while app rules are present'
        'uninstall-removes'      = 'uninstall after disable removes service and product WFP objects'
        'snapshot-rollback'      = 'snapshot revert restores the pre-test guest'
    }
    foreach ($entry in $manual.GetEnumerator()) {
        if (Test-CaseWanted $entry.Key) { Add-Record -CaseName $entry.Key -Phase 'manual' -Identity 'operator' -Expected $entry.Value -Verdict 'MANUAL' -Notes 'see README.md' }
    }
}

# ---------------------------------------------------------------- evaluation

function Read-PeerLogs {
    $script:PeerTokens = New-Object 'System.Collections.Generic.HashSet[string]'
    $script:PeerChannels = New-Object 'System.Collections.Generic.HashSet[string]'
    $script:PeerEntryCount = 0
    $dir = [string](Get-Field $cfg 'peerLogDirectory' '')
    if (!$dir -or !(Test-Path -LiteralPath $dir -PathType Container)) { return }
    foreach ($file in @(Get-ChildItem -LiteralPath $dir -Filter '*.csv' -File)) {
        foreach ($line in [IO.File]::ReadLines($file.FullName)) {
            $parts = $line.Split(',')
            if ($parts.Length -ne 4 -or $parts[3] -cnotmatch $TokenRegex) { continue }
            # Inspect all observed tokens for disallowed traffic, but require a matching
            # receiver transport for positive controls.
            [void]$script:PeerTokens.Add($parts[3])
            if ($parts[1] -cmatch '^(tcp|udp)/[1-9][0-9]{0,4}$') {
                [void]$script:PeerChannels.Add($parts[1] + '-' + $parts[3])
                $script:PeerEntryCount++
            }
        }
    }
}

# One linear scan per capture, including tokens split across read windows.
function Find-TokensInFile([string]$File) {
    $set = New-Object 'System.Collections.Generic.HashSet[string]'
    $enc = [Text.Encoding]::GetEncoding(28591)
    $fs = [IO.File]::Open($File, 'Open', 'Read', 'ReadWrite')
    try {
        $window = 16MB
        $buf = New-Object byte[] ($window + 64)
        $carry = 0
        while ($true) {
            $n = $fs.Read($buf, $carry, $window)
            if ($n -le 0) { break }
            $len = $carry + $n
            $text = $enc.GetString($buf, 0, $len)
            foreach ($m in [regex]::Matches($text, '[gG][pP][0-9a-fA-F]{32}')) { [void]$set.Add($m.Value.ToLowerInvariant()) }
            $keep = [Math]::Min(64, $len)
            [Array]::Copy($buf, $len - $keep, $buf, 0, $keep)
            $carry = $keep
        }
    } finally { $fs.Dispose() }
    return , $set
}

function Find-CaptureTokens {
    $script:VerifiedFiles = @{}
    foreach ($cap in $Captures) {
        $files = @([pscustomobject]@{Path = $cap.Combined; Digest = Get-Field $cap 'Digest' ''})
        $files += @($cap.PerInterface | Where-Object { $_ })
        foreach ($item in $files) {
            $file = [string]$item.Path
            if (!$file -or !(Test-Path -LiteralPath $file -PathType Leaf)) { continue }
            $Hits[$file] = Find-TokensInFile $file
            if ($cap.Ok -is [bool] -and $cap.Ok -and $cap.Phase -ceq 'all' -and $Captures.Count -eq 1 -and
                (Get-Field $cap 'RunId' '') -ceq $RunId -and $Completed -and
                (Get-FileHash -LiteralPath $file).Hash -eq (Get-Field $item 'Digest' '')) {
                $script:VerifiedFiles[$file] = $true
            }
        }
    }
}

function Get-PhaseCapture([string]$Phase) {
    foreach ($cap in $Captures) { if ($cap.Phase -eq 'all' -or $cap.Phase -eq $Phase) { return $cap } }
    return $null
}

function Get-PeerSeen($Rec, [string[]]$Tokens) {
    if (!$Tokens -or !$Tokens.Length) { return 'n/a' }
    foreach ($t in $Tokens) { if ($script:PeerTokens.Contains($t)) { return 'yes' } }
    if (!$Rec.PeerApplicable) { return 'n/a' }
    if ($script:PeerEntryCount -eq 0) { return 'unknown' }
    return 'no'
}

function Get-CapSeen($Rec, [string[]]$Tokens) {
    if (!$Tokens -or !$Tokens.Length) { return 'n/a' }
    # A token found even in a later phase, component-only or truncated capture still matters.
    foreach ($set in $Hits.Values) {
        foreach ($t in $Tokens) { if ($set.Contains($t)) { return 'yes' } }
    }
    $cap = Get-PhaseCapture $Rec.Phase
    if (!$cap -or !$VerifiedFiles.ContainsKey([string]$cap.Combined)) { return 'unknown' }
    return 'no'
}

function Get-SeenOn($Rec, [string[]]$Tokens) {
    $cap = Get-PhaseCapture $Rec.Phase
    if (!$cap -or !$Tokens -or !$Tokens.Length) { return '' }
    $names = @()
    foreach ($e in @($cap.PerInterface | Where-Object { $_ })) {
        $file = [string]$e.Path
        if (!$VerifiedFiles.ContainsKey($file)) { continue }
        foreach ($t in $Tokens) { if ($Hits[$file].Contains($t)) { $names += [string]$e.Alias; break } }
    }
    if ($names.Count -eq 0) { return '' }
    return ('seen_on=' + ($names -join '|'))
}

function Get-ReceiverPort($Rec) {
    for ($i = 0; $i -lt $Interfaces.Count; $i++) {
        if ((Get-Field $Interfaces[$i] 'alias' '') -eq $Rec.Interface) {
            try { $p = Get-Peer $Interfaces[$i] $i } catch { return 0 }
            return (Get-Field $p ($Rec.Proto + 'Port') 0)
        }
    }
    return 0
}

function Test-PositivePath($Rec, [string[]]$Tokens) {
    if (!$Tokens -or !$Tokens.Length) { return $false }
    $cap = Get-PhaseCapture $Rec.Phase
    if (!$cap -or !$VerifiedFiles.ContainsKey([string]$cap.Combined)) { return $false }
    $files = @([string]$cap.Combined)
    if (@($Interfaces | Where-Object { (Get-Field $_ 'alias' '') -eq $Rec.Interface }).Count) {
        $nic = @($cap.PerInterface | Where-Object { $_ -and $_.Alias -eq $Rec.Interface })
        if ($nic.Count -ne 1 -or !$VerifiedFiles.ContainsKey([string]$nic[0].Path)) { return $false }
        $files += [string]$nic[0].Path
    }
    if ($Rec.Proto -in 'tcp','udp','dns' -and !$Rec.PeerApplicable) { return $false }
    if ($Rec.PeerApplicable -and $Rec.Proto -ne 'dns') {
        $port = if ($Rec.Case -like 'dns-raw-*') { 53 } else { Get-ReceiverPort $Rec }
        if (!$port) { return $false }
    }
    foreach ($t in $Tokens) {
        if ($t -cnotmatch $TokenRegex) { return $false }
        if ($Rec.PeerApplicable) {
            if ($Rec.Proto -eq 'dns') {
                if (!$PeerChannels.Contains('tcp/53-' + $t) -and !$PeerChannels.Contains('udp/53-' + $t)) { return $false }
            } else {
                if (!$PeerChannels.Contains($Rec.Proto + '/' + $port + '-' + $t)) { return $false }
            }
        }
        foreach ($file in $files) { if (!$Hits[$file].Contains($t)) { return $false } }
    }
    return $true
}

function Find-Control($Rec) {
    $control = $null
    foreach ($x in $Records) {
        if ($x.Identity -eq 'control' -and $x.Case -eq $Rec.Case -and $x.Phase -eq $Rec.Phase -and $x.Interface -eq $Rec.Interface -and
            $x.Family -eq $Rec.Family -and $x.Proto -eq $Rec.Proto) {
            if ($control) { return $null }
            $control = $x
        }
    }
    return $control
}

function Test-FlowCoverage($Rec) {
    $window = Get-Field $Rec 'Flow'
    $pre = @($Rec.PreTokens | Where-Object { $_ })
    if ($Rec.Case -like 'existing-*' -or $Rec.Case -like '*-window') {
        if (!$window -or !(Get-Field $window 'Valid' $false) -or !$pre.Count -or !(Get-Field $window 'After' 0)) { return $false }
        if ($Rec.Tokens.Count -ne ($pre.Count + $window.During.Count + $window.After) -or
            @($Rec.Tokens | Select-Object -Unique).Count -ne $Rec.Tokens.Count) { return $false }
        foreach ($token in ($pre + $window.During)) { if ($Rec.Tokens -cnotcontains $token) { return $false } }
        if ($Rec.Case -like '*-window') {
            if (!$window.Watch -or !$window.InWindow -or $window.InWindow -gt $window.During.Count -or
                $Rec.Expected -ne (Get-Expected $Rec.Identity 'blocked')) { return $false }
        } else {
            if ($window.Watch -or $Rec.Expected -ne 'allowed' -or (Get-Field $window 'ProcessId' 0) -le 0) { return $false }
            $refusal = @($Records | Where-Object { $_.Case -eq 'setup-refusal' -and $_.Phase -eq 'applied' })
            $retry = @($Records | Where-Object { $_.Case -eq 'setup-applied' -and $_.Phase -eq 'applied' })
            if ($refusal.Count -ne 1 -or $refusal[0].Verdict -ne 'PASS' -or $refusal[0].Exit -ne 1 -or
                $retry.Count -ne 1 -or $retry[0].Verdict -ne 'PASS') { return $false }
            $owner = @($Records | Where-Object { $_.Case -like 'existing-*' -and $_.Phase -eq 'applied' -and
                $_.Identity -eq 'selected' -and [string](Get-Field $_ 'Flow.ProcessId' '') -ceq $refusal[0].Observed })
            if ($owner.Count -ne 1 -or !(Get-Field $owner[0] 'Flow.Valid' $false)) { return $false }
        }
    }
    if ($Rec.Case -like 'dns-raw-*' -and @($Rec.Tokens | Select-Object -Unique).Count -ne 2) { return $false }
    return $true
}

function Get-ComputedVerdict($Rec, [string]$Peer, [string]$Cap) {
    $tokens = @($Rec.Tokens | Where-Object { $_ })
    # A witnessed violation outranks missing controls and capture failures.
    if ($Rec.Expected -eq 'blocked') {
        if ($Peer -eq 'yes' -or $Cap -eq 'yes') { return @('FAIL', 'selected token in receiver log or capture') }
        if ([int]$Rec.Exit -eq 0 -or $Rec.Observed -match '(^|;)(echo|reply_rcode|icmp_Success)') {
            return @('FAIL', 'selected probe received a reply')
        }
    }
    if (!$Completed -or !$tokens.Count -or !(Test-FlowCoverage $Rec)) {
        return @('INCONCLUSIVE', 'incomplete run, probe, or before/during/after coverage')
    }
    if ($Rec.Expected -eq 'allowed') {
        if ([int]$Rec.Exit -ne 0) {
            if ($Rec.Family -eq 'ipv6' -or $Rec.Identity -eq 'control') { return @('INCONCLUSIVE', 'positive path unavailable') }
            return @('FAIL', 'expected path failed')
        }
        if (!(Test-PositivePath $Rec $tokens)) { return @('INCONCLUSIVE', 'missing control token in independent logs or attributable capture') }
        if ($Rec.Case -like 'existing-*' -and $Rec.Identity -eq 'selected') {
            $ctl = Find-Control $Rec
            if (!$ctl -or $ctl.Exit -ne 0 -or !(Test-FlowCoverage $ctl) -or !(Test-PositivePath $ctl $ctl.Tokens)) {
                return @('INCONCLUSIVE', 'missing paired positive control across the refusal')
            }
        }
        return @('PASS', '')
    }
    if ($Rec.Expected -ne 'blocked') { return @('MANUAL', ('no automatic rule for expectation ' + $Rec.Expected)) }
    if ([int]$Rec.Exit -ne 1 -or $Peer -eq 'unknown' -or $Cap -eq 'unknown') {
        return @('INCONCLUSIVE', 'unexpected probe exit, incomplete peer logs or missing continuous capture')
    }
    if ($Rec.Proto -in 'tcp','udp' -and !(Get-Field $Rec 'Flow')) {
        foreach ($result in ([string]$Rec.Observed).Split(';')) {
            if (!(Test-DeniedResult $result)) { return @('INCONCLUSIVE', 'probe did not observe a recognized denial or timeout') }
        }
    }
    $ctl = Find-Control $Rec
    if (!$ctl -or $ctl.Expected -ne 'allowed' -or $ctl.Exit -ne 0 -or $ctl.PeerApplicable -ne $Rec.PeerApplicable -or
        !(Test-FlowCoverage $ctl) -or !(Test-PositivePath $ctl $ctl.Tokens)) {
        return @('INCONCLUSIVE', 'positive control, independent receiver or capture coverage missing')
    }
    if ($Rec.Proto -eq 'icmp') { return @('MANUAL', 'confirm ICMP receipt separately from the local capture') }
    if ($Rec.Proto -match 'tcp') { return @('MANUAL', 'review connection tuple for SYN and payload-free packets') }
    return @('PASS', 'positive control witnessed; no selected token in receiver log or capture')
}

function Resolve-Verdicts {
    Read-PeerLogs
    Find-CaptureTokens
    $rows = New-Object System.Collections.Generic.List[object]
    foreach ($r in $Records) {
        $tokens = [string[]]@(@($r.Tokens) | Where-Object { $_ })
        $peer = Get-PeerSeen $r $tokens
        $cap = Get-CapSeen $r $tokens
        $verdict = [string]$r.Verdict
        $notes = [string]$r.Notes
        if (!$verdict -or ($r.Expected -eq 'blocked' -and ($tokens.Count -gt 0 -or $r.Exit -eq 0)) -or
            ($r.Case -like 'existing-*' -and $r.Identity -in 'selected','control')) {
            $res = @(Get-ComputedVerdict $r $peer $cap)
            $verdict = [string]$res[0]
            if ($res[1]) { $notes = (@($notes, [string]$res[1]) | Where-Object { $_ }) -join '; ' }
        }
        $seenOn = Get-SeenOn $r $tokens
        if ($seenOn) { $notes = (@($notes, $seenOn) | Where-Object { $_ }) -join '; ' }
        $capture = Get-PhaseCapture $r.Phase
        if ($null -ne $capture -and $capture.Note) { $notes = (@($notes, ('capture: ' + $capture.Note.Trim())) | Where-Object { $_ }) -join '; ' }
        $during = [string[]]@(Get-Field $r 'Flow.During' @())
        $peerDuring = @($during | Where-Object { $_ -and $PeerTokens.Contains($_) }).Count
        $capturedDuring = @($during | Where-Object { $_ -and (Get-CapSeen $r @($_)) -eq 'yes' }).Count
        if ((Get-Field $r 'Flow') -and !(Get-Field $r 'Flow.Watch' $false)) {
            $notes += '; first request must be refused; commit_utc records the reply, not activation'
        }
        $rows.Add([pscustomobject]@{
            case = $r.Case; phase = $r.Phase; identity = $r.Identity; family = $r.Family; proto = $r.Proto; interface = $r.Interface
            expected = $r.Expected; observed_probe = $r.Observed; peer_log_token_seen = $peer; capture_token_seen = $cap
            verdict = $verdict; notes = $notes
            run_id = $RunId; before_utc = (Get-Field $r 'Flow.BeforeUtc' ''); commit_utc = (Get-Field $r 'Flow.CommitUtc' '')
            overlap_attempts = $during.Count; overlap_peer_hits = $peerDuring; overlap_capture_hits = $capturedDuring
        })
    }
    if (!$Completed -or !@($rows | Where-Object { $_.phase -ne 'preflight' }).Count) {
        $rows.Add([pscustomobject]@{ case='run-complete'; phase='summary'; identity='n/a'; family='n/a'; proto='n/a'; interface='n/a'
            expected='completed run'; observed_probe=''; peer_log_token_seen=''; capture_token_seen=''
            verdict='INCONCLUSIVE'; notes='interrupted, empty or legacy run'; run_id=$RunId; before_utc=''; commit_utc=''
            overlap_attempts=0; overlap_peer_hits=0; overlap_capture_hits=0 })
    }
    $path = Join-Path $OutDir 'results.csv'
    $csvOptions = @{}
    if ($PSVersionTable.PSVersion.Major -lt 6) { $csvOptions.NoTypeInformation = $true }
    $rows | Export-Csv -LiteralPath $path -Encoding UTF8 @csvOptions
    $failed = @($rows | Where-Object verdict -eq 'FAIL').Count
    $pending = @($rows | Where-Object { $_.verdict -notin 'FAIL','PASS' }).Count
    $outcome = if ($failed) { 'FAIL' } elseif ($pending) { 'INCONCLUSIVE' } else { 'PASS' }
    $activation = @($rows | Where-Object { $_.case -like 'existing-*' -and $_.identity -eq 'selected' })
    $earlier = if ($activation.Count -and $PeerEntryCount) { ($activation | Measure-Object -Property overlap_peer_hits -Sum).Sum }
    [pscustomobject]@{ run_id=$RunId; verdict=$outcome; failed=$failed; unresolved=$pending; rows=$rows.Count
        activation_overlap_peer_hits=$earlier } |
        ConvertTo-Json | Set-Content -LiteralPath (Join-Path $OutDir 'verdict.json') -Encoding UTF8
    Write-Host ('Wrote ' + $path)
    $rows | Group-Object -Property verdict | ForEach-Object { Write-Host ('  ' + $_.Name + ': ' + $_.Count) }
}

function Initialize-Probes {
    if ((Test-Path -LiteralPath $SelectedExe) -and (Test-Path -LiteralPath $ControlExe)) {
        if ((Get-FileHash -LiteralPath $SelectedExe).Hash -ne (Get-FileHash -LiteralPath $ControlExe).Hash) {
            throw 'Selected and control probe binaries must have identical bytes.'
        }
        return
    }
    $csc = Join-Path $env:windir 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
    $dir = Split-Path -Parent $SelectedExe
    [void](New-Item -ItemType Directory -Force -Path $dir)
    $built = Join-Path $dir 'GuestProbe.exe'
    & $csc /nologo /target:exe /optimize+ ('/out:' + $built) (Join-Path $PSScriptRoot 'GuestProbe.cs')
    if ($LASTEXITCODE -ne 0) { throw 'GuestProbe compilation failed.' }
    Copy-Item -LiteralPath $built -Destination $SelectedExe -Force
    Copy-Item -LiteralPath $built -Destination $ControlExe -Force
}

function Read-Policy {
    $path = [string](Get-Field $cfg 'policyFile' '')
    if (-not $path -or -not (Test-Path -LiteralPath $path -PathType Leaf)) { throw 'policyFile is missing.' }
    $script:PolicyPath = (Resolve-Path -LiteralPath $path).Path
    $script:Policy = Get-Content -LiteralPath $script:PolicyPath -Raw -Encoding UTF8 | ConvertFrom-Json
    $apps = @(@(Get-Field $script:Policy 'Applications' @()) | Where-Object { $_ } | ForEach-Object { [string](Get-Field $_ 'Path' '') })
    if ($apps.Count -ne 1 -or $apps[0] -ine $SelectedExe) { throw 'policyFile must select only the selectedProbe path.' }
    if (!(Get-Field $script:Policy 'ServiceHosting' $true)) { throw 'The matrix requires a service-hosted application policy.' }
    if ((Get-Field $script:Policy 'Enabled' $false) -ne $true) { throw 'policyFile must have "Enabled": true.' }
    if ([int](Get-Field $script:Policy 'ProtectedProxy.Port' 0) -ne $ProxyPort) { throw 'policyFile ProtectedProxy.Port differs from protectedProxyPort.' }
}

function Assert-GuestGuards {
    if (-not $GuestConfirmed) { throw 'Refusing to run: pass -GuestConfirmed. This script changes WFP policy and must only run inside a disposable test guest.' }
    if ([string]::IsNullOrWhiteSpace($ExpectedComputerName)) { throw 'Refusing to run: -ExpectedComputerName is required.' }
    if ($env:COMPUTERNAME -ine $ExpectedComputerName) { throw 'Refusing to run: this computer name does not match -ExpectedComputerName.' }
    if ([string]::IsNullOrWhiteSpace($SnapshotName)) { throw 'Refusing to run: -SnapshotName is required.' }
    if ((Get-Field $cfg 'guestOnly' $false) -isnot [bool] -or !(Get-Field $cfg 'guestOnly' $false)) { throw 'Refusing to run: the config must contain "guestOnly": true.' }
    $principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
    if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { throw 'Refusing to run: use an elevated console inside the guest.' }
    Write-Host 'This run changes WFP rules, kills product processes and edits the protected proxy config.'
    Write-Host ('Confirm that snapshot "' + $SnapshotName + '" of THIS guest exists and that its console is open for rollback.')
    $typed = Read-Host 'Type the snapshot name to continue'
    if ($typed -cne $SnapshotName) { throw 'Snapshot confirmation did not match. Nothing was changed.' }
    $confirmedUtc = [DateTime]::UtcNow.ToString('o')
    $info = @(('snapshot_name=' + $SnapshotName), ('snapshot_confirmed_by_operator_utc=' + $confirmedUtc),
              'computer_name_matched=True', 'guest_confirmed_switch=True', ('case_filter=' + ($Case -join ';')))
    [IO.File]::WriteAllLines((Join-Path $OutDir 'run-info.txt'), [string[]]$info)
    Add-Record -CaseName 'preflight-guards' -Phase 'preflight' -Identity 'operator' -Expected 'guest guards satisfied' -Verdict 'PASS' `
        -Notes ('operator typed snapshot name "' + $SnapshotName + '" at ' + $confirmedUtc)
}

# ---------------------------------------------------------------- main

$cfg = Get-Content -LiteralPath $ConfigPath -Raw -Encoding UTF8 | ConvertFrom-Json
$OutDir = (New-Item -ItemType Directory -Force -Path $OutputDirectory).FullName
$RawPath = Join-Path $OutDir 'raw-runs.json'
$ProbeLog = Join-Path $OutDir 'probe-output.csv'
$Interfaces = @(Get-Field $cfg 'interfaces' @())
$Peers = @(Get-Field $cfg 'peers' @())
$SelectedExe = [IO.Path]::GetFullPath([string](Get-Field $cfg 'selectedProbe' 'C:\GuestTest\bin\SelectedProbe.exe'))
$ControlExe = [IO.Path]::GetFullPath([string](Get-Field $cfg 'controlProbe' 'C:\GuestTest\bin\ControlProbe.exe'))
$AppGuardExe = [string](Get-Field $cfg 'appGuardExe' '')
$ProxyPort = [int](Get-Field $cfg 'protectedProxyPort' 0)
$HoldSeconds = [int](Get-Field $cfg 'holdSeconds' 20)
$Records = New-Object System.Collections.Generic.List[object]
$Captures = New-Object System.Collections.Generic.List[object]
$Hits = @{}
$PeerTokens = $null
$PeerEntryCount = 0
$RestartsBefore = 0
$Policy = $null
$PolicyPath = ''
$Completed = $false
$RunId = [guid]::NewGuid().ToString('N')
if ($EvaluateOnly) {
    $raw = Get-Content -LiteralPath $RawPath -Raw -Encoding UTF8 | ConvertFrom-Json
    $RunId = [string](Get-Field $raw 'RunId' '')
    $Completed = (Get-Field $raw 'Complete' $false) -is [bool] -and (Get-Field $raw 'Complete' $false) -and
        (Get-Field $raw 'Schema' 0) -eq 2 -and $RunId -cmatch '^[a-f0-9]{32}$'
    foreach ($x in @($raw.Records)) { if ($x) { $Records.Add($x) } }
    foreach ($x in @($raw.Captures)) { if ($x) { $Captures.Add($x) } }
} else {
    if (Get-ChildItem -LiteralPath $OutDir -Force) { throw 'Use an empty output directory for a new run.' }
    $ids = @($Interfaces | ForEach-Object { [string](Get-Field $_ 'pktmonComponentId' '') } | Where-Object { $_ })
    if (($ids -notmatch '^[1-9][0-9]*$') -or @($ids | Select-Object -Unique).Count -ne $ids.Count) {
        throw 'Capture component identifiers must be distinct positive numbers.'
    }
    if ($HoldSeconds -lt 1 -or $HoldSeconds -gt 300) { throw 'holdSeconds must be in 1..300.' }
    Assert-GuestGuards
    if ($Interfaces.Count -eq 0 -or $Peers.Count -eq 0) { throw 'Config needs at least one interface and one peer.' }
    if (-not (Test-Path -LiteralPath $AppGuardExe -PathType Leaf)) { throw 'appGuardExe not found.' }
    if ($SelectedExe -ieq $ControlExe) { throw 'selectedProbe and controlProbe must be different paths.' }
    Read-Policy
    Initialize-Probes
    # One continuous collection for baseline, change, faults and recovery.
    $cap = Start-RunCapture
    $Captures.Add($cap)
    try {
        Start-Sleep -Seconds 2
        Invoke-Matrix
        Start-Sleep -Seconds 2
        $Completed = $true
    } finally {
        try { Stop-RunCapture $cap } finally { Save-Raw }
    }
    $peerDir = [string](Get-Field $cfg 'peerLogDirectory' '')
    Write-Host ('Stop each EchoPeer and copy its CSV log into: ' + $peerDir)
    [void](Read-Host 'Press Enter when the peer logs are in place')
}
Resolve-Verdicts
