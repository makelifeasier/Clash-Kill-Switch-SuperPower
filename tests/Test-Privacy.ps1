#Requires -Version 5.1
[CmdletBinding()]
param([Parameter(Mandatory)][string]$OutputDirectory, [switch]$Preview)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$src = Join-Path $root 'privacy'
$csc = Join-Path $env:windir 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
$file = Join-Path $OutputDirectory 'PrivacyTests.exe'
$code = @('PrivacyFilters.cs','PrivacyStore.cs','PrivacyForm.cs','PrivacyProbe.cs') | ForEach-Object {Join-Path $src $_}
& $csc /nologo /target:exe /platform:x64 /main:PrivacyTests /codepage:65001 /r:System.Drawing.dll /r:System.Windows.Forms.dll /r:System.Web.Extensions.dll "/resource:$src\WebRTC.html,WebRTC.html" "/out:$file" "$root\KillSwitch.cs" "$PSScriptRoot\PrivacyTests.cs" @code
if ($LASTEXITCODE) { throw 'Privacy test build failed.' }
if ($Preview) { & $file $OutputDirectory } else { & $file }
if ($LASTEXITCODE) { throw 'Privacy checks failed.' }

# Exercise the exact tray message decoder without loading the UI or modifying policy.
$parseErrors = $null
$ast = [Management.Automation.Language.Parser]::ParseFile((Join-Path $root 'Tray.ps1'),[ref]$null,[ref]$parseErrors)
$decoder = @($ast.EndBlock.Statements | Where-Object { $_ -is [Management.Automation.Language.FunctionDefinitionAst] -and $_.Name -eq 'Get-PrivacyReviewMessage' })
if ($parseErrors -or $decoder.Count -ne 1) { throw 'Privacy review decoder missing.' }
. ([scriptblock]::Create($decoder[0].Extent.Text))
function T($cn,$en) { return $en }
foreach ($pair in @(@(0,'^$'),@(2,'^Edge .+Version changed'),@(32,'^Edge .+Installation or policy'),
    @(130,'^Edge, Firefox .+Installation or policy'),@(255,'^Chrome, Edge, Brave, Firefox .+Installation or policy'),@(257,'^Privacy review failed'))) {
    if ((Get-PrivacyReviewMessage $pair[0]) -notmatch $pair[1]) { throw "Privacy alert mismatch $($pair[0])." }
}
Write-Output 'PASS 6 privacy notification checks'
