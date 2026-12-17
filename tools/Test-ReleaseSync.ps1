#Requires -Version 5.1
# Run from the release checkout, before publishing and after downloading the assets.
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$ReleaseDirectory,
    [Parameter(Mandatory)][string]$SiteDirectory,
    [Parameter(Mandatory)][string]$Version
)
$ErrorActionPreference = 'Stop'
if ($Version -cnotmatch '^\d+\.\d+\.\d+$') { throw 'Supply a stable numeric version.' }
$root = Split-Path -Parent $PSScriptRoot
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
Require-Text "$root\README.md" $links
Require-Text "$root\README.zh-CN.md" $links
Require-Text "$SiteDirectory\index.html" $links
Require-Text "$SiteDirectory\zh\index.html" $links
Require-Text "$root\Tray.ps1" @('$appVersion = '''+$Version+'''')
Require-Text "$root\installer\Installer.cs" @("AssemblyInformationalVersion(""$Version"")","""DisplayVersion"", ""$Version""","AssemblyFileVersion(""$Version.0"")")
Require-Text "$root\installer\app.manifest" @("version=""$Version.0""")
Require-Text "$root\installer\使用与应急恢复.md" @($tag)
Require-Text "$root\installer\Recovery.md" @("$repo/releases/tag/$tag", $setup)
Require-Text "$root\installer\Build-Installer.ps1" @($setup)
Require-Text "$root\CHANGELOG.md" @("## $tag")
foreach ($lang in 'en','zh') {
    $page = if ($lang -eq 'zh') { "$SiteDirectory\zh\index.html" } else { "$SiteDirectory\index.html" }
    $readme = if ($lang -eq 'zh') { "$root\README.zh-CN.md" } else { "$root\README.md" }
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
Require-Text "$root\core\UPDATES.md" @("$repo/releases/download/$tag/$($Matches[0])", "-Version $Version")
$checks = @(Get-Content -LiteralPath "$ReleaseDirectory\SHA256SUMS.txt" -Encoding ASCII)
$files = @($files | Sort-Object -Unique)
if ($checks.Count -ne $files.Count) { throw 'Incomplete or unexpected release files.' }
foreach ($file in $files) {
    $hash = (Get-FileHash -LiteralPath "$ReleaseDirectory\$file").Hash
    if ($checks -notcontains "$hash  $file") { throw "Checksum mismatch for $file" }
}
"PASS $tag release links, metadata, signed catalog and $($files.Count) checksums"
