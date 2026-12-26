#Requires -Version 5.1
<#
.SYNOPSIS
Check a fresh Verify-Offline output, TLC controls and optional live evidence.
No network, VM control, privilege elevation or automatic deployment.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory=$true)][string]$TlaJar,
    [Parameter(Mandatory=$true)][string]$OfflineDirectory,
    [Parameter(Mandatory=$true)][string]$OutputDirectory,
    [string]$JavaPath='java.exe',
    [string]$GuestLog,[string]$WitnessLog,[string]$PythonPath='python.exe',
    [switch]$RequirePublic,
    [string]$RcEvidenceDirectory
)
$ErrorActionPreference='Stop'
$root = Split-Path -Parent $PSScriptRoot
$out = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutputDirectory)
if(Test-Path -LiteralPath $out){throw 'Choose a new assurance directory for this run.'}
[void][IO.Directory]::CreateDirectory($out)
$summary=[ordered]@{success=$false;releaseEligible=$false;public='NOT_TESTED';rcEvidence='NOT_TESTED';checks=0;controls=0}
try {
    if ([bool]$GuestLog -ne [bool]$WitnessLog -or ($RequirePublic -and !$GuestLog)) {throw 'Both public logs are required.'}
    $image=(Get-Item -LiteralPath (Join-Path $OfflineDirectory 'setup-check.exe')).FullName
    $summary.installerSha256=(Get-FileHash -LiteralPath $image).Hash
    $recorded=(Get-Content -LiteralPath "$image.sha256" -Raw -Encoding ASCII).Trim()
    if ($recorded -ine ($summary.installerSha256+'  setup-check.exe')) {throw 'Installer no longer matches the build digest.'}
    if ($GuestLog -and !(Test-Path -LiteralPath (Join-Path $OfflineDirectory 'payload\managed-core.sha256'))) {
        throw 'The dual-VM matrix requires a complete managed-core package.'
    }
    $offline=@(Get-Content (Join-Path $OfflineDirectory 'verify-offline.json') -Raw -Encoding UTF8|ConvertFrom-Json|ForEach-Object {$_})
    if (!$offline.Count -or @($offline|Where-Object Result -cne 'PASS').Count -or
        $offline.Step -cnotcontains 'Guest evidence controls' -or $offline.Step -cnotcontains 'Build installer from whitelist payload') {
        throw 'Offline build evidence is incomplete or failed.'
    }
    $summary.offline=$offline.Count
    if ($GuestLog -or $RcEvidenceDirectory -or $PSBoundParameters.ContainsKey('PythonPath')) {
        & $PythonPath -I -B "$root\tests\public\test_activation.py" | Set-Content "$out\activation-unit.txt" -Encoding UTF8
        if ($LASTEXITCODE -ne 0) { throw 'Activation attribution unit tests failed.' }
        $summary.activationUnit='PASS'
        & $PythonPath -I -B "$root\tests\public\test_rc_review.py" | Set-Content "$out\rc-unit.txt" -Encoding UTF8
        if ($LASTEXITCODE -ne 0) { throw 'RC evidence regression tests failed.' }
        $summary.rcUnit='PASS'
    }
    & "$PSScriptRoot\Run-Verification.ps1" -TlaJar $TlaJar -JavaPath $JavaPath -OutputDirectory "$out\models"
    & "$PSScriptRoot\Test-Refinement.ps1" -FormalDirectory "$out\models" -OfflineDirectory $OfflineDirectory -OutputDirectory "$out\links"
    $models=Get-Content "$out\models\summary.json" -Encoding UTF8 -Raw|ConvertFrom-Json
    $links=Get-Content "$out\links\summary.json" -Encoding UTF8 -Raw|ConvertFrom-Json
    if(!$models.success -or !$links.success -or $links.count -ne $models.negativeCount -or $links.run -cne $models.run){throw 'TLC trace mapping failed.'}
    $summary.checks=$models.modelCount
    $summary.controls=$links.count
    if($GuestLog){
        $summary.public='INCONCLUSIVE'
        & $PythonPath -I -B "$root\tests\public\score.py" --guest $GuestLog --witness $WitnessLog --installer $image --output "$out\public.json"
        $rc=$LASTEXITCODE
        $live=Get-Content "$out\public.json" -Encoding UTF8 -Raw|ConvertFrom-Json
        if ($live.verdict -ceq 'FAIL'){$summary.public='FAIL'}
        $summary.bootVerdict=$live.bootVerdict
        if($live.bootVerdict -cne 'PASS' -or $null -eq $live.bootIP -or $live.bootIP -ne 0 -or
            $live.bootAttempts -lt 200 -or $live.bootActiveMs -le 0 -or
            $rc -ne 0 -or $live.verdict -cne 'PASS' -or $live.success -isnot [bool] -or !$live.success -or
            $live.trial -cnotmatch '^[0-9a-f]{16}$' -or $summary.installerSha256 -ine $live.installerSha256 -or
            $live.guestSha256 -ine (Get-FileHash -LiteralPath $GuestLog).Hash -or
            $live.witnessSha256 -ine (Get-FileHash -LiteralPath $WitnessLog).Hash){throw 'Live evidence failed or incomplete. Inspect public.json.'}
        $neg=& $PythonPath -I -B "$root\tests\public\test_score.py" --guest $GuestLog --witness $WitnessLog --installer $image
        if ($LASTEXITCODE -ne 0) {throw 'Evidence negative controls failed.'}
        $checked=$neg | ConvertFrom-Json
        if ($checked.success -isnot [bool] -or !$checked.success -or $checked.count -ne 66 -or
            $checked.count -ne @($checked.checks | Sort-Object -Unique).Count -or
            $live.guestSha256 -ine (Get-FileHash -LiteralPath $GuestLog).Hash -or
            $live.witnessSha256 -ine (Get-FileHash -LiteralPath $WitnessLog).Hash) {
            throw 'Public evidence or control list changed.'
        }
        $neg | Set-Content "$out\evidence-controls.json" -Encoding UTF8
        $summary.bootAttempts=$live.bootAttempts
        $summary.bootIP=$live.bootIP
        $summary.evidenceControls=$checked.count
        $summary.public='PASS'
    }
    if ($RcEvidenceDirectory) {
        $summary.rcEvidence='INCONCLUSIVE'
        $service=Join-Path $OfflineDirectory 'payload\MihomoAppGuard.exe'
        $result=Join-Path $out 'rc-evidence.json'
        & $PythonPath -I -B "$root\tests\public\rc_review.py" --evidence $RcEvidenceDirectory --installer $image --service $service --output $result
        $rc=$LASTEXITCODE
        $rcReport=Get-Content -LiteralPath $result -Raw -Encoding UTF8 | ConvertFrom-Json
        $summary.rcEvidenceSha256=(Get-FileHash -LiteralPath $result).Hash
        if ($rcReport.evidenceVerdict -ceq 'FAIL') { $summary.rcEvidence='FAIL' }
        if ($rc -ne 0 -or $rcReport.evidenceVerdict -cne 'PASS' -or
            $rcReport.imageSha256 -ine $summary.installerSha256 -or
            $rcReport.serviceSha256 -ine (Get-FileHash -LiteralPath $service).Hash) {
            throw 'Missing, failed or mismatched RC records. Inspect rc-evidence.json.'
        }
        $summary.rcEvidence='PASS'
    }
    if((Get-FileHash -LiteralPath $image).Hash -cne $summary.installerSha256){throw 'Installer changed during verification.'}
    $summary.releaseEligible=($summary.public -ceq 'PASS' -and $summary.rcEvidence -ceq 'PASS')
    $summary.success=$true
} finally {
    $summary|ConvertTo-Json|Set-Content "$out\summary.json" -Encoding UTF8
    Write-Host ($summary|ConvertTo-Json -Compress)
}
