#Requires -Version 5.1
# GitHub hosted runners only. Never fetch test programs from the change under review.
[CmdletBinding()]
param([Parameter(Mandatory=$true)][string]$OfflineDirectory,
      [Parameter(Mandatory=$true)][string]$OutputDirectory)
$ErrorActionPreference='Stop'
if ($env:GITHUB_ACTIONS -ne 'true' -or !$env:RUNNER_TEMP) { throw 'Use Invoke-Assurance.ps1 locally.' }
$jar=Join-Path $env:RUNNER_TEMP "tla2tools-$([guid]::NewGuid().ToString('N')).jar"
$sha='660e7b331afbf57249801377f8352d12d953c838bf94e1dedd6b4c42bc6766c8'
$java=Join-Path $env:JAVA_HOME_17_X64 'bin\java.exe'
Invoke-WebRequest 'https://github.com/tlaplus/tlaplus/releases/download/v1.8.0/tla2tools.jar' -UseBasicParsing -OutFile $jar
if((Get-FileHash -LiteralPath $jar).Hash -ine $sha){throw 'TLC digest mismatch.'}
& "$PSScriptRoot\Invoke-Assurance.ps1" -JavaPath $java -TlaJar $jar -OfflineDirectory $OfflineDirectory -OutputDirectory $OutputDirectory
