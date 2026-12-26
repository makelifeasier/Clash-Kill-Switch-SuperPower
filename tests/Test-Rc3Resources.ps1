#Requires -Version 5.1
# Read-only service sampler. Run explicitly, never as part of a live activation.
[CmdletBinding(DefaultParameterSetName='Observe')]
param(
    [Parameter(Mandatory,ParameterSetName='Observe')][string]$OutputFile,
    [Parameter(Mandatory,ParameterSetName='Observe')][ValidatePattern('^[0-9a-fA-F]{64}$')][string]$ExpectedImageSha256,
    [Parameter(ParameterSetName='Observe')][string]$Installer,
    [ValidateRange(2,259200)][int]$DurationSeconds=30,
    [ValidateRange(1,60)][int]$IntervalSeconds=5,
    [Parameter(Mandatory,ParameterSetName='SelfTest')][switch]$SelfTest
)
$ErrorActionPreference='Stop'
Set-StrictMode -Version 2.0
$cpus=[Environment]::ProcessorCount

function Check-Sample($current,$previous) {
    if ($null -eq $current.CreationDate -or !$current.ProcessId -or !$current.HandleCount -or
        !$current.PrivatePageCount -or $null -eq $current.KernelModeTime -or $null -eq $current.UserModeTime) {
        throw 'Missing process identity or counters'
    }
    if (!$previous) { return }
    if ($previous.ProcessId -ne $current.ProcessId -or $previous.CreationDate -ne $current.CreationDate) {
        throw 'Process changed'
    }
    $elapsed=$current.Seconds-$previous.Seconds
    if ($elapsed -le 0 -or $elapsed -gt (2*$IntervalSeconds) -or
        $current.KernelModeTime -lt $previous.KernelModeTime -or $current.UserModeTime -lt $previous.UserModeTime) {
        throw 'Discontinuous samples'
    }
    $ticks=($current.KernelModeTime-$previous.KernelModeTime)+($current.UserModeTime-$previous.UserModeTime)
    return [Math]::Round(100.0*$ticks/1e7/$elapsed/$cpus,5)
}

if ($SelfTest) {
    $a=@{ProcessId=1;CreationDate=1;HandleCount=10;PrivatePageCount=1024;KernelModeTime=1;UserModeTime=2;Seconds=0.0}
    $b=$a.Clone()
    $b.Seconds=1.0
    $b.UserModeTime+=1000000
    if ((Check-Sample $b $a) -ne [Math]::Round(10.0/$cpus,5)) {throw 'CPU normalization'}
    foreach ($case in @(@{ProcessId=2},@{CreationDate=2},@{HandleCount=$null},@{PrivatePageCount=0},
                         @{KernelModeTime=$null},@{UserModeTime=1},@{Seconds=0.0},@{Seconds=2*$IntervalSeconds+1})) {
        $bad=$b.Clone()
        foreach ($key in $case.Keys) {$bad[$key]=$case[$key]}
        $rejected=$false
        try {$null=Check-Sample $bad $a} catch {$rejected=$true}
        if (!$rejected) {throw 'Invalid sample accepted'}
    }
    'PASS resource sampler arithmetic and 8 negative controls'
    return
}

if ($IntervalSeconds -gt $DurationSeconds) {throw 'Interval exceeds duration'}
$image=Join-Path $env:ProgramFiles 'Mihomo-Kill-Switch\MihomoAppGuard.exe'
function Get-ObservedService {
    $svc=Get-CimInstance Win32_Service -Filter "Name='MihomoAppGuard'"
    if (!$svc -or $svc.State -ne 'Running' -or !$svc.ProcessId -or
        ($svc.PathName -ine ('"'+$image+'"') -and $svc.PathName -ine $image)) {throw 'Unexpected service'}
    return $svc
}
function Assert-Image {
    if ((Get-FileHash -LiteralPath $image -Algorithm SHA256).Hash -ine $ExpectedImageSha256) {
        throw 'Service file does not match the expected digest'
    }
}

Assert-Image
$run=[guid]::NewGuid().ToString('N')
$installerHash=if ($Installer) {(Get-FileHash -LiteralPath $Installer -Algorithm SHA256).Hash.ToLowerInvariant()}
$initial=Get-ObservedService
$stream=[IO.File]::Open([IO.Path]::GetFullPath($OutputFile),'CreateNew','Write','Read')
try {
    $writer=[IO.StreamWriter]::new($stream,[Text.UTF8Encoding]::new($false))
    $writer.AutoFlush=$true
    $writer.WriteLine((ConvertTo-Json -Compress -InputObject ([ordered]@{
        type='start';releaseEligible=$false;registeredImageSha256=$ExpectedImageSha256
        run=$run;imageSha256=$installerHash
        durationSeconds=$DurationSeconds;intervalSeconds=$IntervalSeconds;processors=$cpus
    })))
    $clock=[Diagnostics.Stopwatch]::StartNew()
    $previous=$null
    $count=0
    $allPaths=$true
    do {
        $svc=Get-ObservedService
        if ($svc.ProcessId -ne $initial.ProcessId) {throw 'Service changed'}
        $current=Get-CimInstance Win32_Process -Filter "ProcessId=$($svc.ProcessId)" -Property ProcessId,
            CreationDate,Name,ExecutablePath,PrivatePageCount,HandleCount,KernelModeTime,UserModeTime
        if (!$current -or $current.Name -ine 'MihomoAppGuard.exe' -or
            ($current.ExecutablePath -and $current.ExecutablePath -ine $image)) {throw 'Unexpected process'}
        if (!$current.ExecutablePath) {$allPaths=$false}
        $current | Add-Member -NotePropertyName Seconds -NotePropertyValue $clock.Elapsed.TotalSeconds
        $cpu=Check-Sample $current $previous
        if (!$previous) {
            # A void pipeline value otherwise serializes as {} in Windows PowerShell.
            $cpu=$null
            $start=$current.Seconds
        }
        $elapsed=$current.Seconds-$start
        $writer.WriteLine((ConvertTo-Json -Compress -InputObject ([ordered]@{
            type='sample';run=$run;index=$count;utc=[DateTime]::UtcNow.ToString('o');elapsedSeconds=$elapsed;cpuPercent=$cpu
            kernel100ns=$current.KernelModeTime;user100ns=$current.UserModeTime
            privateBytes=$current.PrivatePageCount;handles=$current.HandleCount
            imagePathVerified=[bool]$current.ExecutablePath
        })))
        $count++
        $previous=$current
        if ($elapsed -ge $DurationSeconds) {break}
        $next=[Math]::Min([double]$DurationSeconds,[double]($count*$IntervalSeconds))
        $delay=[Math]::Ceiling(1000*($next+$start-$clock.Elapsed.TotalSeconds))
        if ($delay -gt 0) {Start-Sleep -Milliseconds $delay}
    } while ($true)
    Assert-Image
    if ((Get-ObservedService).ProcessId -ne $initial.ProcessId) {throw 'Service changed'}
    if ($Installer -and (Get-FileHash -LiteralPath $Installer -Algorithm SHA256).Hash -ine $installerHash) {
        throw 'Candidate changed during observation'
    }
    $writer.WriteLine((ConvertTo-Json -Compress -InputObject ([ordered]@{
        type='end';run=$run;releaseEligible=$false;samples=$count;elapsedSeconds=$elapsed;imagePathVerified=$allPaths
    })))
    "Recorded $count local service samples. Release eligibility remains false."
} finally {
    $stream.Dispose()
}
