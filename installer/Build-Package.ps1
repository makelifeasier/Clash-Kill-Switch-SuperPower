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
# Different .NET runtimes can emit different Deflate streams for the same input.
# Use the same Windows PowerShell compression library in all Windows build jobs.
if ($PSVersionTable.PSEdition -ne 'Desktop') {
    $desktop = Join-Path ([Environment]::GetFolderPath('System')) 'WindowsPowerShell\v1.0\powershell.exe'
    $desktopArgs = @('-NoProfile', '-NonInteractive', '-File', $PSCommandPath, '-OutputDirectory', $OutputDirectory)
    if ($ManagedCoreDirectory) {
        $desktopArgs += @('-ManagedCoreDirectory', (Resolve-Path -LiteralPath $ManagedCoreDirectory).Path)
    }
    & $desktop @desktopArgs
    if ($LASTEXITCODE) { throw 'Windows PowerShell package build failed.' }
    return
}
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
$code = @('PrivacyStore.cs','PrivacyFilters.cs','PrivacyProbe.cs','PrivacyForm.cs') | ForEach-Object { Join-Path $privacy $_ }
$cscArgs = @(
    '/target:winexe', '/platform:x64',
    "/out:$OutputDirectory\MihomoPrivacy.exe", "/win32icon:$root\MihomoGuard.ico", "/win32manifest:$PSScriptRoot\app.manifest",
    '/resource:WebRTC.html,WebRTC.html', "$root\KillSwitch.cs"
) + $code
# Avoid interpreting commas in a source path as /resource delimiters.
Push-Location -LiteralPath $privacy
try {
    & "$PSScriptRoot\Invoke-ReleaseCompiler.ps1" -FrameworkReferences 'System.Drawing','System.Windows.Forms' -CompilerArguments $cscArgs
} finally { Pop-Location }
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
        # CreateEntryFromFile copies the checkout/build time into the ZIP.
        $entry = $archive.CreateEntry($name, [IO.Compression.CompressionLevel]::Optimal)
        $entry.LastWriteTime = [DateTimeOffset]::new(2000, 1, 1, 0, 0, 0, [TimeSpan]::Zero)
        $inputFile = [IO.File]::OpenRead((Join-Path $stage $name))
        try {
            $outputFile = $entry.Open()
            try { $inputFile.CopyTo($outputFile) } finally { $outputFile.Dispose() }
        } finally { $inputFile.Dispose() }
    }
} finally { $archive.Dispose() }
& (Join-Path $PSScriptRoot 'Build-Installer.ps1') -PayloadZip $zip -OutputExe (Join-Path $OutputDirectory 'setup-check.exe')
