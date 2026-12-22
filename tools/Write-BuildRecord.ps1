#Requires -Version 5.1
# Build metadata is useful for comparison. It cannot replace verified attestations.
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$BuildDirectory,
    [Parameter(Mandatory)][string]$OfflineDirectory,
    [Parameter(Mandatory)][string]$SourceDirectory,
    [Parameter(Mandatory)][string]$OutputFile
)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$pin = Get-Content -LiteralPath "$root\release\version.json" -Raw -Encoding UTF8 | ConvertFrom-Json
$build = Get-Content -LiteralPath "$BuildDirectory\core-build.json" -Raw -Encoding UTF8 | ConvertFrom-Json
$commit = & git -C $root rev-parse --verify HEAD
if ($LASTEXITCODE -or $commit -cnotmatch '^[a-f0-9]{40}$') { throw 'No source revision.' }
& git -C $root diff --quiet HEAD --
if ($LASTEXITCODE) { throw 'Build metadata requires unchanged tracked files.' }
# Ask Git for raw blob IDs. A clean diff alone can hide CRLF conversion, which
# changes the project source ZIP and the checksum list on another checkout.
$declared = @(Get-Content -LiteralPath "$root\release\source-files.txt" -Encoding UTF8)
$blobs = @(& git -C $root ls-tree -r '--format=%(objectname)' HEAD)
if ($LASTEXITCODE -or !$blobs.Count -or $blobs.Count -ne $declared.Count) { throw 'Unexpected tracked source inventory.' }
$actual = @(& git -C $root hash-object --no-filters -- @declared)
if ($LASTEXITCODE -or $actual.Count -ne $blobs.Count) { throw 'Cannot read raw build sources.' }
for ($i=0; $i -lt $blobs.Count; $i++) {
    if ($blobs[$i] -cne $actual[$i]) { throw "Source bytes differ from HEAD: $($declared[$i])" }
}
$tree = & git -C $root rev-parse --verify 'HEAD^{tree}'
if ($LASTEXITCODE -or $tree -cnotmatch '^[a-f0-9]{40}$') { throw 'No source snapshot.' }
if ($build.Version -cne "v$($pin.core)-clashkill" -or $build.Stage -cnotmatch '^managed-core-stage-[a-f0-9]{32}$' -or
    $build.UpstreamCommit -cnotmatch '^[a-f0-9]{40}$') { throw 'Invalid core build metadata.' }
function Get-FileDigest([string]$Path) { (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash }
$archive = "$SourceDirectory\Mihomo-v$($pin.core)-clashkill-corresponding-source.tar.gz"
$patch = Get-FileDigest "$root\core\Mihomo-v$($pin.core)-interlock.patch"
$binary = Get-FileDigest "$BuildDirectory\verge-mihomo.exe"
if ($patch -ine $build.PatchSha256 -or $binary -ine $build.CoreSha256 -or
    $binary -cne $pin.coreSha256 -or $binary -cne (Get-FileDigest "$OfflineDirectory\payload\verge-mihomo.exe")) {
    throw 'Core or patch identity mismatch.'
}
$files = [ordered]@{}
foreach ($file in 'MihomoAppGuard.exe','MihomoPrivacy.exe','payload-check.zip','setup-check.exe') {
    $files[$file] = Get-FileDigest "$OfflineDirectory\$file"
}
$version = (Get-Item -LiteralPath "$OfflineDirectory\setup-check.exe").VersionInfo.ProductVersion
if ($version -cne $pin.version) { throw 'Inconsistent installer version.' }
$sourceHash = Get-FileDigest $archive
if ($env:GITHUB_ACTIONS -ceq 'true') {
    if ($env:GITHUB_SHA -cne $commit) { throw 'Source commit mismatch.' }
    if ($env:GITHUB_REF -like 'refs/tags/*' -and
        ($env:GITHUB_REF -cne "refs/tags/v$version" -or $files['setup-check.exe'] -cne $pin.installerSha256 -or
         $sourceHash -cne $pin.coreSourceSha256)) { throw 'Tag or approved release bytes do not match.' }
}
$source = Join-Path $BuildDirectory "$($build.Stage)\source"
$record = [ordered]@{
    schema=1; version=$version; commit=$commit; tree=$tree; releaseEligible=$false
    toolchain=[ordered]@{
        target='windows/amd64'; go='1.26.12'; sdk='10.0.301'; runtime='10.0.9'
        compilerPolicySha256=Get-FileDigest "$root\installer\Invoke-ReleaseCompiler.ps1"
        windowsBuild=[Environment]::OSVersion.Version.ToString()
        powershell=$PSVersionTable.PSVersion.ToString()
    }
    upstream=$build.UpstreamCommit; patchSha256=$patch
    goModSha256=Get-FileDigest "$source\go.mod"
    goSumSha256=Get-FileDigest "$source\go.sum"
    coreSha256=$binary; coreSourceSha256=$sourceHash
    products=$files
}
$dest = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutputFile)
$json = $record | ConvertTo-Json -Depth 4
$stream = [IO.File]::Open($dest, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write)
try {
    $bytes = [Text.Encoding]::UTF8.GetBytes($json)
    $stream.Write($bytes,0,$bytes.Length)
} finally { $stream.Dispose() }
Write-Output "Recorded $commit and final file digests. Release approval requires a separate verification."
