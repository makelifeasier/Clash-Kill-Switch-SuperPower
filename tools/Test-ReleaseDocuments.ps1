#Requires -Version 5.1
# Compare actual embedded and archived documents without installing or executing Setup.
[CmdletBinding()]
param(
    [string]$Version,
    [string]$DocumentationDirectory,
    [string]$Installer,
    [string]$SourceArchive,
    [switch]$VerifyTag
)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
if (!$DocumentationDirectory) { $DocumentationDirectory = $root }
$pin = Get-Content -LiteralPath "$root\release\version.json" -Raw -Encoding UTF8 | ConvertFrom-Json
if (!$Version) { $Version = $pin.version }
if ($Version -cnotmatch '^\d+\.\d+\.\d+$' -or $Version -cne $pin.version) { throw 'Release document version mismatch.' }
$tag = "v$Version"
$repo = 'https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower'
$setup = "Clash-Kill-Switch-$tag-win-x64-Setup.exe"
$docs = @('README.md','README.zh-CN.md','PRIVACY.md')
$expected = @{}
foreach ($name in $docs) {
    $file = Join-Path $DocumentationDirectory $name
    $expected[$name] = (Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash
    if ((Get-FileHash -LiteralPath "$root\$name" -Algorithm SHA256).Hash -cne $expected[$name]) {
        throw "Staged documentation differs from source: $name"
    }
    $text = [IO.File]::ReadAllText((Resolve-Path -LiteralPath $file).Path,[Text.UTF8Encoding]::new($false,$true))
    # Screenshots may say 'preview', and the changelog can compare past versions.
    if ($text -match '(?i)\b(?:local (?:candidate(?=\s+v?\d)|preview)|development preview|unpublished|stable download below predates)\b|v\d+\.\d+\.\d+\s*(?:preview\b|release candidate\b|候选版|预览版)|本地候选(?:版|(?=\s*v?\d))|开发预览|本地预览|尚未发布|未发布版本|下方下载仍为稳定版') {
        throw "Pre-release wording in $name"
    }
    if ($text -match '(?i)github\.com/makelifeasier/mihomo-kill-switch-windows(?:[/?#]|$)|makelifeasier\.github\.io/mihomo-kill-switch-windows/') {
        throw "Obsolete repository link in $name"
    }
    $pattern = [regex]::Escape($repo) + '/(?:releases/(?:tag|download)|tree|blob)/(v[0-9][^/''"?#)\s]+)'
    foreach ($m in [regex]::Matches($text, $pattern, [Text.RegularExpressions.RegexOptions]::IgnoreCase)) {
        if ($m.Groups[1].Value -cne $tag) { throw "Stale project link in $name" }
    }
    foreach ($m in [regex]::Matches($text,'(?i)Clash-Kill-Switch-v[\w.-]+-Setup\.exe')) {
        if ($m.Value -cne $setup) { throw "Stale installer in $name" }
    }
    if ($name -eq 'PRIVACY.md') {
        $versions = [regex]::Matches($text,'(?i)(?<![a-z0-9])v\d+\.\d+\.\d+(?:-[\w.-]+)?')
        if ($versions.Count -lt 2 -or @($versions | Where-Object { $_.Value -cne $tag }).Count) {
            throw "Wrong bilingual privacy version in $name"
        }
    } else {
        foreach ($url in "$repo/releases/download/$tag/$setup","$repo/releases/tag/$tag","$repo/releases/download/$tag/SHA256SUMS.txt") {
            if (!$text.Contains($url)) { throw "Missing current release link in $name" }
        }
    }
}

function Assert-ZipDocuments($Zip,[string]$Prefix,[string[]]$Names,[string]$Kind) {
    foreach ($name in $Names) {
        $key = $Prefix + $name
        $matchesFound = @($Zip.Entries | Where-Object { $_.FullName.Replace('\','/') -ieq $key })
        if ($matchesFound.Count -ne 1 -or $matchesFound[0].FullName -cne $key -or
            $matchesFound[0].Length -ne (Get-Item -LiteralPath "$root\$name").Length) {
            throw "$Kind document missing, duplicated or wrong size: $name"
        }
        $stream = $matchesFound[0].Open()
        try { $hash = (Get-FileHash -InputStream $stream -Algorithm SHA256).Hash }
        finally { $stream.Dispose() }
        if ($hash -cne $expected[$name]) { throw "$Kind document mismatch: $name" }
    }
}
if ($Installer -or $SourceArchive) { Add-Type -AssemblyName System.IO.Compression,System.IO.Compression.FileSystem }
if ($Installer) {
    if ($PSVersionTable.PSEdition -ne 'Desktop') { throw 'Check the embedded installer under Windows PowerShell 5.1.' }
    $exe = Get-Item -LiteralPath $Installer
    if ($exe.VersionInfo.ProductVersion -cne $Version) { throw 'Installer and documents use different versions.' }
    $image = [Reflection.Assembly]::ReflectionOnlyLoad([IO.File]::ReadAllBytes($exe.FullName))
    $payload = $image.GetManifestResourceStream('payload.zip')
    if (!$payload) { throw 'Missing embedded installer payload.' }
    $zip = [IO.Compression.ZipArchive]::new($payload,[IO.Compression.ZipArchiveMode]::Read)
    try { Assert-ZipDocuments $zip '' @('README.md','PRIVACY.md') 'Installer' }
    finally { $zip.Dispose() }
}
if ($SourceArchive) {
    $zip = [IO.Compression.ZipFile]::OpenRead((Resolve-Path -LiteralPath $SourceArchive).Path)
    try { Assert-ZipDocuments $zip "mihomo-kill-switch-windows-$tag/" $docs 'Source ZIP' }
    finally { $zip.Dispose() }
}
if ($VerifyTag) {
    $ref = "refs/tags/$tag"
    $type = & git -C $root cat-file -t $ref
    if ($LASTEXITCODE -ne 0 -or $type -cne 'tag') { throw "Missing annotated tag $tag" }
    foreach ($name in $docs) {
        $blob = & git -C $root rev-parse --verify "${ref}:$name"
        if ($LASTEXITCODE -ne 0 -or !$blob) { throw "Missing tag document: $name" }
        $current = & git -C $root hash-object --no-filters -- "$root\$name"
        if ($LASTEXITCODE -ne 0 -or $blob -cne $current) { throw "Tag document mismatch: $name" }
    }
}
"PASS $tag release documents (installer=$([bool]$Installer), source=$([bool]$SourceArchive), tag=$([bool]$VerifyTag))"
