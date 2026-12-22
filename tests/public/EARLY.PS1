# Runs once on a disposable VMware fixture. Only the elevated guest runner
# registers this job. No changes to the product, service or filter settings.
param([Parameter(Mandatory=$true)][ValidatePattern('^[0-9a-f]{16}$')][string]$Trial)
$ErrorActionPreference='Stop'
$dir=Join-Path $env:ProgramFiles ('CKS-Boot-'+$Trial)
if($PSScriptRoot -ine $dir -or [Environment]::TickCount -lt 0 -or [Environment]::TickCount -gt 180000 -or
   !(Test-Path "$dir\armed") -or (Get-CimInstance Win32_ComputerSystem).Manufacturer -notlike 'VMware*' -or
   [IO.File]::ReadAllText('D:\RUN.TXT').Trim() -cne $Trial -or
   (Get-Volume -DriveLetter D).FileSystemLabel -ne 'CKSPUBLIC'){throw 'Not a boot fixture'}
$boot=(Get-CimInstance Win32_OperatingSystem).LastBootUpTime.ToUniversalTime().Ticks.ToString()
if($boot -eq (Get-Content "$dir\armed" -Raw).Trim()){throw 'Expected a new boot'}
[IO.File]::Move("$dir\armed","$dir\started")
$timer=[Diagnostics.Stopwatch]::StartNew()
function Save-Early($row) {
    $row.boot=$boot
    $row.trial=$Trial
    $row.uptime=[Environment]::TickCount
    if($row.op -eq 'first'){$row.shell=[bool](Get-Process explorer -ErrorAction SilentlyContinue)}
    [IO.File]::AppendAllText("$dir\early.jsonl",($row|ConvertTo-Json -Depth 3 -Compress)+[Environment]::NewLine,[Text.Encoding]::ASCII)
}
try {
    $adapter=Get-NetIPAddress -IPAddress '192.168.247.4' -AddressFamily IPv4 -ErrorAction Stop
    if((Get-NetRoute|Where-Object {$_.DestinationPrefix -in '0.0.0.0/0','::/0' -and $_.InterfaceAlias -ne 'Meta'})){throw 'Lab network changed'}
    if(!(Get-NetIPAddress -IPAddress 'fd24:7::4' -ErrorAction SilentlyContinue)){
        $null=New-NetIPAddress -IPAddress 'fd24:7::4' -InterfaceIndex $adapter.InterfaceIndex -PrefixLength 64 -PolicyStore ActiveStore
    }
    [void][Reflection.Assembly]::LoadFrom("$dir\PUBLIC.DLL")
    $pulse=[PublicTrial+Pulse]::new(20)
    try{
        for($i=0;$i -lt 20;$i++){
            if(Get-NetIPAddress -IPAddress 'fd24:7::4' -AddressState Preferred -ErrorAction SilentlyContinue){break}
            Start-Sleep -Milliseconds 250
        }
        $v4=[PublicTrial]::Real('v4')
        $v6=[PublicTrial]::Real('v6')
        Start-Sleep -Seconds 2
        $record=@{op='first';v4=$v4;v6=$v6;counts=($pulse.Counts -join ',')}
        Save-Early $record
        $port=[IO.Ports.SerialPort]::new('COM1',115200)
        try {
            $port.WriteTimeout=2500
            $port.Open()
            $port.WriteLine((@{op='early-online';scenario='Early';sequence=1;trial=$Trial;boot=$boot;uptime=$record.uptime;shell=$record.shell;v4=$v4;v6=$v6;counts=$record.counts}|ConvertTo-Json -Compress))
        }finally{$port.Dispose()}
        while(!(Test-Path "$dir\seal") -and $timer.Elapsed.TotalSeconds -lt 900){
            Save-Early @{op='progress';counts=($pulse.Counts -join ',')}
            Start-Sleep -Milliseconds 600
        }
    }finally{$pulse.Dispose()}
    Save-Early @{op='complete';counts=($pulse.Counts -join ',');errors=($pulse.Failures -join ',');gaps=($pulse.MaxGapMs -join ',');offline=($pulse.Offline -join ',');sealed=(Test-Path "$dir\seal")}
}catch{
    Save-Early @{op='error';kind=$_.Exception.GetType().Name;line=$_.InvocationInfo.ScriptLineNumber}
    throw
}
