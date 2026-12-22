#Requires -Version 5.1
param([Parameter(Mandatory)][string]$OutputDirectory)
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
Add-Type -AssemblyName System.Windows.Forms,System.Drawing
function T ($zh,$en) { $en }
function Set-SecondaryButtonStyle($button) {}
$networkPage=[Windows.Forms.Panel]::new()
$networkPage.SetBounds(0,0,572,368)
$startupCard=[Windows.Forms.Panel]::new()
$startupCard.SetBounds(2,220,542,96)
$script:saved=$false
$script:opened=@()
$script:state='Absent'
$script:confirm=$false
$script:count=0
function Assert-Case($ok,$name) { if (!$ok) { throw "Failed $name" }; $script:count++ }

. (Join-Path $root 'DesktopIntegration.ps1')
function Get-DesktopPreference { $script:saved }
function Save-DesktopPreference([bool]$enabled) { $script:saved=$enabled }
function Get-DesktopInstallation { $script:state }
function Confirm-DesktopDownload($installation) { $script:confirm }
function Invoke-DesktopShell($path,$directory) { $script:opened+=,$path }
function Set-ProtectionRow([bool]$show) { $script:row=$show }
Initialize-DesktopIntegration
$d=$script:companion
try {
    Assert-Case (!$d.Entry.Visible -and !$d.Option.Checked -and !$script:row) 'hidden by default'
    Open-DesktopCompanion
    Assert-Case (!$script:opened.Count) 'disabled option cannot launch'
    $d.Option.Checked=$true
    Assert-Case ($d.Entry.Visible -and $script:saved -and $script:row -and !$script:opened.Count) 'opt in shows shortcut without launching'
    Assert-Case ($d.Entry.Right -le $networkPage.Width -and $d.Entry.Bottom -le $networkPage.Height) 'entry fits bottom row'
    $d.Entry.PerformClick()
    Assert-Case (!$script:opened.Count) 'download requires affirmative selection'
    $script:confirm=$true
    $d.Entry.PerformClick()
    Assert-Case ($script:opened.Count -eq 1 -and $script:opened[0] -ceq $d.Downloads) 'missing installation opens only its release page'
    $script:state='Untrusted'
    $d.Entry.PerformClick()
    Assert-Case ($script:opened.Count -eq 2 -and $script:opened[1] -ceq $d.Downloads) 'untrusted path never executes'
    $script:state='Installed'
    $d.Entry.PerformClick()
    Assert-Case ($script:opened.Count -eq 3 -and $script:opened[2] -ceq $d.Exe) 'opens only standalone panel'
    $d.Option.Checked=$false
    Open-DesktopCompanion
    Assert-Case (!$d.Entry.Visible -and !$script:saved -and !$script:row -and $script:opened.Count -eq 3) 'opt out hides only shortcut'
    $source=Get-Content (Join-Path $root 'DesktopIntegration.ps1') -Raw
    Assert-Case ($source -notmatch '--relay|--safe-launch|--integration-status|Invoke-RestMethod|Windows.Forms.Timer') 'no relay, launch or polling from network tray'
    $pack=Get-Content (Join-Path $root 'installer\Build-Package.ps1') -Raw
    Assert-Case ($pack -notmatch 'Dispatcher|Firefox' -and $pack -match 'DesktopIntegration.ps1') 'standalone installation remains separate'
    "PASS $script:count standalone shortcut checks"
} finally {
    $networkPage.Dispose()
    $startupCard.Dispose()
}
