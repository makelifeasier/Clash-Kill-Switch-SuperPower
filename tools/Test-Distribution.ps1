#Requires -Version 5.1
# Run in Windows PowerShell. This checks a candidate and never installs or publishes it.
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Stage,
    [Parameter(Mandatory)][string]$OfflineDirectory,
    [Parameter(Mandatory)][string]$ReportDirectory,
    [ValidateSet('Preview','GitHub','Store')][string]$Channel = 'Preview',
    [string]$PythonPath = 'python.exe',
    [string]$TlaJar, [string]$JavaPath = 'java.exe',
    [string]$GuestLog, [string]$WitnessLog, [string]$RcEvidenceDirectory
)
$ErrorActionPreference = 'Stop'
if ($PSVersionTable.PSEdition -ne 'Desktop') { throw 'Use Windows PowerShell 5.1.' }
$root = Split-Path -Parent $PSScriptRoot
$pin = Get-Content -LiteralPath "$root\release\version.json" -Raw -Encoding UTF8 | ConvertFrom-Json
$stage = (Get-Item -LiteralPath $Stage).FullName
$offline = (Get-Item -LiteralPath $OfflineDirectory).FullName
$reports = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($ReportDirectory)
if ($reports.StartsWith($stage+'\',[StringComparison]::OrdinalIgnoreCase) -or (Test-Path -LiteralPath $reports)) {
    throw 'Choose a new report directory outside the stage.'
}
$exe = "$stage\dist\Clash-Kill-Switch-v$($pin.version)-win-x64-Setup.exe"
$expected = $pin.installerSha256
$review = [ordered]@{
    channel=$Channel; version=$pin.version; installerSha256=$expected; package='PENDING'
    signatures='PENDING'; public='NOT_TESTED'; rcEvidence='NOT_TESTED'; completed=$false; releaseEligible=$false
}
function Get-SignatureRecord([string]$path) {
    $sig = Get-AuthenticodeSignature -LiteralPath $path
    [pscustomobject]@{
        file=[IO.Path]::GetFileName($path); sha256=(Get-FileHash -LiteralPath $path).Hash
        status=[string]$sig.Status; publisher=$sig.SignerCertificate.Subject
        timestamp=($null -ne $sig.TimeStamperCertificate)
    }
}
function Get-PackageInventory {
    # Load metadata only, from the exact bytes whose digest is pinned to the physical test.
    Add-Type -AssemblyName System.IO.Compression
    $bytes = [IO.File]::ReadAllBytes($exe)
    $sha = [Security.Cryptography.SHA256]::Create()
    try {
        if ([BitConverter]::ToString($sha.ComputeHash($bytes)).Replace('-','') -cne $expected) {
            throw 'Installer digest mismatch.'
        }
    } finally { $sha.Dispose() }
    $image = [Reflection.Assembly]::ReflectionOnlyLoad($bytes)
    $zip = [IO.Compression.ZipArchive]::new($image.GetManifestResourceStream('payload.zip'),[IO.Compression.ZipArchiveMode]::Read)
    try {
        $all = @(Get-ChildItem -LiteralPath "$offline\payload" -Force)
        if ($zip.Entries.Count -ne $pin.payloadCount -or $all.Count -ne $pin.payloadCount) { throw 'Unexpected payload count.' }
        $seen = @{}
        foreach ($entry in $zip.Entries) {
            $name = $entry.FullName
            if ($name -cnotmatch '^[a-zA-Z0-9][a-zA-Z0-9_.-]+$' -or $seen.ContainsKey($name) -or $name -cnotin $all.Name) {
                throw "Unexpected or duplicate payload file $name"
            }
            $file = Get-Item -LiteralPath "$offline\payload\$name" -Force
            if ($file.PSIsContainer -or ($file.Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw 'Unsafe offline payload.' }
            $stream = $entry.Open()
            try { $hash = (Get-FileHash -InputStream $stream).Hash } finally { $stream.Dispose() }
            if ($hash -cne (Get-FileHash -LiteralPath $file.FullName).Hash) { throw "Payload mismatch $name" }
            $seen[$name] = $true
            $stream = $file.OpenRead()
            try { $pe = ($stream.ReadByte() -eq 77 -and $stream.ReadByte() -eq 90) } finally { $stream.Dispose() }
            if ($pe -or $name -match '\.(?:exe|dll|sys|ocx)$') {
                if (!$pe) { throw "Missing PE header $name" }
                Get-SignatureRecord $file.FullName
            } elseif ($name -ceq 'managed-core.sha256') {
                if ((Get-Content -LiteralPath $file.FullName -Raw -Encoding ASCII).Trim() -ine $pin.coreSha256) {
                    throw 'Managed core pin mismatch.'
                }
            } else {
                $source = if ($name -like 'MIHOMO-*') { "$root\core\$name" } else { "$root\$name" }
                if ((Get-FileHash -LiteralPath $source).Hash -cne $hash) { throw "Source mismatch $name" }
            }
            [pscustomobject]@{ file=$name; sha256=$hash; length=$entry.Length }
        }
    } finally { $zip.Dispose() }
}
function Test-StagedFiles([switch]$VerifyTag) {
    & $PythonPath -I -B "$PSScriptRoot\distribution.py" --verify --output $stage
    if ($LASTEXITCODE -ne 0) { throw 'Staged file verification failed.' }
    # ReflectionOnlyLoad(byte[]) cannot inspect the same identity twice in one
    # .NET Framework app domain. Re-read each copy in a fresh Windows PS process.
    $syncArgs = @('-ReleaseDirectory', "$stage\dist", '-SiteDirectory', "$stage\site",
                  '-DocumentationDirectory', "$stage\docs", '-Version', $pin.version)
    if ($VerifyTag) { $syncArgs += '-VerifyTag' }
    & "$PSHOME\powershell.exe" -NoProfile -NonInteractive -File "$PSScriptRoot\Test-ReleaseSync.ps1" @syncArgs
    if ($LASTEXITCODE -ne 0) { throw 'Release synchronization check failed.' }
}
[void][IO.Directory]::CreateDirectory($reports)
try {
    Test-StagedFiles
    if ((Get-FileHash -LiteralPath "$offline\setup-check.exe").Hash -cne $expected) { throw 'Offline build is for another installer.' }
    $checks = @(Get-Content -LiteralPath "$offline\verify-offline.json" -Raw -Encoding UTF8 | ConvertFrom-Json | ForEach-Object {$_})
    if ($checks.Count -ne $pin.offlineCount -or @($checks.Step | Sort-Object -Unique).Count -ne $checks.Count -or
        @($checks | Where-Object Result -cne 'PASS').Count) { throw 'Incomplete or failed offline checks.' }
    $review.offline = $checks.Count
    $inventory = @(Get-PackageInventory)
    $inventory | Where-Object length | Sort-Object file | ConvertTo-Json | Set-Content "$reports\payload.json" -Encoding UTF8
    $signatures = @((Get-SignatureRecord $exe)) + @($inventory | Where-Object status | Sort-Object file)
    $signatures | ConvertTo-Json | Set-Content "$reports\signatures.json" -Encoding UTF8
    $core = @($signatures | Where-Object file -ceq 'verge-mihomo.exe')
    if ($signatures.Count -ne 4 -or $core.Count -ne 1 -or $core[0].sha256 -cne $pin.coreSha256 -or
        $signatures[0].sha256 -cne $expected -or 'MihomoAppGuard.exe' -cnotin $signatures.file -or
        'MihomoPrivacy.exe' -cnotin $signatures.file) { throw 'Unexpected executable set or core.' }
    if (@($signatures | Where-Object status -notin @('Valid','NotSigned')).Count) { throw 'Invalid Windows signature.' }
    $missing = @($signatures | Where-Object status -ne 'Valid')
    $review.signatures = "$($signatures.Count - $missing.Count)/$($signatures.Count)"
    $review.payload = $pin.payloadCount
    $review.package = 'PASS'
    if ($Channel -eq 'Store' -and $missing.Count) { throw 'Store blocked. All portable executables require trusted signatures.' }
    if ($pin.authenticode -cnotin @('unsigned','signed') -or
        ($pin.authenticode -ceq 'unsigned' -and $missing.Count -ne $signatures.Count) -or
        ($pin.authenticode -ceq 'signed' -and $missing.Count)) { throw 'Unexpected signing state.' }
    foreach ($doc in @("$stage\site\zh\index.html","$stage\site\index.html","$stage\release-notes.md",
                      "$stage\docs\README.md","$stage\docs\README.zh-CN.md")) {
        $unsigned = [IO.File]::ReadAllText($doc) -match '未签名|尚无 Authenticode|unsigned|not (?:digitally )?signed'
        if ($unsigned -ne ($pin.authenticode -ceq 'unsigned')) {
            throw "Incorrect installer signature disclosure in $doc"
        }
    }
    if ($Channel -ne 'Preview') {
        if (!$GuestLog -or !$WitnessLog -or !$TlaJar) { throw 'Public evidence and TLA+ tools are required.' }
        if (!$RcEvidenceDirectory) { throw 'RC evidence directory required for distribution.' }
        if ($Channel -eq 'GitHub') {
            & git -C $root verify-tag "v$($pin.version)"
            if ($LASTEXITCODE -ne 0) { throw 'Untrusted release tag.' }
            $review.provenance = & "$PSScriptRoot\Test-BuildProvenance.ps1" -ReleaseDirectory "$stage\dist"
            if ($review.provenance.result -cne 'PASS') { throw 'Missing build provenance.' }
        }
        $review.public = 'INCONCLUSIVE'
        & "$root\formal\Invoke-Assurance.ps1" -OfflineDirectory $offline -OutputDirectory "$reports\assurance" -RequirePublic -RcEvidenceDirectory $RcEvidenceDirectory -GuestLog $GuestLog -WitnessLog $WitnessLog -TlaJar $TlaJar -JavaPath $JavaPath -PythonPath $PythonPath
        $proof = Get-Content -LiteralPath "$reports\assurance\summary.json" -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($proof.success -isnot [bool] -or !$proof.success -or $proof.releaseEligible -isnot [bool] -or !$proof.releaseEligible -or
            $proof.installerSha256 -cne $expected -or $proof.public -cne 'PASS' -or $proof.offline -ne $checks.Count -or
            $proof.rcUnit -cne 'PASS' -or $proof.rcEvidence -cne 'PASS' -or
            $proof.rcEvidenceSha256 -cne (Get-FileHash -LiteralPath "$reports\assurance\rc-evidence.json").Hash -or
            $proof.activationUnit -cne 'PASS' -or $proof.checks -ne 4 -or $proof.controls -ne 11 -or $proof.evidenceControls -ne 66 -or
            $proof.bootVerdict -cne 'PASS' -or $null -eq $proof.bootIP -or $proof.bootIP -ne 0 -or
            $proof.bootAttempts -lt 200) { throw 'Incomplete public evidence.' }
        Test-StagedFiles -VerifyTag:($Channel -eq 'GitHub')
        $review.public = 'PASS'
        $review.rcEvidence = $proof.rcEvidence
        $review.rcEvidenceSha256 = $proof.rcEvidenceSha256
        # Local trust alone cannot establish Store certificate eligibility or certification.
        $review.releaseEligible = ($Channel -eq 'GitHub')
        if ($Channel -eq 'Store') { $review.storeReview = 'MANUAL_REVIEW_REQUIRED' }
    }
    $review.completed = $true
} catch {
    $review.error = $_.Exception.Message
    throw
} finally {
    $review | ConvertTo-Json | Set-Content "$reports\distribution.json" -Encoding UTF8
    Write-Host ($review | ConvertTo-Json -Compress)
}

