#Requires -Version 5.1
[CmdletBinding()]
param([string]$PayloadZip, [string]$OutputExe)

$ErrorActionPreference = 'Stop'

$instDir = $PSScriptRoot
$cksDir = Split-Path -Parent $instDir
$outputsDir = Split-Path -Parent $cksDir
$documentCheck = Join-Path $cksDir 'tools\Test-ReleaseDocuments.ps1'
& $documentCheck
$zipPath = if ($PayloadZip) { (Resolve-Path -LiteralPath $PayloadZip).Path } else { Join-Path $outputsDir 'Clash-Kill-Switch-1.10.0-Windows.zip' }
$outExe = if ($OutputExe) { $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutputExe) } else { Join-Path $outputsDir 'Clash-Kill-Switch-v1.10.0-win-x64-Setup.exe' }
$outSha = "$outExe.sha256"
$icoPath = Join-Path $cksDir 'MihomoGuard.ico'
$manifestPath = Join-Path $instDir 'app.manifest'
$csPath = Join-Path $instDir 'Installer.cs'

if (-not (Test-Path -LiteralPath $zipPath -PathType Leaf)) {
    throw "Missing payload zip: $zipPath"
}

$references = @(
    'System.Xml', 'System.ServiceProcess', 'System.Web.Extensions',
    'System.Drawing', 'System.Windows.Forms', 'System.IO.Compression', 'System.IO.Compression.FileSystem'
)
$cscArgs = @(
    '/target:winexe', '/platform:anycpu',
    "/out:$outExe", "/win32manifest:$manifestPath", "/win32icon:$icoPath",
    '/resource:payload.zip,payload.zip', '/resource:MihomoGuard.ico,MihomoGuard.ico',
    $csPath,
    (Join-Path $instDir 'Maintenance.cs'),
    (Join-Path $cksDir 'privacy\PrivacyStore.cs'),
    (Join-Path $cksDir 'privacy\PrivacyFilters.cs'),
    (Join-Path $cksDir 'KillSwitch.cs')
)
# Roslyn interprets commas in /resource as separators even in a quoted path.
# Supply fixed relative names from a private build directory for both resources.
$resourceDir = Join-Path ([IO.Path]::GetDirectoryName($outExe)) ("embed-" + [Guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($resourceDir)
try {
    [IO.File]::Copy($zipPath, "$resourceDir\payload.zip")
    [IO.File]::Copy($icoPath, "$resourceDir\MihomoGuard.ico")
    Push-Location -LiteralPath $resourceDir
    try {
        & "$instDir\Invoke-ReleaseCompiler.ps1" -FrameworkReferences $references -CompilerArguments $cscArgs
    } finally { Pop-Location }
} finally {
    [IO.File]::Delete("$resourceDir\payload.zip")
    [IO.File]::Delete("$resourceDir\MihomoGuard.ico")
    [IO.Directory]::Delete($resourceDir)
}

# Check what csc actually embedded, including externally supplied payload ZIPs.
if ($PSVersionTable.PSEdition -eq 'Desktop') {
    & $documentCheck -Installer $outExe
} else {
    & "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" -NonInteractive -NoProfile -File $documentCheck -Installer $outExe
    if ($LASTEXITCODE -ne 0) { throw 'Embedded document check failed.' }
}
$hash = (Get-FileHash -LiteralPath $outExe -Algorithm SHA256).Hash.ToLowerInvariant()
Set-Content -LiteralPath $outSha -Value "$hash  $([IO.Path]::GetFileName($outExe))" -Encoding ASCII
$bytes = (Get-Item -LiteralPath $outExe).Length
Write-Output ("SETUP_EXE=$outExe")
Write-Output ("SETUP_BYTES=$bytes")
Write-Output ("SETUP_SHA256=$hash")
