#Requires -Version 5.1
<#
.SYNOPSIS
Builds MihomoAppGuard.exe (service, session host and CLI) for .NET Framework with the pinned Roslyn SDK.
Opens no WFP session and installs nothing.
#>
[CmdletBinding()]
param(
    [string]$OutputDirectory
)

$ErrorActionPreference = 'Stop'
if (-not $OutputDirectory) { $OutputDirectory = Join-Path (Split-Path -Parent $PSScriptRoot) 'build' }
$sources = @(
    'AppGuard.Policy.cs', 'AppGuard.Plan.cs', 'AppGuard.Wfp.cs', 'AppGuard.Net.cs',
    'AppGuard.Isolation.cs', 'AppGuard.IsolatedLaunch.cs', 'AppGuard.Strict.cs', 'AppGuard.Ownership.cs',
    'AppGuard.RestrictedProxy.cs', 'AppGuard.Verify.cs', 'AppGuard.Ipc.cs', 'AppGuard.Engine.cs', 'AppGuard.SystemDns.cs', 'AppGuard.PackageTagPolicy.cs', 'AppGuard.PackageProcessTags.cs', 'AppGuard.Service.cs'
) | ForEach-Object { Join-Path $PSScriptRoot $_ }
$sources += Join-Path (Split-Path -Parent $PSScriptRoot) 'KillSwitch.cs'

[void](New-Item -ItemType Directory -Force -Path $OutputDirectory)
$out = Join-Path $OutputDirectory 'MihomoAppGuard.exe'
$compiler = Join-Path (Split-Path -Parent $PSScriptRoot) 'installer\Invoke-ReleaseCompiler.ps1'
$cscArgs = @('/target:exe', '/platform:anycpu', '/warn:4', "/out:$out") + $sources
& $compiler -FrameworkReferences 'System.ServiceProcess','System.Web.Extensions' -CompilerArguments $cscArgs
$hash = (Get-FileHash -LiteralPath $out -Algorithm SHA256).Hash.ToLowerInvariant()
Write-Output "SERVICE_EXE=$out"
Write-Output "SERVICE_SHA256=$hash"
