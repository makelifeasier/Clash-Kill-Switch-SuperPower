#Requires -Version 5.1
[CmdletBinding()]
param([Parameter(Mandatory)][string]$OutputDirectory)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$csc = Join-Path $env:windir 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
$file = Join-Path $OutputDirectory 'BlockFilters.exe'
& $csc /nologo /target:exe /platform:x64 /codepage:65001 "/out:$file" "$root\KillSwitch.cs" "$root\privacy\PrivacyFilters.cs" "$PSScriptRoot\BlockFilters.cs"
if ($LASTEXITCODE) { throw 'Block filter test build failed.' }
& $file
if ($LASTEXITCODE) { throw 'Block filter tests failed.' }
