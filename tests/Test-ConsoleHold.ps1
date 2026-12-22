#requires -Version 5.1
# Run the console entry block with local doubles. No elevation, WFP or network access.
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$path = Join-Path $root 'Clash-Kill-Switch.ps1'
$errors = $null
$ast = [Management.Automation.Language.Parser]::ParseFile($path, [ref]$null, [ref]$errors)
if ($errors) { throw $errors[0] }
$defs = $ast.EndBlock.Statements | Where-Object { $_ -is [Management.Automation.Language.FunctionDefinitionAst] }
foreach ($name in 'Test-InteractiveProtectionConsole','Wait-ConsoleHoldRelease') {
    $def = $defs | Where-Object Name -eq $name
    . ([scriptblock]::Create($def.Extent.Text))
}
$code = $ast.Extent.Text
$entry = $code.Substring($code.IndexOf('$activeMutex = Enter-NamedMutex'))
$entry = $entry.Replace('[ClashKillSwitch]::HoldForModeTransition($false)', '(New-FakeHold)')
if ($entry -match '\[ClashKillSwitch\]') { throw 'Unexpected native call in console fixture.' }
$entry = [scriptblock]::Create($entry)

# Exercise the actual console eligibility function using synthetic host flags.
$detector = (Get-Command Test-InteractiveProtectionConsole).Definition
$detector = $detector.Replace('$Host.Name', "'ConsoleHost'").Replace('[Environment]::UserInteractive', '$true')
$detector = $detector.Replace('[Console]::IsInputRedirected', '$redirected').Replace('[Console]::IsOutputRedirected', '$false')
$detector = [scriptblock]::Create($detector.Replace('[Environment]::GetCommandLineArgs()', '$invocation'))
$invocation = @('powershell.exe', '-NoProfile', '-File', 'Clash-Kill-Switch.ps1')
$redirected = $true
if (& $detector) { throw 'Accepted redirected terminal.' }
$redirected = $false
if (!(& $detector)) { throw 'Rejected attached terminal.' }
$invocation = @('powershell.exe', '-NonI', '-File', 'Clash-Kill-Switch.ps1')
if (& $detector) { throw 'Accepted noninteractive terminal.' }
$invocation = @('powershell.exe', '-WindowStyle', 'Hidden', '-File', 'Clash-Kill-Switch.ps1')
if (& $detector) { throw 'Accepted hidden terminal.' }
'PASS console eligibility (4 cases)'

function Enter-NamedMutex { $events.Add('mutex'); return 'mutex' }
function Exit-NamedMutex { $events.Add('unlock') }
function Resolve-EffectiveSettings { @{ PinUpstreamIps = $strong; PacketLayerLock = $strong } }
function Test-InteractiveProtectionConsole { $events.Add('console'); return $interactive }
function New-FakeHold {
    $events.Add('block')
    $h = [pscustomobject]@{ Calls = $events }
    $h | Add-Member ScriptMethod Dispose { $this.Calls.Add('release') }
    return $h
}
function Start-Protection {
    $events.Add('start')
    if (!$succeed) { throw 'start failed' }
    $session = [pscustomobject]@{ Calls = $events }
    $session | Add-Member ScriptMethod Dispose { $this.Calls.Add('dispose') }
    return @{Session=$session; TunIfIndex=1; UpstreamSummary='fixture'}
}
function Get-SublayerAuditSummary { @{ Summary='fixture' } }
function Write-Host {}
function Read-Host {
    $events.Add('read')
    if ($answers.Count -eq 0) { throw 'Unexpected prompt.' }
    return $answers.Dequeue()
}
function Check-Entry($strong, $interactive, $succeed, $values, $expected, $errorPrefix) {
    $events = [Collections.Generic.List[string]]::new()
    $answers = [Collections.Queue]::new()
    foreach ($value in $values) { $answers.Enqueue($value) }
    $failure = ''
    try { & $entry } catch { $failure = $_.Exception.Message }
    if (($events -join ',') -ne $expected -or $answers.Count -or $failure -notlike $errorPrefix) {
        throw "Unexpected lifecycle: $events ($failure)"
    }
}
Check-Entry $true $false $false @() 'mutex,console,unlock' 'Strong console protection requires*'
Check-Entry $true $true $false @('', 'cancel', 'RELEASE') 'mutex,console,block,start,read,read,read,release,unlock' 'start failed'
Check-Entry $true $true $false @(,$null) 'mutex,console,block,start,read,release,unlock' 'start failed'
Check-Entry $true $true $true @('') 'mutex,console,block,start,release,read,dispose,unlock' ''
Check-Entry $false $false $false @() 'mutex,start,unlock' 'start failed'
'PASS console activation hold lifecycle (5 cases)'
