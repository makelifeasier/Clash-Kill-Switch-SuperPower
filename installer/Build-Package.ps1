#Requires -Version 5.1
# Stage a flat runtime package from tested outputs, without rebuilding the service.
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$OutputDirectory,
    [string]$ManagedCoreDirectory
)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$OutputDirectory = (Resolve-Path -LiteralPath $OutputDirectory).Path
$stage = Join-Path $OutputDirectory 'payload'
$inputs = [ordered]@{}
function Add-RuntimeFiles([string]$directory, [string[]]$names) {
    foreach ($name in $names) {
        $path = Join-Path $directory $name
        if (!(Test-Path -LiteralPath $path -PathType Leaf)) { throw "Missing runtime input: $path" }
        if ($name.EndsWith('.ps1')) {
            $bytes = [IO.File]::ReadAllBytes($path)
            $bom = $bytes.Length -ge 3 -and $bytes[0] -eq 0xef -and $bytes[1] -eq 0xbb -and $bytes[2] -eq 0xbf
            if (!$bom -and [Text.Encoding]::UTF8.GetString($bytes) -match '[^\u0000-\u007f]') {
                throw "$name contains non-ASCII text and needs a UTF-8 BOM for Windows PowerShell 5.1."
            }
        }
        $inputs.Add($name, $path)
    }
}

Add-RuntimeFiles $root @('TrayEntry.ps1','Clash-Kill-Switch.ps1','Tray.ps1','TrayView.ps1','AppProtection.ps1','DesktopIntegration.ps1','ManagedCore.ps1','CoreUpdates.ps1','AppUpdates.ps1','KillSwitch.cs','MihomoGuard.ico','README.md','PRIVACY.md','LICENSE')
$privacy = Join-Path $root 'privacy'
$csc = Join-Path $env:windir 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
$code = @('PrivacyStore.cs','PrivacyFilters.cs','PrivacyProbe.cs','PrivacyForm.cs') | ForEach-Object { Join-Path $privacy $_ }
& $csc /nologo /codepage:65001 /target:winexe /optimize+ /platform:x64 /r:System.Drawing.dll /r:System.Windows.Forms.dll `
    "/out:$OutputDirectory\MihomoPrivacy.exe" "/win32icon:$root\MihomoGuard.ico" "/win32manifest:$PSScriptRoot\app.manifest" `
    "/resource:$privacy\WebRTC.html,WebRTC.html" "$root\KillSwitch.cs" @code
if ($LASTEXITCODE) { throw 'Browser privacy panel compilation failed.' }
Add-RuntimeFiles $OutputDirectory @('MihomoAppGuard.exe','MihomoPrivacy.exe')
if ($ManagedCoreDirectory) {
    Add-RuntimeFiles $ManagedCoreDirectory @('verge-mihomo.exe','managed-core.sha256')
    Add-RuntimeFiles (Join-Path $root 'core') @('MIHOMO-LICENSE.txt','MIHOMO-NOTICE.md')
}

# Only refresh known files. Never recursively delete an output folder supplied by the caller.
if (Test-Path -LiteralPath $stage) {
    $dir = Get-Item -LiteralPath $stage -Force
    if (!$dir.PSIsContainer -or ($dir.Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw "Invalid staging path: $stage" }
    foreach ($item in Get-ChildItem -LiteralPath $stage -Force) {
        if ($item.PSIsContainer -or !$inputs.Contains($item.Name) -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
            throw "Unexpected entry in payload staging area. Use a clean output directory: $($item.Name)"
        }
    }
} else { [void](New-Item -ItemType Directory -Path $stage) }
foreach ($file in $inputs.Values) { Copy-Item -LiteralPath $file -Destination $stage -Force }
if ($ManagedCoreDirectory) {
    $expected = (Get-Content -LiteralPath (Join-Path $stage 'managed-core.sha256') -Raw).Trim()
    if ($expected -notmatch '^[a-fA-F0-9]{64}$' -or (Get-FileHash -LiteralPath (Join-Path $stage 'verge-mihomo.exe') -Algorithm SHA256).Hash -ine $expected) {
        throw 'The approved Mihomo binary does not match its managed manifest.'
    }
}
$zip = Join-Path $OutputDirectory 'payload-check.zip'
if (Test-Path -LiteralPath $zip) { Remove-Item -LiteralPath $zip -Force }
Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
$archive = [IO.Compression.ZipFile]::Open($zip, [IO.Compression.ZipArchiveMode]::Create)
try {
    foreach ($name in $inputs.Keys) {
        [void][IO.Compression.ZipFileExtensions]::CreateEntryFromFile($archive, (Join-Path $stage $name), $name)
    }
} finally { $archive.Dispose() }
& (Join-Path $PSScriptRoot 'Build-Installer.ps1') -PayloadZip $zip -OutputExe (Join-Path $OutputDirectory 'setup-check.exe')
