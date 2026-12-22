#Requires -Version 5.1
<#
.SYNOPSIS
Run the reviewed finite TLA+ models and the expected-failure controls.
.DESCRIPTION
Use Java 17 and the pinned release of tla2tools.jar. No downloads, WFP,
controller, registry or administrator access. Supply a private output
directory per invocation. Only the current invocation's summary is valid.
#>
[CmdletBinding()]
param(
    [string]$JavaPath = 'java.exe',
    [Parameter(Mandatory = $true)][string]$TlaJar,
    [Parameter(Mandatory = $true)][string]$OutputDirectory,
    [string]$JarSha256,
    [ValidateRange(10,1800)][int]$TimeoutSeconds = 120
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$utf8 = [Text.UTF8Encoding]::new($false)
$root = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutputDirectory)
[void][IO.Directory]::CreateDirectory($root)
$run = 'tlc-' + [guid]::NewGuid().ToString('N')
$runRoot = Join-Path $root $run
[void][IO.Directory]::CreateDirectory($runRoot)
$summary = [ordered]@{
    success=$false; run=$run; toolSha256=''; modelCount=0; negativeCount=0; results=@()
}
function Save-Summary {
    $json = $summary | ConvertTo-Json -Depth 8
    [IO.File]::WriteAllText((Join-Path $root 'summary.json'), $json, $utf8)
}
# Invalidate any previous success, including on a bad tool path or digest.
Save-Summary
$map = Join-Path $PSScriptRoot 'Cases.psd1'
$plan = Import-PowerShellDataFile -LiteralPath $map
$summary.mapSha256 = (Get-FileHash -LiteralPath $map).Hash
$summary.runnerSha256 = (Get-FileHash -LiteralPath $PSCommandPath).Hash
$pin = $plan.JarSha256
if ($JarSha256 -and $JarSha256 -ine $pin) { throw 'This runner accepts only the reviewed TLC release.' }
$java = (Get-Command -Name $JavaPath -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source
$jar = (Get-Item -LiteralPath $TlaJar -ErrorAction Stop).FullName
if ($jar.Contains([string][IO.Path]::PathSeparator)) { throw 'Multiple Java classpath entries are not allowed.' }
$digest = (Get-FileHash -LiteralPath $jar -Algorithm SHA256).Hash
if ($digest -ine $pin) { throw "Unexpected TLC SHA-256: $digest" }
$summary.toolSha256 = $digest

$models = $plan.Models
if ($models.Count -ne 4 -or $plan.Controls.Count -ne 11) { throw 'Incomplete model or fault list.' }
$cases = @(
    foreach ($name in $models) {
        [pscustomobject]@{ model=$name; id=$name; obligation='all'; status=0 }
    }
    foreach ($item in $plan.Controls) { [pscustomobject]$item }
)
if (@($cases | Group-Object id).Count -ne $cases.Count) { throw 'Duplicate model or control IDs.' }

# Copy inputs once, then use the exact same model for both positive and
# negative runs. The sole mutation is the cfg's Fault assignment.
foreach ($name in $models) {
    foreach ($ext in 'cfg','tla') {
        Copy-Item -LiteralPath (Join-Path $PSScriptRoot "$name.$ext") -Destination $runRoot
    }
}
foreach ($case in $cases) {
    $name = $case.model
    $id = $case.id
    $cfg = [IO.File]::ReadAllText((Join-Path $runRoot "$name.cfg"))
    $control = 'CONSTANT Fault = "NONE"'
    if ([regex]::Matches($cfg, [regex]::Escape($control)).Count -ne 1) { throw "$name.cfg: missing fault selector" }
    if ($case.status -ne 0) {
        $cfg = $cfg.Replace($control, ('CONSTANT Fault = "' + $id + '"'))
        [IO.File]::WriteAllText((Join-Path $runRoot "$id.cfg"), $cfg, $utf8)
    }

    $stdout = Join-Path $runRoot "$id.log"
    $stderr = Join-Path $runRoot "$id.err"
    $parameters = @{
        FilePath=$java; WorkingDirectory=$runRoot; PassThru=$true
        ArgumentList=@('-XX:+UseParallelGC','-Xmx512m','-cp',('"' + $jar + '"'),'tlc2.TLC',
                       '-workers','1','-fp','0','-noGenerateSpecTE','-metadir',"states-$id",
                       '-config',"$id.cfg",$name)
        RedirectStandardOutput=$stdout; RedirectStandardError=$stderr
    }
    if ($env:OS -eq 'Windows_NT') { $parameters.WindowStyle = 'Hidden' }
    $process = Start-Process @parameters
    try {
        # Windows PowerShell 5.1 otherwise discards the handle on exit,
        # leaving ExitCode empty even after a successful WaitForExit.
        $null = $process.Handle
        if (!$process.WaitForExit($TimeoutSeconds * 1000)) {
            $process.Kill()
            $process.WaitForExit()
            throw "TLC $id timed out. No verdict."
        }
        $process.WaitForExit()
        $exitCode = $process.ExitCode
    } finally {
        $process.Dispose()
    }

    $log = [IO.File]::ReadAllText($stdout)
    $states = [regex]::Match($log, '(?m)^([0-9,]+) states generated, ([0-9,]+) distinct states found, ([0-9,]+) states left on queue\.')
    $distinct = [int64]($states.Groups[2].Value.Replace(',', ''))
    $ok = $states.Success -and $distinct -gt 1 -and $exitCode -eq $case.status
    $trace = ''
    $steps = @()
    if ($case.status -eq 0) {
        $expected = 'PASS'
        $ok = $ok -and $states.Groups[3].Value -eq '0' -and
              $log.Contains('Model checking completed. No error has been found.') -and
              $log.Contains('Finished checking temporal properties') -and
              $log -cnotmatch '(?m)^Error:'
    } else {
        $expected = if ($case.status -eq 12) {
            "Invariant $($case.obligation) is violated."
        } else {
            "Temporal property $($case.obligation) was violated."
        }
        # An exception, syntax error or wrong counterexample must fail the run.
        $ok = $ok -and $log.Contains("Error: $expected") -and $log.Contains('State 1: <Initial predicate>')
        if ($case.status -eq 13) { $ok = $ok -and $log -cmatch 'Stuttering|Back to state' }
        if ($ok) {
            $trace = "$run/$id.trace.txt"
            $start = $log.IndexOf('State 1: <Initial predicate>', [StringComparison]::Ordinal)
            $body = $log.Substring($start, $states.Index - $start)
            $steps = @(foreach ($m in [regex]::Matches($body,'(?m)^State \d+: <([A-Za-z]+)(?:\(| line )')) {
                $m.Groups[1].Value
            })
            $ok = $steps -ccontains $case.action
            [IO.File]::WriteAllText((Join-Path $root $trace), $body, $utf8)
        }
    }
    $summary.results += [ordered]@{
        id=$id; model=$name; obligation=$case.obligation; expected=$expected
        verdict=$(if ($ok) {'PASS'} else {'FAIL'}); exitCode=$exitCode; distinctStates=$distinct
        trace=$trace; steps=$steps; log="$run/$id.log"; stderr="$run/$id.err"
        logSha256=(Get-FileHash -LiteralPath $stdout).Hash
        traceSha256=$(if ($trace) { (Get-FileHash -LiteralPath (Join-Path $root $trace)).Hash } else { '' })
        modelSha256=(Get-FileHash -LiteralPath (Join-Path $runRoot "$name.tla")).Hash
        configSha256=(Get-FileHash -LiteralPath (Join-Path $runRoot "$id.cfg")).Hash
    }
    if (!$ok) {
        Save-Summary
        throw "TLC $id expected $expected, exit $exitCode. See $stdout and $stderr."
    }
    if ($case.status -eq 0) { $summary.modelCount++ } else { $summary.negativeCount++ }
    Write-Output "PASS $id ($distinct distinct states, expected $expected)"
}
$summary.success = ($summary.modelCount -eq $models.Count -and $summary.results.Count -eq $cases.Count)
Save-Summary
if (!$summary.success) { throw 'Incomplete verification.' }
Write-Output "PASS $($summary.modelCount) model checks and $($summary.negativeCount) negative controls."
