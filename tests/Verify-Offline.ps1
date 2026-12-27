#Requires -Version 5.1
<#
.SYNOPSIS
One-shot offline verification for the Application Protection branch. Safe on a host:
no WFP changes, no service installation, no TUN or system network changes.
Privacy tests use loopback only, with a disposable HKCU key and a temporary directory.

.STEPS
  1. Parse every PowerShell script with the PowerShell parser.
  2. Compile KillSwitch.cs alone (legacy Global Protection library).
  3. Build MihomoAppGuard.exe and test privacy policy recovery with fake filters.
  4. Check the tray warning and safe launch controls offline.
  5. Compile and run the offline AppGuard tests.
  6. Verify the legacy global entry point independently.
  7. Verify handling of controller modes and asynchronous tray results.
  8. Compile the guest probe and echo peer (compile only).
  9. Exercise the optional desktop integration with local fixtures.
  10. Build a payload zip from the release whitelist and build the installer from it.
#>
[CmdletBinding()]
param([string]$OutputDirectory, [string]$ManagedCoreDirectory)

$ErrorActionPreference = 'Stop'
if (-not $OutputDirectory) { $OutputDirectory = Join-Path (Split-Path -Parent $PSScriptRoot) 'build' }
$root = Split-Path -Parent $PSScriptRoot
$csc = Join-Path $env:windir 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
$ps = Join-Path $env:windir 'System32\WindowsPowerShell\v1.0\powershell.exe'
[void](New-Item -ItemType Directory -Force -Path $OutputDirectory)
$results = New-Object System.Collections.Generic.List[object]

function Step([string]$name, [scriptblock]$body) {
    $sw = [Diagnostics.Stopwatch]::StartNew()
    try {
        $out = & $body 2>&1 | Out-String
        $results.Add([pscustomobject]@{ Step = $name; Result = 'PASS'; Seconds = [math]::Round($sw.Elapsed.TotalSeconds, 1); Detail = '' })
        Write-Host "PASS $name"
        if ($out.Trim()) { Write-Host $out.TrimEnd() }
    } catch {
        $results.Add([pscustomobject]@{ Step = $name; Result = 'FAIL'; Seconds = [math]::Round($sw.Elapsed.TotalSeconds, 1); Detail = $_.Exception.Message })
        Write-Host "FAIL $name`n$($_.Exception.Message)" -ForegroundColor Red
    }
}

function Invoke-Child([string]$script, [string[]]$arguments) {
    $all = @('-NoProfile', '-File', $script) + $arguments
    $ErrorActionPreference = 'Continue'   # native stderr is data; the exit code decides
    $out = & $ps @all 2>&1
    $code = $LASTEXITCODE
    $ErrorActionPreference = 'Stop'
    if ($code -ne 0) {
        throw "$([IO.Path]::GetFileName($script)) exited with ${code}:`n$($out | Out-String)"
    }
    $out | Out-String | Write-Output
}

Step 'Parse PowerShell scripts' {
    $bad = @()
    foreach ($f in Get-ChildItem -LiteralPath $root -Recurse -Filter '*.ps1' | Where-Object { $_.FullName -notlike "$OutputDirectory*" }) {
        $t = $null; $e = $null
        [void][System.Management.Automation.Language.Parser]::ParseFile($f.FullName, [ref]$t, [ref]$e)
        if ($e.Count -gt 0) { $bad += "$($f.FullName): $($e[0].Message) (line $($e[0].Extent.StartLineNumber))" }
        else { "parsed $($f.FullName.Substring($root.Length + 1))" }
    }
    if ($bad) { throw ($bad -join "`n") }
}

Step 'Compile KillSwitch.cs (Global Protection)' {
    $lib = Join-Path $OutputDirectory 'GlobalBaseline.dll'
    $ErrorActionPreference = 'Continue'
    $log = & $csc /nologo /target:library "/out:$lib" (Join-Path $root 'KillSwitch.cs') 2>&1
    if ($LASTEXITCODE -ne 0) { throw ($log | Out-String) }
    $log | Out-String
}

Step 'Build MihomoAppGuard.exe' { Invoke-Child (Join-Path $root 'service\Build-Service.ps1') @('-OutputDirectory', $OutputDirectory) }

Step 'Browser privacy and IPv6 recovery' { Invoke-Child (Join-Path $PSScriptRoot 'Test-Privacy.ps1') @('-OutputDirectory', $OutputDirectory) }
Step 'Tray application protection' { Invoke-Child (Join-Path $PSScriptRoot 'Test-AppProtection.ps1') @('-OutputDirectory', $OutputDirectory) }
Step 'Tray startup and scheduled task readback' { Invoke-Child (Join-Path $PSScriptRoot 'Test-TrayStartup.ps1') @() }
Step 'Options layout and application scrolling' { Invoke-Child (Join-Path $PSScriptRoot 'Test-TrayLayout.ps1') @() }

Step 'AppGuard offline tests' { Invoke-Child (Join-Path $PSScriptRoot 'Test-AppGuard.ps1') @('-OutputDirectory', $OutputDirectory) }

Step 'Legacy Global Protection entry point' { Invoke-Child (Join-Path $PSScriptRoot 'Test-LegacyEntry.ps1') @() }

Step 'Console barrier lifecycle' { Invoke-Child (Join-Path $PSScriptRoot 'Test-ConsoleHold.ps1') @() }
Step 'Block event classification and redaction' { Invoke-Child (Join-Path $PSScriptRoot 'Test-BlockFilters.ps1') @('-OutputDirectory', $OutputDirectory) }
Step 'Block reports and private copy' { Invoke-Child (Join-Path $PSScriptRoot 'Test-BlockReport.ps1') @() }
Step 'Local diagnosis, recovery and release' { Invoke-Child (Join-Path $PSScriptRoot 'Test-LocalDiagnostics.ps1') @() }
Step 'Resident tray decisions' { Invoke-Child (Join-Path $PSScriptRoot 'Test-ResidentTray.ps1') @() }
Step 'Managed core compatibility' { Invoke-Child (Join-Path $PSScriptRoot 'Test-ManagedCore.ps1') @() }
Step 'Rule core setup and maintenance' { Invoke-Child (Join-Path $PSScriptRoot 'Test-RuleCore.ps1') @() }
Step 'Signed core updates' { Invoke-Child (Join-Path $PSScriptRoot 'Test-CoreUpdates.ps1') @() }
Step 'Signed application updates' {
    Invoke-Child (Join-Path $PSScriptRoot 'Test-AppUpdates.ps1') @()
    Invoke-Child (Join-Path $PSScriptRoot 'Test-UpdateExpiry.ps1') @()
    Invoke-Child (Join-Path $PSScriptRoot 'Test-BuildProvenance.ps1') @()
}
Step 'Core update candidate discovery' { Invoke-Child (Join-Path $PSScriptRoot 'Test-CoreCandidate.ps1') @() }
Step 'Resident installer safety' { Invoke-Child (Join-Path $PSScriptRoot 'Test-ResidentInstaller.ps1') @() }
Step 'Maintenance tray and async update' { Invoke-Child (Join-Path $PSScriptRoot 'Test-MaintenanceTray.ps1') @() }
Step 'Activation barrier handoff' { Invoke-Child (Join-Path $PSScriptRoot 'Test-ActivationHold.ps1') @() }

Step 'Local activation decisions under simulated WFP' {
    Invoke-Child (Join-Path $PSScriptRoot 'Test-Rc3Resources.ps1') @('-SelfTest')
    Invoke-Child (Join-Path $PSScriptRoot 'Test-Rc3Activation.ps1') @('-OutputFile', (Join-Path $OutputDirectory 'activation-decisions.json'))
}
Step 'Tray status and mode readback' { Invoke-Child (Join-Path $PSScriptRoot 'Test-ModeReadback.ps1') @() }
Step 'Hot mode handoff' { Invoke-Child (Join-Path $PSScriptRoot 'Test-HotHandoff.ps1') @() }
Step 'Hot switch selection and connection cleanup' { Invoke-Child (Join-Path $PSScriptRoot 'Test-HotConnections.ps1') @() }

Step 'Guest evidence controls' { Invoke-Child (Join-Path $PSScriptRoot 'Test-GuestEvidence.ps1') @('-OutputDirectory', $OutputDirectory) }
Step 'Compile guest tooling (no execution)' {
    foreach ($src in @('GuestProbe.cs', 'EchoPeer.cs')) {
        $path = Join-Path $PSScriptRoot "guest\$src"
        if (!(Test-Path -LiteralPath $path)) { throw "Missing $path" }
        $out = Join-Path $OutputDirectory ([IO.Path]::ChangeExtension($src, '.exe'))
        $ErrorActionPreference = 'Continue'
        $log = & $csc /nologo /target:exe "/out:$out" /r:System.dll /r:System.Core.dll $path 2>&1
        if ($LASTEXITCODE -ne 0) { throw ($log | Out-String) }
        "built $out"
    }
}

Step 'Desktop integration and compatibility' {
    Invoke-Child (Join-Path $PSScriptRoot 'Test-DesktopIntegration.ps1') @('-OutputDirectory', $OutputDirectory)
}
Step 'Build installer from whitelist payload' {
    $packageArgs = @('-OutputDirectory', $OutputDirectory)
    if ($ManagedCoreDirectory) { $packageArgs += @('-ManagedCoreDirectory', $ManagedCoreDirectory) }
    Invoke-Child (Join-Path $root 'installer\Build-Package.ps1') $packageArgs
}

Write-Host ''
$results | Format-Table -AutoSize | Out-String | Write-Host
$results | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $OutputDirectory 'verify-offline.json') -Encoding UTF8
if (@($results | Where-Object Result -ne 'PASS').Count -gt 0) { exit 1 }
'ALL OFFLINE CHECKS PASSED'
