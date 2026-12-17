#Requires -Version 5.1
# Fixture-only tests. No network, upstream binaries or Git repositories needed.
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
. "$root\tools\Build-CoreCandidate.ps1"
$script:count = 0
function Check($ok, $name) {
    if (!$ok) { throw "Failed $name" }
    $script:count++
}
function Refused([scriptblock]$run, $name) {
    try { $null = & $run } catch { $script:count++; return }
    throw "Expected rejection of $name"
}
function ReleaseFixture {
    @{
        tag_name='v2.6.0'; draft=$false; prerelease=$false
        assets=@(
            @{name='Clash.Verge_2.6.0_arm64-setup.exe'},
            @{
                name='Clash.Verge_2.6.0_x64-setup.exe'; state='uploaded'; size=60556305
                browser_download_url='https://github.com/clash-verge-rev/clash-verge-rev/releases/download/v2.6.0/Clash.Verge_2.6.0_x64-setup.exe'
                digest='sha256:11c0acb973993910d49c85a6f8d3039372f4c88ddb64417005afc056656e93c0'
            }
        )
    }
}
$fixture = ReleaseFixture
$asset = Get-VergeCandidateAsset $fixture
Check ($asset.Verge -ceq '2.6.0' -and $asset.Size -eq 60556305) 'picks stable x64 setup'
Assert-VergeCandidateFile $asset 60556305 $asset.Sha256.ToUpperInvariant()
Refused { Assert-VergeCandidateFile $asset 1 $asset.Sha256 } 'truncated installer'
Refused { Assert-VergeCandidateFile $asset 60556305 ('0'*64) } 'wrong installer digest'
Refused { $r=ReleaseFixture; $r.draft=$true; Get-VergeCandidateAsset $r } 'draft'
Refused { $r=ReleaseFixture; $r.prerelease=$true; Get-VergeCandidateAsset $r } 'prerelease'
Refused { $r=ReleaseFixture; $r.tag_name='v2.6.1/../v2.6.0'; Get-VergeCandidateAsset $r } 'path injection'
Refused { $r=ReleaseFixture; $r.assets+=$r.assets[1]; Get-VergeCandidateAsset $r } 'ambiguous asset'
Refused { $r=ReleaseFixture; $r.assets[1].browser_download_url='https://example.test/setup.exe'; Get-VergeCandidateAsset $r } 'untrusted URL'
Refused { $r=ReleaseFixture; $r.assets[1].digest=$null; Get-VergeCandidateAsset $r } 'missing digest'
Refused { $r=ReleaseFixture; $r.assets[1].digest='sha256:'+('f'*64); Get-VergeCandidateAsset $r } 'replaced baseline asset'

$rev = 'af0c8cd6fe314e01cad8bb6bfbe3df717262a1a0'
$other = 'b'*40
$meta = @(' path github.com/metacubex/mihomo',' build GOOS=windows',' build GOARCH=amd64',' build vcs=git'," build vcs.revision=$rev")
$refs = @("$other refs/tags/v1.20.0", "$rev refs/tags/v1.19.35")
$text = [string][char]0 + 'v1.19.35' + [char]0
$bundled = Get-BundledMihomo $meta $refs $text
Check ($bundled.Tag -ceq 'v1.19.35' -and $bundled.Commit -ceq $rev) 'exact bundled core wins over newer Mihomo'
Check ((Get-BundledMihomo $meta @("$other refs/tags/v1.19.35","$rev refs/tags/v1.19.35^{}") $text).Tag -ceq 'v1.19.35') 'annotated tag'
Refused { Get-BundledMihomo $meta @("$other refs/tags/v1.19.35") $text } 'unknown commit'
Refused { Get-BundledMihomo $meta ($refs + "$rev refs/tags/v1.19.36") $text } 'ambiguous revision'
Refused { Get-BundledMihomo $meta $refs 'v1.19.36' } 'binary and tag mismatch'
Refused { Get-BundledMihomo ($meta -replace 'amd64','arm64') $refs $text } 'wrong target'
Refused { Get-BundledMihomo ($meta + " build vcs.revision=$other") $refs $text } 'duplicate metadata'
Refused { Get-BundledMihomo $meta @("$rev refs/tags/v1.19.35-rc.1") $text } 'unstable tag'

# A newer Verge packaging a new stable core must reach the patch and test
# gates even though the production installer uses the reviewed baseline.
$future = ReleaseFixture
$future.tag_name = 'v2.6.1'
$future.assets[1].name = $future.assets[1].name.Replace('2.6.0','2.6.1')
$future.assets[1].browser_download_url = $future.assets[1].browser_download_url.Replace('2.6.0','2.6.1')
$future.assets[1].digest = 'sha256:' + ('c' * 64)
$next = Get-VergeCandidateAsset $future
Check ($next.Verge -ceq '2.6.1' -and $next.Sha256 -ceq ('c' * 64)) 'new Verge release is not pinned to the baseline installer'
$futureTag = Get-BundledMihomo ($meta -replace $rev,$other) @("$rev refs/tags/v1.19.35","$other refs/tags/v1.19.36") $text.Replace('35','36')
Check ($futureTag.Tag -ceq 'v1.19.36' -and $futureTag.Commit -ceq $other) 'new upstream tag and revision'
$build = @{Version='v1.19.36-clashkill';UpstreamCommit=$other;PatchSha256='a'*64;CoreSha256='b'*64}
Assert-CandidateBuild $futureTag $build ('A'*64) ('B'*64)
Refused { Assert-CandidateBuild $bundled $build ('A'*64) ('B'*64) } 'production and candidate versions crossed'
Refused { Assert-CandidateBuild $futureTag $build ('C'*64) ('B'*64) } 'different patch'
Refused { Assert-CandidateBuild $futureTag $build ('A'*64) ('C'*64) } 'replacement image'
$pass = @('Managed core compatibility','Rule core setup and maintenance','Build installer from whitelist payload') |
    ForEach-Object { [pscustomobject]@{Step=$_;Result='PASS'} }
Assert-CandidateChecks $pass
Refused { Assert-CandidateChecks $pass[0] } 'incomplete offline report'
Refused { Assert-CandidateChecks ($pass + [pscustomobject]@{Step='extra';Result='FAIL'}) } 'failed offline step'

. "$root\tools\New-CoreArchive.ps1"
$inputBytes = [Text.Encoding]::UTF8.GetBytes('candidate-core-fixture')
$src = [IO.MemoryStream]::new($inputBytes)
$dest = [IO.MemoryStream]::new()
try {
    $result = Write-CoreGzip $src $dest
    Check ($result.Bytes -is [int] -and $result.Bytes -eq $dest.Length) 'compressed byte count'
    $dest.Position = 0
    Check ($result.Archive -ceq (Get-FileHash -InputStream $dest).Hash) 'gzip digest'
    $dest.Position = 0
    $gzip = [IO.Compression.GZipStream]::new($dest, [IO.Compression.CompressionMode]::Decompress, $true)
    try { $roundTrip = (Get-FileHash -InputStream $gzip).Hash } finally { $gzip.Dispose() }
    $src.Position = 0
    Check ($result.Managed -ceq $roundTrip -and $roundTrip -ceq (Get-FileHash -InputStream $src).Hash) 'gzip round trip'
} finally { $src.Dispose(); $dest.Dispose() }
Refused { & "$root\tools\New-CoreArchive.ps1" -Mihomo '1.19.35/../x' } 'unsafe archive name'
"PASS $script:count core candidate checks"
