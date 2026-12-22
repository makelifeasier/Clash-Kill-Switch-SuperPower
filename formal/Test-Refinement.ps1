#Requires -Version 5.1
<#
.SYNOPSIS
Cross-check TLC witnesses and corresponding implementation regression groups.
.DESCRIPTION
Evidence links for a trusted local build, not a proof of refinement. Never
executes a file from either evidence directory. Use separate input/output
directories from the same checkout and build.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory=$true)][string]$FormalDirectory,
    [Parameter(Mandatory=$true)][string]$OfflineDirectory,
    [Parameter(Mandatory=$true)][string]$OutputDirectory
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$dest = [IO.Directory]::CreateDirectory($ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutputDirectory)).FullName
$inputFormal = (Get-Item -LiteralPath $FormalDirectory).FullName
$inputOffline = (Get-Item -LiteralPath $OfflineDirectory).FullName
if ($dest -in @($inputFormal,$inputOffline)) { throw 'Use a separate output directory.' }
$summaryFile = Join-Path $dest 'summary.json'
$utf8 = [Text.UTF8Encoding]::new($false)
[IO.File]::WriteAllText($summaryFile,'{"success":false}', $utf8)
function Hash-File([string]$path) {
    (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash
}

$map = Join-Path $PSScriptRoot 'Cases.psd1'
$plan = Import-PowerShellDataFile -LiteralPath $map
$meta = Join-Path $inputFormal 'summary.json'
$summary = Get-Content -LiteralPath $meta -Raw -Encoding UTF8 | ConvertFrom-Json
if ($summary.success -isnot [bool] -or !$summary.success -or $summary.run -cnotmatch '^tlc-[0-9a-f]{32}$' -or
    $summary.toolSha256 -ine $plan.JarSha256 -or $summary.mapSha256 -cne (Hash-File $map) -or
    $summary.runnerSha256 -cne (Hash-File (Join-Path $PSScriptRoot 'Run-Verification.ps1')) -or
    $summary.modelCount -ne $plan.Models.Count -or $summary.negativeCount -ne $plan.Controls.Count -or
    $summary.results.Count -ne ($plan.Models.Count + $plan.Controls.Count)) {
    throw 'Failed, incomplete or outdated TLC summary.'
}
$runRoot = Join-Path $inputFormal $summary.run
$offlineFile = Join-Path $inputOffline 'verify-offline.json'
$offline = Get-Content -LiteralPath $offlineFile -Raw -Encoding UTF8 | ConvertFrom-Json
$verify = Get-Content -LiteralPath (Join-Path $root 'tests/Verify-Offline.ps1') -Raw -Encoding UTF8
$names = @([regex]::Matches($verify, "(?m)^Step '([^']+)' \{") | ForEach-Object { $_.Groups[1].Value })
if (!$names.Count -or $offline.Count -ne $names.Count) { throw 'Incomplete offline result set.' }
foreach ($name in $names) {
    $found = @($offline | Where-Object { $_.Step -ceq $name })
    if ($found.Count -ne 1 -or $found[0].Result -cne 'PASS') { throw "Missing, duplicate or failed step: $name" }
}

# Compare the scripts/engine actually packaged with this checkout. The
# executable is matched to the service output used by Verify-Offline.
$payload = Join-Path $inputOffline 'payload'
$hashes = [ordered]@{}
$common=@('TrayEntry.ps1','Clash-Kill-Switch.ps1','Tray.ps1','TrayView.ps1','AppProtection.ps1','DesktopIntegration.ps1',
    'ManagedCore.ps1','CoreUpdates.ps1','AppUpdates.ps1','KillSwitch.cs','MihomoGuard.ico','README.md','PRIVACY.md','LICENSE')
$built=@('MihomoAppGuard.exe','MihomoPrivacy.exe')
$extra=@('verge-mihomo.exe','managed-core.sha256','MIHOMO-LICENSE.txt','MIHOMO-NOTICE.md')
$expected=$common+$built
if(Test-Path -LiteralPath "$payload\verge-mihomo.exe"){
    $expected+=$extra
    $pin=(Get-Content -LiteralPath "$payload\managed-core.sha256" -Raw).Trim()
    if($pin -ine (Hash-File "$payload\verge-mihomo.exe")){throw 'Managed core digest mismatch.'}
}
$items=@(Get-ChildItem -LiteralPath $payload -Force)
if($items.Count -ne $expected.Count){throw 'Unexpected packaged file count.'}
foreach ($item in $items) {
    $file=$item.Name
    if($item.PSIsContainer -or $file -cnotin $expected -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)){
        throw "Unexpected payload file: $file"
    }
    $source = if ($file -in $built) { $inputOffline }
              elseif ($file -in $common) { $root }
              elseif ($file -like 'MIHOMO-*') { Join-Path $root 'core' }
              else { $null }
    $actual = Hash-File $item.FullName
    if ($source -and $actual -cne (Hash-File (Join-Path $source $file))) { throw "Built payload differs: $file" }
    $hashes[$file] = $actual
}

function Get-VerifiedCase([string]$id, [string]$model, [int]$expectedExit) {
    $rows = @($summary.results | Where-Object { $_.id -ceq $id })
    if ($rows.Count -ne 1) { throw "Missing or duplicate TLC case: $id" }
    $row = $rows[0]
    $log = Join-Path $runRoot "$id.log"
    if ($row.verdict -cne 'PASS' -or $row.exitCode -ne $expectedExit -or $row.model -cne $model -or
        $row.distinctStates -le 1 -or $row.logSha256 -cne (Hash-File $log) -or
        $row.modelSha256 -cne (Hash-File (Join-Path $PSScriptRoot "$model.tla")) -or
        $row.modelSha256 -cne (Hash-File (Join-Path $runRoot "$model.tla")) -or
        $row.configSha256 -cne (Hash-File (Join-Path $runRoot "$id.cfg"))) {
        throw "Incorrect or stale TLC evidence: $id"
    }
    return $row
}
foreach ($name in $plan.Models) {
    $row = Get-VerifiedCase $name $name 0
    if ($row.configSha256 -cne (Hash-File (Join-Path $PSScriptRoot "$name.cfg"))) { throw "Changed config: $name" }
}
$links = @(foreach ($case in $plan.Controls) {
    $id = $case.id
    $row = Get-VerifiedCase $id $case.model $case.status
    $traceFile = Join-Path $runRoot "$id.trace.txt"
    $trace = [IO.File]::ReadAllText($traceFile)
    $raw = [IO.File]::ReadAllText((Join-Path $runRoot "$id.log"))
    $cfg = [IO.File]::ReadAllText((Join-Path $PSScriptRoot ($case.model + '.cfg')))
    $expectedCfg = $cfg.Replace('CONSTANT Fault = "NONE"', ('CONSTANT Fault = "' + $id + '"'))
    $expectedError = if ($case.status -eq 12) { "Invariant $($case.obligation) is violated." }
                     else { "Temporal property $($case.obligation) was violated." }
    if (!$case.tests.Count -or $row.obligation -cne $case.obligation -or
        [IO.File]::ReadAllText((Join-Path $runRoot "$id.cfg")) -cne $expectedCfg -or
        $row.trace -cne "$($summary.run)/$id.trace.txt" -or !$raw.Contains("Error: $expectedError") -or
        $row.traceSha256 -cne (Hash-File $traceFile) -or !$raw.Contains($trace) -or
        !$trace.Contains('State 1: <Initial predicate>') -or !$trace.Contains('State 2: <') -or
        !$trace.Contains(('<' + $case.action)) -or $row.steps -cnotcontains $case.action) {
        throw "Unconfirmed witness: $id"
    }
    foreach ($step in $case.tests) {
        if ($names -cnotcontains $step) { throw "Unknown regression in $id mapping: $step" }
    }
    [ordered]@{
        id=$id; model=$case.model; obligation=$case.obligation; trace=$row.trace; traceSha256=$row.traceSha256
        steps=$row.steps; groups=$case.tests; coverage=$case.coverage; verdict='PASS'
    }
})
$report = [ordered]@{
    success=$true; count=$links.Count; run=$summary.run; links=$links
    scope='TLC witnesses linked to offline test groups. Not an implementation refinement proof.'
    formalSha256=(Hash-File $meta); offlineSha256=(Hash-File $offlineFile); payload=$hashes
    appGuardTestsSha256=(Hash-File (Join-Path $inputOffline 'AppGuardTests.exe'))
}
[IO.File]::WriteAllText($summaryFile,($report | ConvertTo-Json -Depth 8),$utf8)
Write-Output "PASS $($links.Count) counterexamples mapped to passing offline regression groups."
