#Requires -Version 5.1
# Offline maintainer action after Test-Distribution -Channel GitHub. Never publish from CI.
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$ReleaseDirectory,
    [Parameter(Mandatory)][string]$ReportDirectory,
    [Parameter(Mandatory)][string]$OutputFile,
    [ValidateRange(1,180)][int]$LifetimeDays=120
)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
. "$root\CoreUpdates.ps1"
. "$root\AppUpdates.ps1"
$pin = Get-Content -LiteralPath "$root\release\version.json" -Encoding UTF8 -Raw | ConvertFrom-Json
$version = $pin.version
Assert-AppVersion $version
if ([version]$version -le [version]'1.8.0') { throw 'This installer predates the update worker.' }
$review = Get-Content -LiteralPath "$ReportDirectory\distribution.json" -Encoding UTF8 -Raw | ConvertFrom-Json
$setup = Get-Item -LiteralPath "$ReleaseDirectory\Clash-Kill-Switch-v$version-win-x64-Setup.exe"
$hash = (Get-FileHash -LiteralPath $setup.FullName -Algorithm SHA256).Hash
if ($review.channel -cne 'GitHub' -or $review.package -cne 'PASS' -or $review.public -cne 'PASS' -or
    $review.completed -isnot [bool] -or !$review.completed -or $review.releaseEligible -isnot [bool] -or !$review.releaseEligible -or
    $review.version -cne $version -or $setup.VersionInfo.ProductVersion -cne $version -or
    $review.installerSha256 -cne $hash -or $pin.installerSha256 -cne $hash) { throw 'The installer has not passed release verification.' }
$receipt = Join-Path $ReportDirectory 'assurance\rc-evidence.json'
if ($review.rcEvidence -cne 'PASS' -or $review.rcEvidenceSha256 -cne (Get-FileHash -LiteralPath $receipt).Hash) {
    throw 'Missing or changed RC evidence receipt.'
}
$rcReport = Get-Content -LiteralPath $receipt -Raw -Encoding UTF8 | ConvertFrom-Json
if ($rcReport.imageSha256 -ine $hash -or $rcReport.evidenceVerdict -cne 'PASS') {
    throw 'RC evidence does not cover this installer.'
}
$origin = $review.provenance
$ref = "refs/tags/v$version"
$sourceCommit = & git -C $root rev-parse --verify "$ref^{commit}"
if ($LASTEXITCODE -ne 0 -or $sourceCommit -cnotmatch '^[a-f0-9]{40}$' -or
    $origin.result -cne 'PASS' -or $origin.sourceRef -cne $ref -or $origin.commit -cne $sourceCommit -or
    $origin.workflowRun -cnotmatch '^https://github\.com/makelifeasier/Clash-Kill-Switch-SuperPower/actions/runs/[1-9]\d*/attempts/[1-9]\d*$' -or
    $origin.installerSha256 -cne $hash -or $origin.coreSourceSha256 -cne $pin.coreSourceSha256) {
    throw 'Missing or inconsistent build provenance receipt.'
}
. "$PSScriptRoot\Test-BuildProvenance.ps1" -ReleaseDirectory $ReleaseDirectory
Assert-LocalSubjects (Get-BuildSubjects $pin) $ReleaseDirectory
$now = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
$doc = [ordered]@{schema='clashkill-app-windows-x64-1'; version=$version; size=$setup.Length; sha256=$hash;
    issued=$now; expires=$now+86400*$LifetimeDays}
$data = [Text.Encoding]::UTF8.GetBytes(($doc | ConvertTo-Json -Compress))
$key = [Security.Cryptography.CngKey]::Open('ClashKill.CoreUpdates.v1')
try {
    $rsa = [Security.Cryptography.RSACng]::new($key)
    try {
        if ([Convert]::ToBase64String($rsa.ExportParameters($false).Modulus) -cne (Get-CoreCatalogKey)) { throw 'Unexpected signer.' }
        $sig = $rsa.SignData($data,[Security.Cryptography.HashAlgorithmName]::SHA256,[Security.Cryptography.RSASignaturePadding]::Pkcs1)
    } finally { $rsa.Dispose() }
} finally { $key.Dispose() }
$envelope = [ordered]@{payload=[Convert]::ToBase64String($data); signature=[Convert]::ToBase64String($sig)} | ConvertTo-Json -Compress
$null = Read-AppUpdate $envelope $version
$dest = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutputFile)
$outFile = [IO.File]::Open($dest,'CreateNew','Write','None')
try {
    $bytes = [Text.Encoding]::ASCII.GetBytes($envelope)
    $outFile.Write($bytes,0,$bytes.Length)
} finally { $outFile.Dispose() }
Get-FileHash -LiteralPath $dest
