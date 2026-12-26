#Requires -Version 5.1
# Only the tray's decision functions run. No service, installed tray, WFP or
# network configuration calls. CPU load is a separate, bounded, same-user process.
# Network load uses one private loopback pair.
[CmdletBinding()]param(
    [string]$OutputFile,
    [string]$CpuWorker,
    [string]$SourceRoot,
    [switch]$Calibrate
)
$ErrorActionPreference='Stop'
if ($CpuWorker) {
    if ($CpuWorker -cnotmatch '^Local\\ClashKillBench-[a-f0-9]{32}$') {throw 'Unexpected workload ID.'}
    $done=[Threading.EventWaitHandle]::OpenExisting($CpuWorker)
    $ready=[Threading.EventWaitHandle]::OpenExisting($CpuWorker+'.ready')
    try {
        $timer=[Diagnostics.Stopwatch]::StartNew()
        $cycles=0
        [void]$ready.Set()
        while (!$done.WaitOne(0) -and $timer.ElapsedMilliseconds -lt 5000) {
            [Threading.Thread]::SpinWait(1024)
            $cycles++
        }
        if (!$done.WaitOne(0)) {throw 'Load deadline expired.'}
        [Console]::WriteLine($cycles)
    } finally { $ready.Dispose(); $done.Dispose() }
    exit 0
}
if (!$OutputFile) {throw 'Output file required.'}
if (!$SourceRoot) { $SourceRoot=Split-Path -Parent $PSScriptRoot }
if (Test-Path -LiteralPath $OutputFile) {throw 'Use a fresh output file.'}
if ('ClashKillSwitch' -as [type]) {throw 'Run in a fresh PowerShell process.'}
Add-Type -TypeDefinition @'
using System;
using System.Diagnostics;
using System.Net;
using System.Net.Sockets;
using System.Threading;

// No synthetic delays. These timestamps exercise the boundaries only.
public sealed class ClashKillSwitch
{
    public long ActivationCommittedTicks, ActivationVerifiedTicks;
    public bool Closed;
    public static bool Rule, Resident;
    public void ArmPreparedHold() { ActivationCommittedTicks = Stopwatch.GetTimestamp(); }
    public bool IsActivationHoldVerified()
    {
        if (Closed || ActivationCommittedTicks == 0) return false;
        if (ActivationVerifiedTicks == 0) ActivationVerifiedTicks = Stopwatch.GetTimestamp();
        return true;
    }
    public void Dispose() { if (Closed) throw new Exception("Duplicate release."); Closed = true; }
    public bool OwnsGlobalPacketPolicy() { return !Rule && !Closed; }
    public static bool RuleBoundaryVerified() { return Rule; }
    public static bool ModeInterlockHasObjects() { return false; }
    public static bool ResidentHasObjects() { return Resident; }
    public static bool ResidentVerified() { return Resident; }
    public static bool ResidentActive() { return Resident && !Rule; }
    public static bool ResidentRuleActive() { return Resident && Rule; }
}

public sealed class FixtureLoad : IDisposable
{
    private readonly Thread thread;
    private volatile bool done;
    private Exception failure;
    private long count;
    public long Count { get { return Interlocked.Read(ref count); } }
    public FixtureLoad(string load)
    {
        if (load != "loopback") return;
        thread = new Thread(delegate()
        {
            try
            {
                var listener = new TcpListener(IPAddress.Loopback, 0);
                listener.Start();
                try
                {
                    using (var tx = new TcpClient())
                    {
                        tx.Connect((IPEndPoint)listener.LocalEndpoint);
                        using (var rx = listener.AcceptTcpClient())
                        {
                            tx.NoDelay = true;
                            tx.SendTimeout = rx.ReceiveTimeout = 2000;
                            byte[] buf = new byte[4096];
                            NetworkStream input = rx.GetStream(), output = tx.GetStream();
                            while (!done)
                            {
                                output.Write(buf, 0, buf.Length);
                                for (int got = 0; got < buf.Length;)
                                {
                                    int n = input.Read(buf, got, buf.Length-got);
                                    if (n == 0) throw new Exception("Loopback closed.");
                                    got += n;
                                }
                                Interlocked.Increment(ref count);
                            }
                        }
                    }
                }
                finally { listener.Stop(); }
            }
            catch (Exception ex) { failure = ex; }
        });
        thread.IsBackground = true;
        thread.Start();
    }
    public void Dispose()
    {
        done = true;
        if (thread != null && !thread.Join(5000)) throw new Exception("Load did not end.");
        if (failure != null) throw new Exception("Load incomplete.", failure);
    }
}
'@
$required='Test-ActiveModeReceipt','Get-ResidentView','Start-ActivationGuard','Test-ActivationReplacement',
    'Enter-ActivationHold','Exit-ActivationHold','Complete-ActivationHold'
$inputFiles=[ordered]@{}
foreach ($file in 'Clash-Kill-Switch.ps1','Tray.ps1') {
    $path=Join-Path $SourceRoot $file
    $inputFiles[$file]=(Get-FileHash -LiteralPath $path).Hash
    $errors=$null
    $tree=[Management.Automation.Language.Parser]::ParseFile($path,[ref]$null,[ref]$errors)
    if ($errors) {throw 'Failed to parse source.'}
    foreach ($fn in $tree.EndBlock.Statements) {
        if ($fn -is [Management.Automation.Language.FunctionDefinitionAst] -and $fn.Name -in $required) {
            . ([scriptblock]::Create($fn.Extent.Text))
        }
    }
}
function T($cn,$en){$en}
function Measure-Decision([bool]$resident,[string]$mode) {
    [ClashKillSwitch]::Resident=$resident
    [ClashKillSwitch]::Rule=$mode -ceq 'rule'
    $hold=[ClashKillSwitch]::new()
    $state=@{PreparedActivation=$hold;Standby=$false}
    $workerState=@{}
    if ($mode -ceq 'global') {$workerState.Session=[ClashKillSwitch]::new()}
    $action=if ($resident) {'ResidentOn'} elseif ($mode -ceq 'rule') {'SelectRuleProtection'} else {'SelectGlobalProtection'}
    $receipt=@{Mode=$mode;Resident=$resident;ResidentActive=$resident;ResidentVerified=$resident;Ok=$true
        RuleBoundary=($mode -ceq 'rule');Held=$false;ProtectionReady=$true;AwaitingGlobal=$false
        Requested=$null;LegacySpecializedPolicy=$false}
    $request=[Diagnostics.Stopwatch]::GetTimestamp()
    Start-ActivationGuard $action
    $answer=@{ModeProtection=$receipt;ActivationId=$workerState.ActivationId;ArmedMode=$mode}
    Complete-ActivationHold $action $answer
    $ready=[Diagnostics.Stopwatch]::GetTimestamp()
    if (!$hold.Closed -or $state.ActivationHold -or !$answer.ActivationId -or
        $request -gt $hold.ActivationCommittedTicks -or $hold.ActivationCommittedTicks -gt $hold.ActivationVerifiedTicks -or
        $hold.ActivationVerifiedTicks -gt $ready) {throw 'Missing or out of order handoff.'}
    [ordered]@{id=$answer.ActivationId;resident=$resident;target=$mode;request=$request
        commit=$hold.ActivationCommittedTicks;confirmed=$hold.ActivationVerifiedTicks;ready=$ready}
}
function Read-Resources {
    $proc.Refresh()
    [ordered]@{at=[Diagnostics.Stopwatch]::GetTimestamp();cpuTicks=$proc.TotalProcessorTime.Ticks
        privateBytes=$proc.PrivateMemorySize64;handles=$proc.HandleCount}
}
$proc=[Diagnostics.Process]::GetCurrentProcess()
$rows=[Collections.Generic.List[object]]::new()
$blocks=[Collections.Generic.List[object]]::new()
try {
    foreach ($res in $false,$true) { foreach ($target in 'rule','global') { $null=Measure-Decision $res $target } }
    foreach ($load in 'idle','cpu','loopback') {
        $perMode=if ($Calibrate) {1} elseif ($load -eq 'idle') {20} else {15}
        $worker=[FixtureLoad]::new($load)
        $child=$done=$ready=$null
        try {
            if ($load -eq 'cpu') {
                $token='Local\ClashKillBench-'+[guid]::NewGuid().ToString('N')
                $done=[Threading.EventWaitHandle]::new($false,'ManualReset',$token)
                $ready=[Threading.EventWaitHandle]::new($false,'ManualReset',$token+'.ready')
                $argsForWorker='-NoProfile -NonInteractive -File "' + $PSCommandPath + '" -CpuWorker "' + $token + '"'
                $info=[Diagnostics.ProcessStartInfo]::new((Join-Path $PSHOME 'powershell.exe'),$argsForWorker)
                $info.UseShellExecute=$false
                $info.CreateNoWindow=$true
                $info.RedirectStandardOutput=$true
                $child=[Diagnostics.Process]::Start($info)
                if (!$ready.WaitOne(6000) -or $child.HasExited) {throw 'External load unavailable.'}
            }
            $wait=[Diagnostics.Stopwatch]::StartNew()
            while ($load -eq 'loopback' -and $worker.Count -eq 0 -and $wait.ElapsedMilliseconds -lt 3000) {
                Start-Sleep -Milliseconds 1
            }
            $before=Read-Resources
            $start=$worker.Count
            if ($load -eq 'loopback' -and !$start) {throw 'Background load unavailable.'}
            for ($i=0;$i -lt $perMode;$i++) {
                foreach ($target in 'rule','global') {
                    foreach ($res in $false,$true) {
                        $row=Measure-Decision $res $target
                        $row.load=$load
                        $rows.Add($row)
                    }
                }
            }
            $units=$worker.Count-$start
            $after=Read-Resources
            if ($child) {
                if ($child.HasExited) {throw 'External load exited early.'}
                [void]$done.Set()
                if (!$child.WaitForExit(4000) -or $child.ExitCode) {throw 'External load incomplete.'}
                $units=[long]$child.StandardOutput.ReadToEnd().Trim()
            }
            if ($load -ne 'idle' -and !$units) {throw 'No overlapping load.'}
            $blocks.Add([ordered]@{load=$load;workUnits=$units;before=$before;after=$after})
        } finally {
            if ($done) { [void]$done.Set(); $done.Dispose() }
            if ($ready) { $ready.Dispose() }
            if ($child) { [void]$child.WaitForExit(6000); $child.Dispose() }
            $worker.Dispose()
        }
    }
} finally { $proc.Dispose() }
$result=[ordered]@{source='simulated';cpuLoad='external';releaseEligible=$false;calibration=[bool]$Calibrate;inputs=$inputFiles
    frequency=[Diagnostics.Stopwatch]::Frequency;blocks=$blocks;rows=$rows}
$json=$result|ConvertTo-Json -Depth 8
$stream=[IO.File]::Open($OutputFile,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write)
try {
    $bytes=[Text.Encoding]::UTF8.GetBytes($json)
    $stream.Write($bytes,0,$bytes.Length)
} finally { $stream.Dispose() }
"PASS $($rows.Count) local tray handoffs with simulated WFP decisions"
