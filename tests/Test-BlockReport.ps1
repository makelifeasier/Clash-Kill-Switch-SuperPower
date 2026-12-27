#Requires -Version 5.1
# Synthetic inputs only. No clipboard, policy writes, control requests or system events.
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
foreach ($file in 'Tray.ps1','TrayView.ps1','Clash-Kill-Switch.ps1') {
    $ast = [Management.Automation.Language.Parser]::ParseFile((Join-Path $root $file),[ref]$null,[ref]$null)
    foreach ($fn in $ast.EndBlock.Statements) {
        if ($fn -is [Management.Automation.Language.FunctionDefinitionAst] -and $fn.Name -in
            'T','Set-SecondaryButtonStyle','New-BlockReportWindow','Get-StrictExplanation','Get-BlockReason',
            'Format-DesktopDiagnostic','Format-BlockReport','Get-ProtectionTimeline','Get-CoreHelperFunctions','New-CoreHelperRunspace') {
            . ([scriptblock]::Create($fn.Extent.Text.Replace('$PSScriptRoot','$root')))
        }
    }
}
$checks=0
function Check($ok, $name) {
    if (!$ok) { throw "Block report failed - $name" }
    $script:checks++
}
$winBg=$btnBorder=$btnHover=[Drawing.Color]::LightGray
$cardBg=[Drawing.Color]::White
$textPrimary=[Drawing.Color]::Black
$form=[Windows.Forms.Form]::new()
$time=[datetime]::UtcNow
$tray=@{ ModeProtection=@{ Ok=$true; Mode='rule'; Events=@('12:33:57 started','12:34:56 conflict','PRIVATE') } }
$codes='global','global_transport4','global_transport6','global_packet4','global_packet6','global_dns',
    'resident','transition','rule','rule_ipv6','browser','app','proxy','proxy_hop','proxy_port','system_dns','dns_port','account','guest'
$rows=foreach ($reason in $codes) {
    @{ Utc=$time; App='LOCAL.exe'; Reason=$reason; Protocol='UDP'; RemotePort=64973 }
}
$sample=@{ At=$time.ToLocalTime(); Drops=@{ Status='ok'; Events=$rows }; UdpCount=9; Last=$time.ToLocalTime()
    Browsers=@{ 0=712; 1=101; 2=-1; 3=2 }; IPv6=1
    App=@{ Hosting='Persistent'; PolicyEnabled=$true; StrictExit=$true; RulesActive=$true; StrictIsolated=$true
        StrictState='Isolated'; StrictReason='ExitMismatch'; DnsState='CLOSED'
        StrictTransitions=@('2026-12-26 11:23:45 FirstHopMismatch','PRIVATE') } }
foreach ($script:IsZh in $true,$false) {
    $report=Format-BlockReport $sample $tray
    Check ($report.Overview.Contains('LOCAL.exe') -and $report.Details.Contains('UDP / 64973')) 'local attribution'
    Check ($report.Redacted -notmatch 'LOCAL\.exe|64973|PRIVATE') 'shared text must not contain program, port or arbitrary fields'
    Check ($report.Overview -match '拒绝 9 次|9 refusals') 'separate UDP window'
    Check ($report.Settings -match '出口核验结果不符|Exit mismatch') 'strict cause'
    Check ($report.Settings -match '系统 DNS 暂时关闭|System DNS closed') 'system DNS closed'
    Check ($report.Settings -match 'Chrome.*QUIC.*DoH' -and $report.Settings -match 'Firefox.*(点对点|Peer)') 'browser policy'
    Check ($report.Timeline -match '12:34:56' -and $report.Timeline -match '11:23:45') 'both timelines'
    foreach ($code in $codes) {
        $text=Get-BlockReason $code
        Check ($text -and $text -notmatch '未识别|Unrecognized' -and $report.Details.Contains($text)) $code
    }
    Check (!$report.Desktop) 'no desktop status without opt-in'
    $sample.Desktop=@{ State='Isolated'; Reason='ExitMismatch'; Linked=$true; Version='1.1.0' }
    $report=Format-BlockReport $sample $tray
    Check ($report.Desktop -match '核验站出口与要求不符|Probe site exit mismatch' -and $report.Desktop.Contains('1.1.0')) 'desktop independent detail'
    Check ($report.Redacted -notmatch 'Claude|1\.1\.0') 'desktop details stay local'
    $sample.Remove('Desktop')
    $win=New-BlockReportWindow $report
    try {
        $book=$win.Controls | Where-Object { $_ -is [Windows.Forms.TabControl] }
        Check ($book.TabPages.Count -eq 5) 'tab count'
        foreach ($page in $book.TabPages) {
            Check ($page.Controls[0].ReadOnly -and $page.Controls[0].Text.Length -gt 0) 'accessible read-only details'
        }
        $copy=$win.Controls | Where-Object { $_ -is [Windows.Forms.FlowLayoutPanel] } | ForEach-Object { $_.Controls[2] }
        Check ($copy.Tag[0] -ceq $report.Redacted) 'copy uses only redacted text'
    } finally { $win.Dispose() }
}
$form.Dispose()
$script:IsZh=$false
foreach ($status in 'empty','denied','partial','disabled','truncated','unavailable') {
    $report=Format-BlockReport @{ At=$time; Drops=@{ Status=$status; Events=@() } } @{}
    Check ($report.Overview -match 'Statistics unavailable' -and $report.Overview -notmatch 'No refusals') "missing core $status"
    Check (($report.Overview -match 'No matching product blocks') -eq ($status -eq 'empty')) "source status $status"
}
$sample.Drops.Events=@(@{ Utc=$time; Reason='rule'; Protocol='PRIVATE'; App='C:\PRIVATE\file.exe'; RemotePort=0 })
$sample.App.StrictReason='PRIVATE'
$sample.UdpCount=0
$sample.Last=$null
$masked=Format-BlockReport $sample $tray
Check (($masked.Values -join ' ') -notmatch 'PRIVATE' -and $masked.Overview -match 'No refusals') 'untrusted strings and zero count'
# Test the actual worker loader, without a WFP adapter in this test process.
$coreScriptPath=Join-Path $root 'Clash-Kill-Switch.ps1'
$SettingsPath=Join-Path $root 'settings.json'
$TunAlias='Meta'
$ClashExe=$CageExe=$MihomoConfig=$null
$ExplicitClashExe=$ExplicitCageExe=$false
function Format-TrayUpstream {}
$run=New-CoreHelperRunspace $false
$pipe=[PowerShell]::Create()
try {
    $pipe.Runspace=$run
    [void]$pipe.AddScript({
        function Test-ProtectedExecutablePath { $false }
        function Test-Path { $false }
        function Get-InstalledModeProtectionCore { @{ Hash=('A'*64) } }
        function Get-MihomoClientContext { @{ Pipe='local' } }
        function Invoke-MihomoPipeRequest($name,$path,$ExpectedCoreHash) {
            if ($name -ne 'local' -or $path -cne '/clashkill-interlock' -or $ExpectedCoreHash -ne ('A'*64)) { throw 'wrong request' }
            $fixture
        }
        foreach ($fixture in '{"version":1,"udpBlockedCount":2,"udpBlockedLastUnix":1700000000}',
            '{"version":1}', '{"version":1,"udpBlockedCount":-1,"udpBlockedLastUnix":1000}',
            '{"version":1,"udpBlockedCount":0,"udpBlockedLastUnix":0}') { Get-GuardEvidence $false }
    }.ToString(),$true)
    $out=$pipe.Invoke()
    Check (!$pipe.Streams.Error.Count -and $out.Count -eq 4) 'worker output'
    Check ($out[0].UdpCount -eq 2 -and $out[0].Last -is [DateTime] -and $null -eq $out[1].UdpCount -and
        $null -eq $out[2].UdpCount -and $out[3].UdpCount -eq 0) 'capability data contract'
} finally { $pipe.Dispose(); $run.Dispose() }
"PASS $checks block report checks"
