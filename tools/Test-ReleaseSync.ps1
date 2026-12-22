#Requires -Version 5.1
# Run from the release checkout, before publishing and after downloading the assets.
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$ReleaseDirectory,
    [Parameter(Mandatory)][string]$SiteDirectory,
    [Parameter(Mandatory)][string]$Version,
    [string]$DocumentationDirectory,
    [switch]$VerifyTag,
    [switch]$VerifyAppUpdate,
    [switch]$PublishedLinksOnly
)
if ($VerifyTag -and $PublishedLinksOnly) { throw 'A tagged release requires full package checks.' }
$ErrorActionPreference = 'Stop'
if ($Version -cnotmatch '^\d+\.\d+\.\d+$') { throw 'Supply a stable numeric version.' }
$root = Split-Path -Parent $PSScriptRoot
if (!$DocumentationDirectory) { $DocumentationDirectory = $root }
. "$root\CoreUpdates.ps1"
$tag = "v$Version"
$repo = 'https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower'
$setup = "Clash-Kill-Switch-$tag-win-x64-Setup.exe"
$source = "mihomo-kill-switch-windows-$tag-source.zip"
function Require-Text($file,[string[]]$expected) {
    $content = [IO.File]::ReadAllText((Resolve-Path -LiteralPath $file).Path)
    foreach ($value in $expected) {
        if (!$content.Contains($value)) { throw "Release mismatch in $file ($value)" }
    }
}
$links = @("$repo/releases/download/$tag/$setup", "$repo/releases/tag/$tag", "$repo/releases/download/$tag/SHA256SUMS.txt")
foreach ($page in @("$DocumentationDirectory\README.md","$DocumentationDirectory\README.zh-CN.md",
                    "$SiteDirectory\index.html","$SiteDirectory\zh\index.html")) {
    Require-Text $page $links
    $body = [IO.File]::ReadAllText((Resolve-Path -LiteralPath $page).Path)
    # Keep the complete checksum instructions available without putting a shell step in Quick start.
    $advanced = [regex]::Matches($body,'(?s)<details>\s*<summary>(?:Advanced|高级说明)[^<]*</summary>.*?</details>')
    if ($advanced.Count -ne 1 -or !$advanced[0].Value.Contains("Get-FileHash .\$setup -Algorithm SHA256") -or
        !$advanced[0].Value.Contains($links[2]) -or
        $body.Remove($advanced[0].Index,$advanced[0].Length) -match 'Get-FileHash|SHA256SUMS\.txt') {
        throw "Place installer verification in one collapsed Advanced section in $page"
    }
    $prefix = [regex]::Escape($repo) + '/releases/(?:tag|download)/([^/"''?#)\s]+)'
    foreach ($link in [regex]::Matches($body, $prefix)) {
        if ($link.Groups[1].Value -cne $tag) { throw "Stale release link in $page" }
    }
    foreach ($item in [regex]::Matches($body,'Clash-Kill-Switch-v[\w.-]+-Setup\.exe')) {
        if ($item.Value -cne $setup) { throw "Stale installer name in $page" }
    }
}
Require-Text "$root\Tray.ps1" @('$appVersion = '''+$Version+'''')
Require-Text "$root\installer\Installer.cs" @("AssemblyInformationalVersion(""$Version"")","""DisplayVersion"", ""$Version""","AssemblyFileVersion(""$Version.0"")")
Require-Text "$root\installer\app.manifest" @("version=""$Version.0""")
Require-Text "$DocumentationDirectory\installer\使用与应急恢复.md" @($tag)
Require-Text "$DocumentationDirectory\installer\Recovery.md" @("$repo/releases/tag/$tag", $setup)
Require-Text "$root\installer\Build-Installer.ps1" @($setup)
Require-Text "$DocumentationDirectory\CHANGELOG.md" @("## $tag")
foreach ($lang in 'en','zh') {
    $page = if ($lang -eq 'zh') { "$SiteDirectory\zh\index.html" } else { "$SiteDirectory\index.html" }
    $readme = if ($lang -eq 'zh') { "$DocumentationDirectory\README.zh-CN.md" } else { "$DocumentationDirectory\README.md" }
    foreach ($section in 'protection','options','appearance') {
        $image = "$section-$lang.png"
        Require-Text $page @("images/$image")
        Require-Text $readme @("docs/images/$image")
        if ((Get-FileHash -LiteralPath "$SiteDirectory\images\$image").Hash -cne
            (Get-FileHash -LiteralPath "$root\docs\images\$image").Hash) {
            throw "Website preview does not match the source release: $image"
        }
    }
}
$exe = Get-Item -LiteralPath "$ReleaseDirectory\$setup"
if ($exe.VersionInfo.ProductVersion -cne $Version) { throw 'Wrong installer metadata.' }
if ($VerifyAppUpdate) {
    . "$root\AppUpdates.ps1"
    $signed = [IO.File]::ReadAllText((Resolve-Path -LiteralPath "$SiteDirectory\app-v1.json").Path)
    $doc = Read-AppUpdate $signed $Version
    $latest = Get-LatestAppRelease
    if ($latest.Version -cne $Version -or $doc.sha256 -ine $latest.Hash -or $doc.size -ne $latest.Size) {
        throw 'Signed app metadata does not match the current GitHub release.'
    }
    $stream = [IO.File]::OpenRead($exe.FullName)
    try { Confirm-AppImage $stream $doc } finally { $stream.Dispose() }
    "PASS signed installer update for v$Version"
}
$catalogFile = "$ReleaseDirectory\core-v1.json"
if ((Get-FileHash -LiteralPath $catalogFile).Hash -cne (Get-FileHash -LiteralPath "$SiteDirectory\core-v1.json").Hash) { throw 'Catalog mismatch.' }
$catalog = Read-CoreCatalog (Get-Content -LiteralPath $catalogFile -Raw -Encoding ASCII)
$files = @($setup,$source,'core-v1.json')
foreach ($entry in $catalog.entries) {
    if ($entry.Release -cne $Version) { continue }
    $archive = "ClashKill-Mihomo-v$($entry.Mihomo)-win-x64.exe.gz"
    $pack = Get-Item -LiteralPath "$ReleaseDirectory\$archive"
    if ($pack.Length -ne $entry.Bytes -or (Get-FileHash -LiteralPath $pack.FullName).Hash -cne $entry.Archive) { throw "Catalog does not match $archive" }
    $files += $archive
}
$notice = Get-Content "$root\core\MIHOMO-NOTICE.md" -Raw -Encoding UTF8
if ($notice -cnotmatch 'Mihomo-v\d+\.\d+\.\d+-clashkill-corresponding-source\.tar\.gz') { throw 'Missing core source reference.' }
$files += $Matches[0]
Require-Text "$DocumentationDirectory\core\UPDATES.md" @("$repo/releases/download/$tag/$($Matches[0])", "-Version $Version")
$checks = @(Get-Content -LiteralPath "$ReleaseDirectory\SHA256SUMS.txt" -Encoding ASCII)
$files = @($files | Sort-Object -Unique)
if ($checks.Count -ne $files.Count) { throw 'Incomplete or unexpected release files.' }
$items = @(Get-ChildItem -LiteralPath $ReleaseDirectory -Force)
if ($items.Count -ne $files.Count+1) { throw 'Unexpected release directory contents.' }
foreach ($item in $items) {
    if ($item.PSIsContainer -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -or
        $item.Name -cnotin ($files + 'SHA256SUMS.txt')) { throw "Unexpected release item $($item.Name)" }
}
foreach ($file in $files) {
    $hash = (Get-FileHash -LiteralPath "$ReleaseDirectory\$file").Hash
    if (@($checks | Where-Object { $_ -imatch ('^'+$hash+'  ') -and $_.Substring(66) -ceq $file }).Count -ne 1) {
        throw "Checksum mismatch for $file"
    }
}
if ($PublishedLinksOnly) {
    Write-Warning 'Public links audit only. No installer document, archive or tag approval.'
} else {
    & "$PSScriptRoot\Test-ReleaseDocuments.ps1" -Version $Version -DocumentationDirectory $DocumentationDirectory `
        -Installer $exe.FullName -SourceArchive "$ReleaseDirectory\$source" -VerifyTag:$VerifyTag
}
"PASS $tag release links, metadata, signed catalog and $($files.Count) checksums"
