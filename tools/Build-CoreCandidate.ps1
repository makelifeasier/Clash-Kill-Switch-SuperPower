#Requires -Version 5.1
# Run in a disposable, credential-free build worker. Nothing here installs a
# core, approves compatibility, or writes to a release or a Git branch.
[CmdletBinding()]
param([string]$OutputDirectory, [string]$GoExe, [switch]$OnlyNew)

$ErrorActionPreference = 'Stop'
$vergeRepo = 'clash-verge-rev/clash-verge-rev'
$mihomoRepo = 'https://github.com/MetaCubeX/mihomo.git'
$baseline = '2.6.0'
$baselineSetup = '11c0acb973993910d49c85a6f8d3039372f4c88ddb64417005afc056656e93c0'
$baselineCore = 'AB30F18DBE4DAA7923CE119287E6493C190A63EB18CA12ECBC00AB2549AE7A89'
$stableTag = '\Av(?:0|[1-9][0-9]{0,4})(?:\.(?:0|[1-9][0-9]{0,4})){2}\z'

function Get-VergeCandidateAsset($Release) {
    if ($Release.tag_name -isnot [string] -or $Release.tag_name -cnotmatch $stableTag -or
        $Release.prerelease -isnot [bool] -or $Release.prerelease -or
        $Release.draft -isnot [bool] -or $Release.draft) {
        throw 'Expected a published stable Clash Verge Rev release.'
    }
    $version = $Release.tag_name.Substring(1)
    if ([version]$version -lt [version]$baseline) { throw 'Refusing an older Verge release.' }
    $name = "Clash.Verge_${version}_x64-setup.exe"
    $url = "https://github.com/$vergeRepo/releases/download/v$version/$name"
    $found = @($Release.assets | Where-Object { $_.name -ceq $name })
    if ($found.Count -ne 1) { throw 'Expected one official Windows x64 NSIS asset.' }
    $file = $found[0]
    if ($file.state -cne 'uploaded' -or $file.browser_download_url -isnot [string] -or
        $file.browser_download_url -cne $url -or $file.digest -isnot [string] -or
        $file.digest -cnotmatch '\Asha256:[a-f0-9]{64}\z' -or
        ($file.size -isnot [int] -and $file.size -isnot [long]) -or $file.size -lt 1MB -or $file.size -gt 256MB) {
        throw 'Missing or invalid official asset metadata.'
    }
    $digest = $file.digest.Substring(7)
    if ($version -ceq $baseline -and $digest -cne $baselineSetup) { throw 'The reviewed setup digest changed.' }
    [pscustomobject]@{ Verge = $version; Url = $url; Sha256 = $digest; Size = $file.size }
}

function Assert-VergeCandidateFile($Asset, [long]$Length, [string]$Hash) {
    if ($Asset.Size -ne $Length -or $Asset.Sha256 -ine $Hash) { throw 'Clash Verge Rev download failed SHA-256 or size verification.' }
}

# Inspect Go build metadata without running either downloaded executable.
# Match the embedded revision to the official stable tag, including peeled
# annotated tags. The newest standalone Mihomo release can be unrelated.
function Get-BundledMihomo([string[]]$Metadata, [string[]]$Refs, [string]$ImageText) {
    foreach ($field in 'path\s+github\.com/metacubex/mihomo','build\s+GOOS=windows','build\s+GOARCH=amd64','build\s+vcs=git') {
        if (@($Metadata -cmatch "^\s+$field$").Count -ne 1) { throw 'Unrecognized stable Windows amd64 core.' }
    }
    $revision = @($Metadata -cmatch '^\s+build\s+vcs\.revision=')
    if ($revision.Count -ne 1 -or $revision[0] -cnotmatch '^\s+build\s+vcs\.revision=([0-9a-f]{40})\z') {
        throw 'The bundled core must report one exact Git revision.'
    }
    $commit = $Matches[1]
    $tags = @(foreach ($line in $Refs) {
        if ($line -cmatch "^$commit\s+refs/tags/([^\\^]+)(?:\^\{\})?\z") {
            $tag = $Matches[1]
            if ($tag -cmatch $stableTag) { $tag }
        }
    })
    if ($tags.Count -ne 1) { throw 'Could not uniquely match the bundled revision to an official stable tag.' }
    $tag = $tags[0]
    if ([version]$tag.Substring(1) -lt [version]'1.19.35' -or
        ($tag -ceq 'v1.19.35' -and $commit -cne 'af0c8cd6fe314e01cad8bb6bfbe3df717262a1a0') -or
        !$ImageText.Contains(([string][char]0 + $tag + [char]0))) {
        throw 'Bundled core version does not match the supported upstream tag.'
    }
    [pscustomobject]@{ Tag = $tag; Commit = $commit }
}

function Assert-CandidateBuild($Source, $BuildInfo, [string]$PatchHash, [string]$CoreHash) {
    if ($BuildInfo.UpstreamCommit -cne $Source.Commit -or $BuildInfo.Version -cne "$($Source.Tag)-clashkill" -or
        $BuildInfo.PatchSha256 -ine $PatchHash -or $BuildInfo.CoreSha256 -ine $CoreHash) {
        throw 'Built core does not match the bundled version, revision, reviewed patch or expected image.'
    }
}

function Assert-CandidateChecks($Checks) {
    if (!$Checks -or @($Checks | Where-Object { $_.Result -cne 'PASS' }).Count) { throw 'Offline checks failed.' }
    foreach ($step in 'Managed core compatibility','Rule core setup and maintenance','Build installer from whitelist payload') {
        if ($Checks.Step -cnotcontains $step) { throw "Missing offline check: $step" }
    }
}

function Build-CoreCandidate {
    $root = Split-Path -Parent $PSScriptRoot
    $ProgressPreference = 'SilentlyContinue'
    $release = Invoke-RestMethod -Uri "https://api.github.com/repos/$vergeRepo/releases/latest" -MaximumRedirection 0 -TimeoutSec 60
    $asset = Get-VergeCandidateAsset $release
    if ($OnlyNew -and $asset.Verge -ceq $baseline) {
        Write-Host "The published release matches reviewed Verge $baseline. No candidate needed."
        return
    }
    if (!$OutputDirectory -or !$GoExe -or (Test-Path -LiteralPath $OutputDirectory)) {
        throw 'Use -GoExe and a fresh -OutputDirectory outside the repository.'
    }
    $work = (New-Item -ItemType Directory -Path $OutputDirectory).FullName
    $go = (Get-Item -LiteralPath $GoExe).FullName
    $sevenZip = (Get-Command 7z.exe -CommandType Application | Select-Object -First 1).Source
    $env:GOTOOLCHAIN = 'local'
    $env:GOENV = 'off'
    $env:GOWORK = 'off'
    $env:GOFLAGS = ''
    $env:GIT_TERMINAL_PROMPT = '0'
    $setup = Join-Path $work 'verge-setup.exe'
    Invoke-WebRequest -UseBasicParsing -Uri $asset.Url -OutFile $setup -TimeoutSec 300
    Assert-VergeCandidateFile $asset (Get-Item -LiteralPath $setup).Length (Get-FileHash -LiteralPath $setup).Hash
    $listing = & $sevenZip l -slt -spd $setup 'verge-mihomo.exe'
    if ($LASTEXITCODE -or !($listing -ccontains 'Type = Nsis') -or
        @($listing -cmatch '^Path = verge-mihomo\.exe$').Count -ne 1) { throw 'Expected one NSIS stable core.' }
    $stockDir = Join-Path $work 'stock'
    & $sevenZip e -y -spd "-o$stockDir" $setup 'verge-mihomo.exe'
    if ($LASTEXITCODE) { throw 'Stable core extraction failed.' }
    $stock = Get-Item -LiteralPath (Join-Path $stockDir 'verge-mihomo.exe')
    if ($stock.Attributes -band [IO.FileAttributes]::ReparsePoint -or $stock.Length -lt 1MB -or $stock.Length -gt 256MB) {
        throw 'Invalid stable core image.'
    }
    $original = (Get-FileHash -LiteralPath $stock.FullName).Hash
    if ($asset.Verge -ceq $baseline -and $original -ine $baselineCore) { throw 'Unexpected reviewed stable core hash.' }
    $metadata = & $go version -m $stock.FullName
    if ($LASTEXITCODE) { throw 'Could not inspect the bundled stable core.' }
    $refs = & git ls-remote --tags $mihomoRepo 'refs/tags/v*'
    if ($LASTEXITCODE) { throw 'Could not enumerate official Mihomo tags.' }
    $source = Get-BundledMihomo $metadata $refs ([Text.Encoding]::ASCII.GetString([IO.File]::ReadAllBytes($stock.FullName)))
    $upstream = Join-Path $work 'upstream'
    & git clone --quiet --depth=1 --no-checkout --single-branch --branch $source.Tag $mihomoRepo $upstream
    if ($LASTEXITCODE) { throw 'Could not fetch the bundled Mihomo tag.' }
    $head = & git -C $upstream rev-parse HEAD
    if ($LASTEXITCODE -or $head -cne $source.Commit) { throw 'Upstream tag moved during discovery.' }

    # The common builder checks the reviewed patch before applying it and
    # runs the interlock tests before producing a binary and its manifest.
    $build = Join-Path $work 'build'
    $patchHash = (Get-FileHash -LiteralPath "$root\core\Mihomo-v1.19.35-interlock.patch").Hash
    & "$root\core\Build-InterlockCore.ps1" -MihomoSource $upstream -GoExe $go -OutputDirectory $build -CandidateCommit $source.Commit -CandidateVersion $source.Tag
    $info = Get-Content -LiteralPath "$build\core-build.json" -Raw -Encoding UTF8 | ConvertFrom-Json
    Assert-CandidateBuild $source $info $patchHash (Get-FileHash -LiteralPath "$build\verge-mihomo.exe").Hash
    $offline = Join-Path $work 'offline'
    & "$env:windir\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -File "$root\tests\Verify-Offline.ps1" -OutputDirectory $offline -ManagedCoreDirectory $build
    if ($LASTEXITCODE) { throw 'Offline verification failed.' }
    $report = Join-Path $offline 'verify-offline.json'
    $checks = Get-Content -LiteralPath $report -Raw -Encoding UTF8 | ConvertFrom-Json
    Assert-CandidateChecks $checks
    $candidate = Join-Path $work 'candidate'
    & "$root\core\New-CorrespondingSource.ps1" -BuildDirectory $build -GoExe $go -OutputDirectory $candidate
    foreach ($name in 'verge-mihomo.exe','managed-core.sha256') {
        Copy-Item -LiteralPath (Join-Path $build $name) -Destination $candidate
    }
    Copy-Item -LiteralPath $report -Destination $candidate
    $archive = & "$PSScriptRoot\New-CoreArchive.ps1" -CorePath "$candidate\verge-mihomo.exe" -Mihomo $source.Tag.Substring(1) -OutputDirectory $candidate
    Assert-CandidateBuild $source $info $patchHash $archive.Managed
    if ($archive.Managed -ine [IO.File]::ReadAllText("$candidate\managed-core.sha256").Trim() -or
        $archive.Managed -ceq $original) { throw 'Candidate hash mismatch.' }
    $record = [ordered]@{
        ReviewRequired = $true
        Verge = $asset.Verge
        SetupUrl = $asset.Url
        SetupSha256 = $asset.Sha256.ToUpperInvariant()
        Mihomo = $source.Tag.Substring(1)
        Original = $original
        Managed = $archive.Managed
        Archive = $archive.Archive
        Bytes = $archive.Bytes
        UpstreamTag = $source.Tag
        UpstreamCommit = $source.Commit
        PatchSha256 = $patchHash
        OfflineChecks = @($checks).Count
    }
    [IO.File]::WriteAllText("$candidate\candidate.json", ($record | ConvertTo-Json), [Text.UTF8Encoding]::new($false))
}

if ($MyInvocation.InvocationName -ne '.') { Build-CoreCandidate }
