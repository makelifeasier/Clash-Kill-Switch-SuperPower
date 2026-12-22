#Requires -Version 5.1
#Requires -PSEdition Desktop
# Read only. Use -Online for the public release, or -SiteDirectory and
# -ReleaseDirectory to check local manifests against the pinned installer.
[CmdletBinding()]
param([switch]$Online, [string]$SiteDirectory, [string]$ReleaseDirectory)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
. "$root\CoreUpdates.ps1"
. "$root\AppUpdates.ps1"

function Get-RenewalWindow([long]$expires, [long]$now) {
    $left = $expires - $now
    if ($left -le 0) { throw 'Update metadata expired.' }
    foreach ($days in 7,14,30) {
        if ($left -le 86400 * $days) { return $days }
    }
    return 0
}

function Read-ExpiryMetadata([string]$name, [int]$limit, [string]$directory) {
    if ($directory) {
        $file = Get-Item -LiteralPath (Join-Path $directory $name) -ErrorAction Stop
        if ($file.Length -gt $limit) { throw 'Oversized metadata.' }
        $bytes = [IO.File]::ReadAllBytes($file.FullName)
    } else {
        $stream = [IO.MemoryStream]::new()
        try {
            Receive-CoreFile "https://makelifeasier.github.io/Clash-Kill-Switch-SuperPower/$name" $stream $limit
            $bytes = $stream.ToArray()
        } finally { $stream.Dispose() }
    }
    return [Text.UTF8Encoding]::new($false,$true).GetString($bytes)
}

function Test-UpdateExpiry([switch]$Online, [string]$SiteDirectory, [string]$ReleaseDirectory) {
    if (($Online -and ($SiteDirectory -or $ReleaseDirectory)) -or
        (!$Online -and (!$SiteDirectory -or !$ReleaseDirectory))) {
        throw 'Use -Online or supply both -SiteDirectory and -ReleaseDirectory.'
    }
    $failed = @()
    foreach ($name in 'core-v1.json','app-v1.json') {
        try {
            $stage = 'load metadata'
            if ($name -eq 'core-v1.json') {
                $raw = Read-ExpiryMetadata $name 65536 $SiteDirectory
                $stage = 'signature, schema or validity'
                $doc = Read-CoreCatalog $raw
                if ($Online) {
                    # Existing installations still fetch the core catalog via the old Pages address.
                    $stage = 'client address or content mismatch'
                    $client = [IO.MemoryStream]::new()
                    try {
                        Receive-CoreFile 'https://makelifeasier.github.io/mihomo-kill-switch-windows/core-v1.json' $client 65536
                        if ([Text.UTF8Encoding]::new($false,$true).GetString($client.ToArray()) -cne $raw) {
                            throw 'Core catalog differs at the client address.'
                        }
                    } finally { $client.Dispose() }
                }
                $identity = 'serial ' + $doc.serial
            } else {
                $raw = Read-ExpiryMetadata $name 8192 $SiteDirectory
                if ($Online) {
                    $stage = 'read latest release'
                    $release = Get-LatestAppRelease
                    $stage = 'signature, schema, version or validity'
                    $doc = Read-AppUpdate $raw $release.Version
                    $stage = 'release size or digest mismatch'
                    if ($doc.sha256 -ine $release.Hash -or $doc.size -ne $release.Size) {
                        throw 'Application release mismatch.'
                    }
                } else {
                    $stage = 'load release pin'
                    $pin = Get-Content -LiteralPath "$root\release\version.json" -Encoding UTF8 -Raw | ConvertFrom-Json
                    $stage = 'signature, schema, version or validity'
                    $doc = Read-AppUpdate $raw $pin.version
                    $stage = 'installer or pin mismatch'
                    $setup = Get-Item -LiteralPath (Join-Path $ReleaseDirectory "Clash-Kill-Switch-v$($doc.version)-win-x64-Setup.exe")
                    if ($setup.VersionInfo.ProductVersion -cne $doc.version -or $pin.installerSha256 -cne $doc.sha256) {
                        throw 'Application release mismatch.'
                    }
                    $stream = $setup.OpenRead()
                    try { Confirm-AppImage $stream $doc } finally { $stream.Dispose() }
                }
                $identity = 'v' + $doc.version
            }
            $stage = 'expiration'
            $now = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
            [pscustomobject]@{
                Name = $name
                Revision = $identity
                ExpiresUtc = [DateTimeOffset]::FromUnixTimeSeconds($doc.expires).UtcDateTime.ToString('u')
                WarningDays = Get-RenewalWindow $doc.expires $now
            }
        } catch {
            # Always inspect both documents. Never relay arbitrary remote input into a CI annotation.
            $failed += "$name ($stage)"
        }
    }
    if ($failed.Count) { throw "Update metadata checks failed: $($failed -join ', ')" }
}

if ($MyInvocation.InvocationName -ne '.') { Test-UpdateExpiry @PSBoundParameters }
