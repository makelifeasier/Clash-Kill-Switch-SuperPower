#Requires -Version 5.1
# Child of RUN.PS1. Never run on an end-user host. Does not use an existing
# application, personal profile, policy, subscription or credentials.
$ErrorActionPreference = 'Stop'
if ($PSCommandPath -ine 'D:\Apps.ps1' -or $entry -ine 'D:\RUN.PS1' -or
    $install -ine "$env:ProgramFiles\Mihomo-Kill-Switch" -or
    $Trial -cnotmatch '^[a-f0-9]{16}$' -or (Get-Volume -DriveLetter D).FileSystemLabel -ne 'CKSPUBLIC') {
    throw 'Refusing non-lab invocation'
}
Assert-Lab
$guard = Join-Path $install 'MihomoAppGuard.exe'
$parentPath = Join-Path $install 'protected'
$area = Join-Path $parentPath ('Lab-' + [guid]::NewGuid().ToString('N'))
$selected = Join-Path $area 'SelectedProbe.exe'
$control = Join-Path $area 'ControlProbe.exe'
$px = Join-Path $area 'LabMihomo.exe'
$config = Join-Path $area 'lab.yaml'
$policyPath = Join-Path $area 'policy.json'
$stored = Join-Path $env:ProgramData 'MihomoKillSwitch\app-policy.json'
$serviceName = 'MihomoAppGuard'
$utf8 = [Text.UTF8Encoding]::new($false)
$script:appOwned = $false
$script:labStop = $false
$script:phaseLabel = 'preflight'

function Invoke-LabGuard([string[]]$Arguments, [switch]$Refusal) {
    $s = @(& $guard @Arguments)
    $rc = $LASTEXITCODE
    $json = $s -join [Environment]::NewLine | ConvertFrom-Json
    if ($Refusal) {
        Require ($rc -eq 1 -and $json.Ok -eq $false -and $json.Code -ceq 'invalid_policy') 'apps-refused'
        return $json
    }
    if ($rc -ne 0 -or !$json.Ok) {
        $why = [string]$json.Code -replace '[^a-zA-Z0-9_-]',''
        LogRow @{op='apps-guard-error';name=$script:phaseLabel;rc=$rc;reason=$why}
        throw 'AppGuard command failed'
    }
    return $json
}
function Get-LabStatus {
    return (Invoke-LabGuard @('--status')).Status
}
function Assert-LabBoundary([string]$tag,[bool]$enabled) {
    $code = & $guard --uninstall-check
    $rc = $LASTEXITCODE
    $ok = if($enabled) { $rc -eq 3 -and $code -ceq 'APP_RULES_PRESENT' }
          else { $rc -eq 0 -and $code -ceq 'APP_RULES_ABSENT' }
    LogRow @{op='apps-uninstall';name=$tag;rc=$rc;matched=[bool]$ok}
    Require $ok "apps-uninstall-$tag"
}
function Wait-LabApp([string]$Name,[bool]$Drift=$false) {
    $clock = [Diagnostics.Stopwatch]::StartNew()
    do {
        $status = Get-LabStatus
        $rules = $status.PolicyEnabled -and $status.Hosting -ceq 'Persistent' -and
            $status.RulesActive -and $status.RulesState -ceq 'Active' -and $status.IdentityVerified -and
            !$status.Inconsistent -and $status.RulesMissing -eq 0 -and $status.RulesUnexpected -eq 0
        $ready = $rules -and $status.Proxy.State -ceq 'Running' -and
            $status.Proxy.ConfigDrift -eq $Drift -and ($Drift -or $status.ProxyListenerVerified)
        if ($ready) { break }
        Start-Sleep -Milliseconds 650
    } while ($clock.Elapsed.TotalSeconds -lt 48)
    LogRow @{op='apps-ready';name=$Name;ready=[bool]$ready;active=[bool]$rules;proxy=$status.Proxy.State;
        verified=$status.ProxyListenerVerified;listener=$status.Proxy.Listener;drift=$status.Proxy.ConfigDrift;
        policy=$status.PolicyFingerprint;restarts=$status.Proxy.Restarts;
        dns=([string]$status.Dns -like 'NOT_PROTECTED*')}
    Require $ready "apps-ready-$Name"
    return $status
}
function Assert-LabOff([string]$tag) {
    $status = Get-LabStatus
    Require (!$status.PolicyEnabled -and !$status.Inconsistent -and !$status.RulesActive -and
             $status.RulesState -ceq 'Off') "apps-off-$tag"
    Assert-LabBoundary $tag $false
}
function Assert-LabNoObjects([string]$tag) {
    $guids='e9a95a75-8a7f-4e77-8292-ab2e24cf0346|0eab61bb-6874-4726-a348-8c3f7db5b8a7|981d1355-43f8-4569-be85-6e814639be7b|c51d616a-dcc3-44e0-ae0b-bcf2fe470f54'
    foreach ($what in 'filters','state') {
        $xml = Join-Path $area "$what-$tag.xml"
        try {
            $null = & "$env:SystemRoot\System32\netsh.exe" wfp show $what ("file="+$xml)
            Require ($LASTEXITCODE -eq 0 -and (Get-Item -LiteralPath $xml).Length -gt 500) "apps-wfp-$what"
            $sample=[IO.File]::ReadAllText($xml)
            Require ($sample -match 'filter' -and $sample -notmatch $guids) "apps-wfp-remaining-$what"
        } finally {
            if ([IO.File]::Exists($xml)) { [IO.File]::Delete($xml) }
        }
    }
    LogRow @{op='apps-clean';name=$tag;filters=$true;state=$true}
}
function Write-LabPlan([int]$period) {
    $plan = @{ SchemaVersion=1; Enabled=$true; ServiceHosting=$true; ProtectSystemDns=$false;
        Applications=@(@{Path=$selected})
        ProtectedProxy=@{ Executable=$px; Config=$config; Port=18691
            FirstHops=@(@{Address='192.168.247.253';Port=3128;Protocol='tcp'}) }
        Verification=@{IntervalSeconds=$period} }
    [IO.File]::WriteAllText($policyPath,($plan|ConvertTo-Json -Depth 6 -Compress),$utf8)
}
function Start-LabPlan([string]$tag,[int]$period=300) {
    Write-LabPlan $period
    $script:appOwned=$true
    $null=Invoke-LabGuard @('--apply',$policyPath)
    return Wait-LabApp $tag
}
function Invoke-LabWire([int]$key) {
    $image=if($key%2 -eq 0){$selected}else{$control}
    $response=@(& $image wire $key)
    Require ($LASTEXITCODE -eq 0 -and $response.Count -eq 1) "apps-wire-$key"
    LogRow @{op='apps-wire';key=$key;values=[string]$response[0]}
}
function Test-LabPort([string]$tag) {
    $out=@(& $control listen)
    Require ($LASTEXITCODE -eq 0 -and $out.Count -eq 4) "apps-port-$tag"
    LogRow @{op='apps-port';name=$tag;values=($out -join ',')}
}
function Invoke-LabProxy([string]$tag) {
    $fromControl=& $control proxy
    Require ($LASTEXITCODE -eq 0) "apps-control-$tag"
    $signal=Join-Path $area ('https-'+$tag)
    $output=$signal+'.txt'
    $job=Start-Process -FilePath $selected -ArgumentList @('proxy',('"'+$signal+'"')) -PassThru -WindowStyle Hidden
    try {
        $sw=[Diagnostics.Stopwatch]::StartNew()
        while(!$job.HasExited -and ![IO.File]::Exists($signal+'.connected') -and $sw.ElapsedMilliseconds -lt 22500) {
            Start-Sleep -Milliseconds 65
        }
        $connected=[IO.File]::Exists($signal+'.connected')
        $now=(Invoke-LabGuard @('--verify-now')).Status
        [IO.File]::WriteAllText($signal+'.send','ok')
        Require ($job.WaitForExit(21000) -and $job.ExitCode -eq 0) "apps-proxy-exit-$tag"
        $reply=([IO.File]::ReadAllText($output)).Trim()
        LogRow @{op='apps-proxy';name=$tag;connected=$connected;control=[string]$fromControl;selected=$reply;
            upstream=$now.FirstHopCheck.Verdict;egress=$now.EgressCheck.Verdict;listener=$now.ProxyListenerVerified}
    } finally { $job.Dispose() }
}
function Invoke-LabWindow([int]$baseKey,[string]$name,[scriptblock]$operation) {
    $script:phaseLabel=$name
    $jobs=@()
    $mode=if($baseKey -eq 7){'hold'}else{'watch'}
    try {
        foreach($id in $baseKey,($baseKey+1)) {
            $image=if($id -eq $baseKey){$control}else{$selected}
            $signal=Join-Path $area ('probe-'+$id)
            $job=Start-Process -FilePath $image -ArgumentList @($mode,$id,('"'+$signal+'"')) -PassThru -WindowStyle Hidden
            $jobs+=@{job=$job;key=$id;flag=$signal}
        }
        foreach($task in $jobs) {
            $clock=[Diagnostics.Stopwatch]::StartNew()
            while(!$task.job.HasExited -and ![IO.File]::Exists($task.flag+'.ready') -and $clock.ElapsedMilliseconds -lt 13000) {
                Start-Sleep -Milliseconds 75
            }
            Require (!$task.job.HasExited -and [IO.File]::Exists($task.flag+'.ready')) "apps-primed-$name"
        }
        LogRow @{op='apps-begin';name=$name;key=$baseKey}
        foreach($task in $jobs){[IO.File]::WriteAllText($task.flag+'.begin','1')}
        & $operation $jobs[1].job.Id
        foreach($task in $jobs){[IO.File]::WriteAllText($task.flag+'.end','1')}
        LogRow @{op='apps-end';name=$name;key=$baseKey}
        Start-Sleep -Milliseconds 700
    } finally {
        foreach($task in $jobs){[IO.File]::WriteAllText($task.flag+'.stop','1')}
        foreach($task in $jobs) {
            try {
                $exited=$task.job.WaitForExit(7000)
                if (!$exited -or $task.job.ExitCode -ne 0) {
                    LogRow @{op='apps-watch-error';key=$task.key;exited=$exited;rc=$task.job.ExitCode}
                    throw "apps-watch-exit-$name"
                }
                LogRow @{op='apps-flow';name=$name;key=$task.key;values=([IO.File]::ReadAllText($task.flag+'.txt')).Trim()}
            } finally { $task.job.Dispose() }
        }
    }
}
function Stop-LabProcess([int]$processId,[string]$image) {
    Assert-Lab
    $proc=Get-Process -Id $processId
    try {
        Require ($proc.Path -ieq $image -and $image -in $guard,$px) 'apps-process-identity'
        $proc.Kill()
        Require ($proc.WaitForExit(5000)) 'apps-process-exit'
    } finally { $proc.Dispose() }
}
function Start-LabService {
    $svc=Get-Service -Name $serviceName
    if($svc.Status -eq 'Stopped'){Start-Service -Name $serviceName -ErrorAction SilentlyContinue}
    $svc.WaitForStatus('Running',[TimeSpan]::FromSeconds(38))
    $script:labStop=$false
}

$origin=$null
try {
    $mode=Invoke-LabGuard @('--mode-interlock-status')
    Require ($mode.Mode -eq 'off' -and !$mode.Held -and !$mode.Resident) 'apps-mode-off'
    Assert-LabOff 'before'
    if ([IO.File]::Exists($stored)) {
        $origin=[IO.File]::ReadAllBytes($stored)
        $previous=([IO.File]::ReadAllText($stored)|ConvertFrom-Json)
        Require ($previous.Enabled -eq $false -and !$previous.ProtectSystemDns -and
            !$previous.ProtectedProxy -and !$previous.Applications) 'apps-initial-private-state'
    }
    Require ((Get-FileHash "$install\verge-mihomo.exe").Hash -ieq (Get-Content "$install\managed-core.sha256" -Raw).Trim()) 'apps-core-pin'
    Require (![IO.Directory]::Exists($area)) 'apps-unique'
    $dir=[IO.Directory]::CreateDirectory($parentPath)
    Require (!($dir.Attributes -band [IO.FileAttributes]::ReparsePoint)) 'apps-parent'
    $acl=[Security.AccessControl.DirectorySecurity]::new()
    $acl.SetSecurityDescriptorSddlForm('O:BAG:BAD:P(A;OICI;FA;;;SY)(A;OICI;FA;;;BA)')
    $null=[IO.Directory]::CreateDirectory($area,$acl)
    $script:areaCreated=$true
    foreach($file in $control,$selected,$px){
        $from=if($file -ceq $px){"$install\verge-mihomo.exe"}else{'D:\APPPROBE.EXE'}
        [IO.File]::WriteAllBytes($file,[IO.File]::ReadAllBytes($from))
        Require ((Get-FileHash $file).Hash -ceq (Get-FileHash $from).Hash) 'apps-binary'
    }
    $alias=(Get-NetIPAddress -IPAddress 192.168.247.4 -ErrorAction Stop).InterfaceAlias
    Require ($alias -match '^[A-Za-z0-9 _.-]+$') 'apps-nic-name'
    $text=@"
mixed-port: 18691
bind-address: 127.0.0.1
allow-lan: false
interface-name: "$alias"
mode: rule
log-level: silent
ipv6: true
tun:
  enable: false
proxies:
  - name: AppLab
    type: http
    server: 192.168.247.253
    port: 3128
rules:
  - MATCH,AppLab
"@
    [IO.File]::WriteAllText($config,$text,$utf8)
    foreach($file in $px,$config) {
        $item=Get-Item -LiteralPath $file
        $perm=$item.GetAccessControl()
        $perm.SetOwner([Security.Principal.SecurityIdentifier]::new('S-1-5-32-544'))
        if($file -ceq $config){
            # Use explicit copies of the existing administrator and SYSTEM rules in this transient fixture.
            $perm.SetAccessRuleProtection($true,$true)
        }
        $item.SetAccessControl($perm)
    }
    LogRow @{op='apps-start';identical=((Get-FileHash $selected).Hash -ceq (Get-FileHash $control).Hash);
        distinct=($selected -ine $control);policyOff=$true}
    Test-LabPort 'before'
    Invoke-LabWire 1
    Invoke-LabWire 2
    Write-LabPlan 300
    $script:appOwned=$true  # Also verify/undo an unexpected acceptance in the negative test.
    Invoke-LabWindow 7 'running' {
        param($runningId)
        $denied=Invoke-LabGuard @('--apply',$policyPath) -Refusal
        $pidSeen=([string]$denied.Error).Contains("PID $runningId)")
        Assert-LabOff 'refused'
        LogRow @{op='apps-refusal';running=$pidSeen;inactive=$true}
        Require $pidSeen 'apps-refused-pid'
    }
    $script:phaseLabel='apply'
    $original=Start-LabPlan 'applied'
    $baseHash=$original.PolicyFingerprint
    Assert-LabBoundary 'applied' $true
    Test-LabPort 'applied'
    Invoke-LabWire 3
    Invoke-LabWire 4
    Invoke-LabProxy 'applied'

    Invoke-LabWindow 9 'replace' {
        $modified=Start-LabPlan 'changed' 360
        Require ($modified.PolicyFingerprint -cne $baseHash) 'apps-refresh-not-changed'
        $back=Start-LabPlan 'restored'
        Require ($back.PolicyFingerprint -ceq $baseHash) 'apps-refresh-restored'
    }
    Invoke-LabWindow 11 'service' {
        $guardProcess=Get-CimInstance Win32_Service -Filter "Name='MihomoAppGuard'"
        Require ($guardProcess.State -eq 'Running') 'apps-service-up'
        $script:labStop=$true
        Stop-LabProcess $guardProcess.ProcessId $guard
        Assert-LabBoundary 'service-exit' $true
        Start-LabService
        $null=Wait-LabApp 'service'
        $next=Get-CimInstance Win32_Service -Filter "Name='MihomoAppGuard'"
        Require ($next.ProcessId -ne $guardProcess.ProcessId) 'apps-service-new-pid'
        LogRow @{op='apps-restart';name='service';replaced=$true}
    }
    Invoke-LabWindow 13 'proxy' {
        $before=Get-LabStatus
        $inst=@(Get-CimInstance Win32_Process -Filter "Name='LabMihomo.exe'" | Where-Object ExecutablePath -ieq $px)
        Require ($inst.Count -eq 1) 'apps-owned-proxy'
        Stop-LabProcess $inst[0].ProcessId $px
        Assert-LabBoundary 'proxy-exit' $true
        $after=Wait-LabApp 'proxy'
        Require ([int]$after.Proxy.Restarts -gt [int]$before.Proxy.Restarts) 'apps-proxy-restart'
        LogRow @{op='apps-restart';name='proxy';replaced=$true}
    }
    Invoke-LabWindow 15 'drift' {
        $file=Get-Item -LiteralPath $config
        Require ($file.Directory.FullName -ieq $area -and $file.Name -ceq 'lab.yaml' -and !($file.Attributes -band [IO.FileAttributes]::ReparsePoint)) 'drift-fixture'
        $oldhash=(Get-FileHash $config).Hash
        $blocked=$false
        try{
            $open=[IO.File]::Open($config,[IO.FileMode]::Open,[IO.FileAccess]::Write,[IO.FileShare]::Read)
            $open.Dispose()
        }catch{
            $code=$_.Exception.GetBaseException().HResult -band 0xffff
            Require ($code -eq 32) 'sharing-reason'
            $blocked=$true
        }
        if ($blocked) {
            # The proxy inherits the read-only stdin file. Do not weaken its share mode.
            # Restrict only new reads by LocalSystem on this disposable test file.
            $sec=$file.GetAccessControl()
            $scope=[Security.AccessControl.AccessControlSections]::Access
            $originalDacl=$sec.GetSecurityDescriptorSddlForm($scope)
            $rule=[Security.AccessControl.FileSystemAccessRule]::new([Security.Principal.SecurityIdentifier]::new('S-1-5-18'),[Security.AccessControl.FileSystemRights]::ReadData,[Security.AccessControl.AccessControlType]::Deny)
            $sec.AddAccessRule($rule)
            try {
                $file.SetAccessControl($sec)
                $null=Wait-LabApp 'changed-config' $true
            }finally{
                $revert=$file.GetAccessControl()
                $revert.RemoveAccessRuleSpecific($rule)
                $file.SetAccessControl($revert)
                if ($file.GetAccessControl().GetSecurityDescriptorSddlForm($scope) -cne $originalDacl) {
                    $revert=$file.GetAccessControl()
                    $revert.SetSecurityDescriptorSddlForm($originalDacl,$scope)
                    $revert.SetAccessRuleProtection($true,$true)
                    $file.SetAccessControl($revert)
                }
            }
            Require ($file.GetAccessControl().GetSecurityDescriptorSddlForm($scope) -ceq $originalDacl) 'dacl-restore'
        } else {
            try {
                [IO.File]::AppendAllText($config,([Environment]::NewLine+'# inert change'+[Environment]::NewLine),$utf8)
                $null=Wait-LabApp 'changed-config' $true
            } finally { [IO.File]::WriteAllText($config,$text,$utf8) }
        }
        Require ((Get-FileHash $config).Hash -ceq $oldhash) 'drift-bytes'
        LogRow @{op='rc1-config';readLoss=$blocked;writeLocked=$blocked;hashSame=$true;aclRestored=$true}
        $null=Wait-LabApp 'repaired'
    }
    Invoke-LabProxy 'repaired'
    $script:phaseLabel='disable'
    $null=Invoke-LabGuard @('--disable')
    Invoke-LabWindow 17 'disabled' {
        Assert-LabOff 'disabled'
        Assert-LabNoObjects 'disabled'
    }
    Invoke-LabWire 5
    Test-LabPort 'disabled'
    $script:phaseLabel='emergency'
    $null=Start-LabPlan 'reapplied'
    Assert-LabBoundary 'reapplied' $true
    Assert-Lab
    $script:labStop=$true
    Stop-Service -Name $serviceName
    Assert-LabBoundary 'service-stopped' $true
    $clean=@(& $guard --emergency-remove)
    Require ($LASTEXITCODE -eq 0 -and $clean -contains 'EMERGENCY_REMOVE_OK') 'apps-emergency'
    Assert-LabBoundary 'emergency' $false
    Start-LabService
    Invoke-LabWindow 19 'restarted' {
        Assert-LabOff 'restarted'
        Assert-LabNoObjects 'restarted'
    }
    Invoke-LabWire 6
} catch {
    LogRow @{op='apps-error';name=$script:phaseLabel;line=$_.InvocationInfo.ScriptLineNumber;
        kind=$_.Exception.GetBaseException().GetType().Name;
        err=($_.FullyQualifiedErrorId -split ',')[0] -replace '[^A-Za-z0-9_.-]','';
        trace=([regex]::Matches($_.ScriptStackTrace,'(?<=: line )\d+')|ForEach-Object {$_.Value}) -join '-'}
    throw
} finally {
    if ($script:labStop) { Start-LabService }
    if ($script:appOwned) {
        Assert-Lab
        $effective=(Invoke-LabGuard @('--get-policy')).Policy
        if ($effective.Enabled) {
            Require ($effective.ProtectedProxy.Executable -ieq $px -and $effective.Applications.Count -eq 1 -and
                $effective.Applications[0].Path -ieq $selected) 'apps-owns-cleanup'
            $null=Invoke-LabGuard @('--disable')
        }
        Assert-LabOff 'cleanup'
        # The service retains the last disabled policy as user preferences.
        # Restore only the test-owned file, with the service stopped.
        if ([IO.File]::Exists($stored)) {
            $saved=[IO.File]::ReadAllText($stored)|ConvertFrom-Json
            if ($saved.ProtectedProxy.Executable -ieq $px -and $saved.Enabled -eq $false) {
                try {
                    Stop-Service -Name $serviceName
                    if ($null -eq $origin) { [IO.File]::Delete($stored) } else { [IO.File]::WriteAllBytes($stored,$origin) }
                } finally { Start-LabService }
            }
        }
        Assert-LabOff 'restored'
    }
    if ($script:areaCreated -and [IO.Directory]::Exists($area)) {
        $root=(Get-Item -LiteralPath $area)
        Require ($root.Parent.FullName -ieq $parentPath -and $root.Name -cmatch '^Lab-[a-f0-9]{32}$' -and
                 !($root.Attributes -band [IO.FileAttributes]::ReparsePoint)) 'apps-cleanup-area'
        foreach($file in $root.GetFiles()) {
            Require (!($file.Attributes -band [IO.FileAttributes]::ReparsePoint)) 'apps-test-file'
            $file.Delete()
        }
        $root.Delete($false)
    }
}
$unchanged=if ($null -eq $origin){![IO.File]::Exists($stored)}else{
    [Convert]::ToBase64String($origin) -ceq [Convert]::ToBase64String([IO.File]::ReadAllBytes($stored))
}
Require $unchanged 'apps-restore-preferences'
LogRow @{op='apps-done';off=$true;restored=$unchanged;node=(Get-Node);service=((Get-Service $serviceName).Status -eq 'Running')}
