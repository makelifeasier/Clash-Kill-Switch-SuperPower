#Requires -Version 5.1
[CmdletBinding()]
param([string]$GoExe="go.exe",[Parameter(Mandatory)][string]$OutputDirectory,[string]$ManagedCoreDirectory)
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
$csc=Join-Path $env:windir 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
[void][IO.Directory]::CreateDirectory($OutputDirectory)
$files=@(Get-ChildItem -LiteralPath "$root\service" -Filter '*.cs' | ForEach-Object FullName) + @("$PSScriptRoot\service\RestrictedProxyProbe.cs","$root\KillSwitch.cs")
$exe="$OutputDirectory\RestrictedProxyProbe.exe"
& $csc /nologo /codepage:65001 /target:exe /platform:anycpu /warn:4 "/out:$exe" /main:MihomoAppGuard.Tests.RestrictedProxyProbe /r:System.dll /r:System.Core.dll /r:System.ServiceProcess.dll /r:System.Web.Extensions.dll @files
if($LASTEXITCODE){throw 'Probe compile failed.'}
$fixture="$OutputDirectory\fixture.exe"
$env:GOWORK='off'
$env:GOENV='off'
$env:CGO_ENABLED='0'
$env:GOTOOLCHAIN='local'
& $GoExe build -trimpath -o $fixture "$PSScriptRoot\service\probe\main.go"
if ($LASTEXITCODE) { throw 'Native fixture build failed.' }
$run=@($OutputDirectory,$fixture)
if($ManagedCoreDirectory){
    $core=Join-Path $ManagedCoreDirectory 'verge-mihomo.exe'
    $pin=Get-Content "$root\release\version.json" -Raw -Encoding UTF8|ConvertFrom-Json
    if((Get-FileHash -LiteralPath $core).Hash -cne $pin.coreSha256){throw 'Unapproved test core.'}
    $run+=$core
}
& $exe @run
if($LASTEXITCODE){throw 'Restricted proxy integration failed.'}
