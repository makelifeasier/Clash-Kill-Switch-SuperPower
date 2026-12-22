#Requires -Version 5.1
# Run after Build-InterlockCore.ps1. Package only source and linked dependencies.
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$BuildDirectory,
    [Parameter(Mandatory)][string]$GoExe,
    [Parameter(Mandatory)][string]$OutputDirectory
)
$ErrorActionPreference = 'Stop'
# PowerShell editions serialize the bundled dependency JSON differently.
if ($PSVersionTable.PSEdition -ne 'Desktop') {
    $desktop = Join-Path ([Environment]::GetFolderPath('System')) 'WindowsPowerShell\v1.0\powershell.exe'
    & $desktop -NoProfile -NonInteractive -File $PSCommandPath -BuildDirectory $BuildDirectory -GoExe $GoExe -OutputDirectory $OutputDirectory
    if ($LASTEXITCODE) { throw 'Windows PowerShell source packaging failed.' }
    return
}
Add-Type -AssemblyName System.IO.Compression.FileSystem
$root = (Resolve-Path -LiteralPath $BuildDirectory).Path
$out = (New-Item -ItemType Directory -Path $OutputDirectory -Force).FullName
$build = Get-Content -Raw -LiteralPath (Join-Path $root 'core-build.json') | ConvertFrom-Json
if ($build.Stage -cnotmatch '^managed-core-stage-[a-f0-9]{32}$' -or
    $build.Version -cnotmatch '^v\d+\.\d+\.\d+-clashkill$' -or
    $build.UpstreamCommit -cnotmatch '^[0-9a-f]{40}$') { throw 'Invalid build metadata.' }
$stage = Join-Path $root $build.Stage
$exe = Join-Path $root 'verge-mihomo.exe'
$patch = Get-Item -LiteralPath (Join-Path $PSScriptRoot 'Mihomo-v1.19.35-interlock.patch')
if ((Get-FileHash -LiteralPath $exe).Hash -ine $build.CoreSha256 -or
    (Get-FileHash -LiteralPath $patch.FullName).Hash -ine $build.PatchSha256) { throw 'Core or patch changed after build.' }

$info = (& $GoExe version -m -json $exe | Out-String) | ConvertFrom-Json
if ($LASTEXITCODE -or !$info.Deps.Count -or $info.Path -cne 'github.com/metacubex/mihomo' -or
    $info.GoVersion -cnotmatch '^go\d+\.\d+\.\d+$') { throw 'Invalid Go build information.' }
$work = Join-Path $root ('bundle-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
$proxy = Join-Path $work 'module-proxy'
$notices = Join-Path $work 'third-party-notices'
$cache = Join-Path $root 'go-module-cache\cache\download'
$manifest = [Collections.Generic.List[object]]::new()
$index = [Collections.Generic.List[object]]::new()
$utf8 = [Text.UTF8Encoding]::new($false)

# Use the Go proxy's uppercase escaping and only the effective package of a replacement.
function ConvertTo-GoProxyName([string]$value) {
    return [regex]::Replace($value, '[A-Z]', { param($m) '!' + $m.Value.ToLowerInvariant() })
}
foreach ($dep in $info.Deps) {
    $mod = if ($dep.Replace) { $dep.Replace } else { $dep }
    if (!$mod.Sum -or $mod.Path -cnotmatch '^[a-zA-Z0-9_~+.-]+(/[a-zA-Z0-9_~+.-]+)*$' -or
        $mod.Path -match '(^|/)\.{1,2}(/|$)' -or $mod.Version -cnotmatch '^v[0-9][a-zA-Z0-9+.-]*$') {
        throw 'Local or unversioned Go dependency. Review the source package manually.'
    }
    $rel = (ConvertTo-GoProxyName $mod.Path) + '/@v/' + (ConvertTo-GoProxyName $mod.Version)
    $from = Join-Path $cache $rel
    $to = Join-Path $proxy $rel
    if ([IO.File]::ReadAllText("$from.ziphash").Trim() -cne $mod.Sum) { throw "Module mismatch: $rel" }
    [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($to))
    foreach ($ext in '.mod','.info','.zip') { [IO.File]::Copy($from + $ext, $to + $ext) }
    $manifest.Add([ordered]@{
        Module = $mod.Path
        Version = $mod.Version
        GoChecksum = $mod.Sum
        Replaces = if ($dep.Replace) { "$($dep.Path)@$($dep.Version)" } else { $null }
        SourceArchiveSha256 = (Get-FileHash -LiteralPath "$to.zip").Hash.ToLowerInvariant()
    })

    # Retain verbatim upstream notices. Never extract to an archive-supplied path.
    $files = [Collections.Generic.List[object]]::new()
    $zip = [IO.Compression.ZipFile]::OpenRead("$to.zip")
    try {
        foreach ($entry in $zip.Entries) {
            if (!$entry.Name -or $entry.Length -gt 2MB -or
                $entry.FullName -notmatch '/(?:(?:licen[cs]es?|notices?)/[^/]+|(?:licen[cs]e|copying|notice|copyright|patents|authors?)(?:[-_.][^/]+)?)$') { continue }
            $name = 'text/{0:D3}/{1:D3}.txt' -f $manifest.Count, ($files.Count + 1)
            $path = Join-Path $notices $name
            [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($path))
            [IO.Compression.ZipFileExtensions]::ExtractToFile($entry, $path)
            $files.Add([ordered]@{
                originalModuleRelativePath = $entry.FullName.Substring(("$($mod.Path)@$($mod.Version)/").Length)
                verbatimCopy = $name
                bytes = $entry.Length
                sha256 = (Get-FileHash -LiteralPath $path).Hash.ToLowerInvariant()
            })
        }
    } finally { $zip.Dispose() }
    if (!$files.Count) { throw "Review missing license for $($mod.Path) before distribution." }
    $index.Add([ordered]@{ module=$mod.Path; version=$mod.Version; publishedZipH1=$mod.Sum; files=$files })
}
[IO.File]::WriteAllText((Join-Path $work 'dependency-source-manifest.json'), ($manifest | ConvertTo-Json -Depth 6), $utf8)
[IO.File]::WriteAllText((Join-Path $notices 'LICENSE-INDEX.json'), ($index | ConvertTo-Json -Depth 6), $utf8)
Copy-Item -LiteralPath $patch.FullName -Destination $work
Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'MIHOMO-LICENSE.txt') -Destination (Join-Path $notices 'MIHOMO-GPL-3.0.txt')

$instructions = @"
# Modified Mihomo $($build.Version)

Source is based on https://github.com/MetaCubeX/mihomo/tree/$($build.UpstreamCommit).
The included $($patch.Name) is already applied to source/. See source/LICENSE for the GNU GPL v3.
The application and standalone browser are distributed separately.

The linked dependency sources and notices are in module-proxy/ and third-party-notices/.
See dependency-source-manifest.json and third-party-notices/LICENSE-INDEX.json.

Using $($info.GoVersion) on Windows x64, run in PowerShell from the unpacked directory.

    `$env:GOPROXY = ([Uri](Resolve-Path .\module-proxy).Path).AbsoluteUri
    `$env:GOTOOLCHAIN = 'local'
    `$env:GOENV = 'off'
    `$env:GOWORK = 'off'
    `$env:CGO_ENABLED = '0'
    Set-Location .\source
    go test -mod=readonly -tags with_gvisor ./hub/route -run '^TestClashKill' -count=1
    go build -mod=readonly -tags with_gvisor -trimpath -ldflags "-X github.com/metacubex/mihomo/constant.Version=$($build.Version)" -o verge-mihomo.exe .

SHA-256 of the unsigned Windows core is $($build.CoreSha256).
"@
[IO.File]::WriteAllText((Join-Path $work 'README.md'), $instructions.Replace([string][char]13, ''), $utf8)
$archive = Join-Path $out "Mihomo-$($build.Version)-corresponding-source.tar.gz"
# The same pinned Go toolchain also writes tar and gzip. Windows tar otherwise
# preserves check-out times and directory enumeration order.
$oldEnv = @{}
try {
    foreach ($key in 'GOCACHE','GOTOOLCHAIN','GOENV','GOWORK','GOFLAGS','CGO_ENABLED','GO111MODULE') {
        $oldEnv[$key] = [Environment]::GetEnvironmentVariable($key)
    }
    $env:GOCACHE = Join-Path $root 'go-cache'
    $env:GOTOOLCHAIN = 'local'
    $env:GOENV = 'off'
    $env:GOWORK = 'off'
    $env:GOFLAGS = ''
    $env:CGO_ENABLED = '0'
    $env:GO111MODULE = 'off'
    $toolVersion = & $GoExe version
    if ($LASTEXITCODE -or $toolVersion -cne "go version $($info.GoVersion) windows/amd64") {
        throw 'Archive and core require the same verified Windows Go toolchain.'
    }
    & $GoExe run -trimpath (Join-Path $PSScriptRoot 'packsource\main.go') $work (Join-Path $stage 'source') $archive
    if ($LASTEXITCODE) { throw 'Source archive failed.' }
} finally {
    foreach ($key in $oldEnv.Keys) { [Environment]::SetEnvironmentVariable($key,$oldEnv[$key]) }
}
Get-FileHash -LiteralPath $archive -Algorithm SHA256
