#Requires -Version 5.1
param([Parameter(Mandatory)][string]$OutputDirectory)
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
Add-Type -AssemblyName System.Windows.Forms,System.Drawing
function T ($zh,$en) { if ($script:IsZh) { $zh } else { $en } }
function Set-CardChrome($panel) {}
function Set-SecondaryButtonStyle($button) {}
function New-AppearanceFont { [Drawing.SystemFonts]::MessageBoxFont }
$appearance=@{Font='system'}
$errRed=[Drawing.Color]::Red
$okGreen=[Drawing.Color]::Green
$warnAmber=[Drawing.Color]::Orange
$textPrimary=$textMuted=[Drawing.Color]::Black
$homePage=[Windows.Forms.Panel]::new()
$homePage.SetBounds(0,0,572,368)
$script:count=0
function Assert-Case($ok,$name) { if (!$ok) { throw "Failed $name" }; $script:count++ }
. (Join-Path $root 'DesktopIntegration.ps1')
Initialize-DesktopIntegration
$d=$script:companion
try {
    Assert-Case ($d.Entry.Visible -and $d.Entry.Right -lt $homePage.Width -and $d.Entry.Bottom -lt $homePage.Height) 'permanent entry'
    $d.Panel.Visible=$true
    $d.Exe=Join-Path $OutputDirectory 'fake\ClaudeDesktopProtection.exe'
    $d.Legacy=Join-Path $OutputDirectory 'absent\ClaudeDesktopProtect.exe'
    Request-DesktopStatus
    Assert-Case ($d.Download.Visible -and !$d.Open.Visible -and !$d.Launch.Enabled -and !$d.Web) 'optional, no automatic downloads'
    $d.Legacy=Join-Path $OutputDirectory 'MihomoAppGuard.exe'
    Assert-Case ((Get-DesktopInstallation) -eq 'Legacy') 'legacy detection only'
    $d.Exe=$d.Legacy
    function Test-ProtectedExecutablePath([string]$path,[switch]$RequireTrustedAncestors) { $false }
    Assert-Case ((Get-DesktopInstallation) -eq 'Untrusted') 'refuse untrusted install'
    $now=[datetime]::UtcNow
    $r=@{Product='ClaudeDesktopProtection';SchemaVersion=1;State='Ready';Ready=$true;Enabled=$true;Linked=$false;ClashCompatible=$false;CheckedUtc=$now.ToString('o');ValidUntilUtc=$now.AddSeconds(45).ToString('o')}
    $json=$r|ConvertTo-Json -Compress|ConvertFrom-Json
    Assert-Case ((ConvertTo-DesktopStatus $json $now) -ceq 'Ready') 'standalone status JSON'
    $r.Linked=$true
    Assert-Case ((ConvertTo-DesktopStatus $r $now) -ceq 'Fault') 'linked without network protection'
    $r.ClashCompatible=$true
    Assert-Case ((ConvertTo-DesktopStatus $r $now) -ceq 'Ready') 'linked ready'
    foreach ($f in 'Product','SchemaVersion','Enabled','State','Ready','Linked','ClashCompatible','CheckedUtc','ValidUntilUtc') {
        $bad=$r.Clone();$bad.Remove($f)
        Assert-Case ((ConvertTo-DesktopStatus $bad $now) -cne 'Ready') "missing $f"
        $bad[$f]='false'
        Assert-Case ((ConvertTo-DesktopStatus $bad $now) -cne 'Ready') "invalid $f"
    }
    foreach ($offset in -10,31,90) {
        Assert-Case ((ConvertTo-DesktopStatus $r $now.AddSeconds($offset)) -cne 'Ready') 'stale or future'
    }
    $bad=$r.Clone();$bad.ValidUntilUtc=$now.ToString('o')
    Assert-Case ((ConvertTo-DesktopStatus $bad $now) -cne 'Ready') 'expired'
    foreach ($script:IsZh in $true,$false) {
        foreach ($mode in 'Disabled','NotRunning','Checking','Isolated','Fault','Unknown','Ready') {
            $s=$r.Clone(); $s.State=$mode; $s.Ready=$mode -eq 'Ready'
            $d.Snapshot=$s
            Set-DesktopDisplay (ConvertTo-DesktopStatus $s $now)
            Assert-Case ($d.Launch.Enabled -eq $s.Ready -and $d.Open.Visible -and !$d.Download.Visible -and $d.Caption.Text) "$mode visual state"
        }
    }
    $d.Snapshot=$bad
    Update-DesktopIntegration
    Assert-Case (!$d.Launch.Enabled) 'expired snapshot disables button'
    $src=Get-Content -LiteralPath (Join-Path $root 'installer\Build-Package.ps1') -Raw
    Assert-Case ($src -notmatch 'Dispatcher|Firefox' -and $src -match 'DesktopIntegration.ps1') 'runtime whitelist'
    $setup=Get-Content -LiteralPath (Join-Path $root 'installer\Installer.cs') -Raw
    Assert-Case ($setup.Contains('@"UserChoiceLatest\ProgId"') -and $setup.Contains('"UserChoice"') -and $setup.Contains('WebLinks.registered')) 'Windows default handler migration guards'
    "PASS $script:count optional desktop integration checks"
} finally {
    Stop-DesktopIntegration
    $homePage.Dispose()
}
