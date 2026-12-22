param([ValidateSet('Reset','Final','Smoke','Wake','Check','BootRead','Apps','QuickTun','GlobalTun','BootArm','Resident','TrayStartup')][string]$Run='Check')
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$entry = $PSCommandPath
function Assert-Lab {
    if ($entry -ine 'D:\RUN.PS1' -or $PSVersionTable.PSVersion.Major -ne 5 -or
        (Get-CimInstance Win32_ComputerSystem).Manufacturer -notlike 'VMware*' -or
        (Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='D:'").DriveType -ne 5 -or
        !([Security.Principal.WindowsPrincipal]::new([Security.Principal.WindowsIdentity]::GetCurrent())).IsInRole(
            [Security.Principal.WindowsBuiltInRole]::Administrator) -or
        !(Get-NetIPAddress -IPAddress '192.168.247.4' -AddressFamily IPv4 -ErrorAction Stop) -or
        (Get-NetRoute -ErrorAction Stop | Where-Object {
            $_.DestinationPrefix -in '0.0.0.0/0','::/0' -and $_.InterfaceAlias -ine 'Meta'
        })) { throw 'Isolated guest only.' }
}
Assert-Lab
$script:Trial=([IO.File]::ReadAllText('D:\RUN.TXT')).Trim()
if($script:Trial -cnotmatch '^[0-9a-f]{16}$'){throw 'missing run ID'}
$script:Scenario=$Run
$script:Seq=0
function LogRow($row) {
    $row.t=[datetime]::UtcNow.ToString("o")
    $row.trial=$script:Trial
    $row.sequence=++$script:Seq
    $row.scenario=$script:Scenario
    $port = [IO.Ports.SerialPort]::new('COM1',115200)
    $port.WriteTimeout = 5000
    try {
        $port.Open()
        $port.WriteLine(($row | ConvertTo-Json -Compress -Depth 3))
    } finally { $port.Dispose() }
}
function Require($ok,[string]$check) {
    if (!$ok) { $script:failedCheck = $check; throw 'Lab assertion failed.' }
}

$ErrorActionPreference='Stop'
$install="$env:ProgramFiles\Mihomo-Kill-Switch"
$mark='CKSPUBLIC'
Require ((Get-Volume -DriveLetter D).FileSystemLabel -eq $mark) 'media'
function Run-Wait([string]$exe,[string]$a,[int]$sec=150) {
 $pr=Start-Process -FilePath $exe -ArgumentList $a -PassThru
 if(!$pr.WaitForExit($sec*1000)){throw "timeout: $exe"}
 LogRow @{op='installer';file=[IO.Path]::GetFileName($exe);code=$pr.ExitCode}
 Require ($pr.ExitCode -eq 0) 'setup'
}
# Observe only the new process from outside. Keep the resident test's eight-second lead time.
function Start-MeasuredTray {
 # A hidden PowerShell console can leave Process.MainWindowHandle zero even with a visible Forms window.
 Add-Type -AssemblyName UIAutomationClient,UIAutomationTypes -ErrorAction Stop
 $ui=[Windows.Automation.AutomationElement]
 $root=$ui::RootElement
 $timer=[Diagnostics.Stopwatch]::StartNew()
 $argsForTray='-NoProfile -STA -WindowStyle Hidden -File "'+$install+'\TrayEntry.ps1"'
 $trayProcess=Start-Process -FilePath "$PSHOME\powershell.exe" -ArgumentList $argsForTray -WorkingDirectory $install -WindowStyle Hidden -PassThru
 $created=$timer.ElapsedMilliseconds
 $condition=[Windows.Automation.PropertyCondition]::new($ui::ProcessIdProperty,[int]$trayProcess.Id)
 $visible=$null
 $wait=if($Run -eq 'TrayStartup'){30000}else{8000}
 while(!$trayProcess.HasExited -and $timer.ElapsedMilliseconds-$created -lt $wait){
    try{
       foreach($window in $root.FindAll([Windows.Automation.TreeScope]::Children,$condition)){
          $info=$window.Current
          if($info.Name -ceq 'Clash Kill Switch' -and $info.ProcessId -eq $trayProcess.Id -and
             $info.NativeWindowHandle -ne 0 -and $info.IsEnabled -and !$info.IsOffscreen){
             $visible=$timer.ElapsedMilliseconds
             break
          }
       }
    }catch [Windows.Automation.ElementNotAvailableException]{
       # An unrelated transient window can disappear during enumeration.
    }
    if($null -ne $visible){break}
    Start-Sleep -Milliseconds 50
 }
 LogRow @{op='tray-startup';launchMs=$created;windowMs=$visible;visibleEnabled=($null -ne $visible)}
 if($Run -ne 'TrayStartup'){
    $remaining=8000-($timer.ElapsedMilliseconds-$created)
    if($remaining -gt 0){Start-Sleep -Milliseconds $remaining}
 }else{Require ($null -ne $visible) 'tray-startup-window'}
 Require (!$trayProcess.HasExited) 'test-tray-boot'
 return $trayProcess
}
function Get-Node {
 $live=Get-ManagedCoreIdentity $paths
 $nodes=(Invoke-MihomoPipeRequest $live.Pipe '/proxies' -ExpectedCoreHash $live.Hash|ConvertFrom-Json).proxies
 return ($nodes.GLOBAL.now -ceq 'LabPinned' -and $nodes.LabPinned.type -eq 'HTTP')
}
try {
 LogRow @{op='start';task=$Run}

 if($Run -in 'Final','Smoke','Resident','TrayStartup'){
  Require ((Get-FileHash 'D:\SETUP.EXE').Hash -ceq (Get-Content D:\SETUP.SHA -Raw).Trim()) 'installer-hash'
  if((Get-FileHash "$install\Uninstall.exe").Hash -ne (Get-FileHash "D:\SETUP.EXE").Hash){
   Require ($Run -ne 'TrayStartup') 'tray-startup-requires-installed-package'
   # Only the detached test VM with the hard-coded private interface may reset.
   & "$PSHOME\powershell.exe" -NoProfile -File 'D:\RUN.PS1' Reset
   Require (!$LASTEXITCODE) 'fixture-cleanup'
   Run-Wait 'D:\SETUP.EXE' '--install --quiet'
  }
  $n=0;foreach($x in (Get-Content D:\HASH.TXT)){ $h,$fileName=$x -split ' ',2;Require ((Get-FileHash "$install\$fileName").Hash -eq $h) $fileName;$n++ }
  LogRow @{op='installed';matched=$n;hash=(Get-FileHash "$install\Uninstall.exe").Hash;version=(Get-Item "$install\Uninstall.exe").VersionInfo.ProductVersion}
 }
 if($Run -eq 'TrayStartup'){
    $null=Start-MeasuredTray
    return
 }
 if(!(Get-NetIPAddress -IPAddress 'fd24:7::4' -ErrorAction SilentlyContinue)){
   $idx=(Get-NetIPAddress -IPAddress '192.168.247.4').InterfaceIndex
   $null=New-NetIPAddress -IPAddress 'fd24:7::4' -InterfaceIndex $idx -PrefixLength 64 -PolicyStore ActiveStore
   Start-Sleep -Seconds 2
 }
$state = @{ActivationHold=$null; PreparedActivation=$null; Standby=$false}
$TrayWorkerState = @{Session=$null; Started=$null; Lock=$null}
$script:IsZh = $false
$script:SettingsPath = Join-Path $install 'settings.json'
$TunAlias = 'Meta'
$workerState=$TrayWorkerState
    $step = 'load-installed-worker'
    Add-Type -Path "$install\KillSwitch.cs"
    # Import only functions and the actual worker block, never the UI initialization.
    $trayFns = 'T','Format-TrayUpstream','Prepare-ActivationHold','Enter-ActivationHold',
        'Exit-ActivationHold','Start-ActivationGuard','Test-ActivationReplacement','Complete-ActivationHold',
        'Test-CoreMaintenanceDue','Test-TunRecoveryDue','Get-ResidentView','Get-RuleDisplay','Get-ClientModeText','Get-ResidentHandoff'
    foreach ($source in 'Clash-Kill-Switch.ps1','CoreUpdates.ps1','ManagedCore.ps1','Tray.ps1') {
        $errors = $null
        $ast = [Management.Automation.Language.Parser]::ParseFile("$install\$source",[ref]$null,[ref]$errors)
        Require (!$errors) 'script-parse'
        foreach ($stmt in $ast.EndBlock.Statements) {
            if ($stmt -is [Management.Automation.Language.FunctionDefinitionAst] -and
                ($source -ne 'Tray.ps1' -or $stmt.Name -in $trayFns)) {
                . ([scriptblock]::Create($stmt.Extent.Text))
            }
            if ($source -eq 'Tray.ps1' -and $stmt -is [Management.Automation.Language.AssignmentStatementAst] -and
                $stmt.Left.Extent.Text -eq '$runWorkerAction') {
                $action = $stmt.Right.Expression.ScriptBlock.GetScriptBlock()
            }
        }
    }
    Require ($action -is [scriptblock] -and $action.Ast.ParamBlock.Parameters.Count -ge 3 -and
        $action.ToString().Contains('MaintainManagedCore')) 'worker-144'
    $paths = Get-ManagedCorePaths

    if (!(Get-Process 'clash-verge' -ErrorAction SilentlyContinue)) {Start-ManagedVerge $paths}
    for($j=0;$j -lt 40;$j++){ try { if((Get-Node) -and (Test-TunReady)){break} }catch{};Start-Sleep -Milliseconds 600 }
    if($Run -in 'Final','Smoke','Resident'){
      $step='upgrade-paired-core'
      $from=Get-ManagedCoreIdentity $paths
      $oldPolicy=Invoke-ModeProtectionBroker status
      Require ((Get-Node) -and !$oldPolicy.Held -and !$oldPolicy.Resident -and $oldPolicy.Mode -eq 'off') 'pre-upgrade-mode'
      $desired=(Get-Content "$install\managed-core.sha256" -Raw).Trim()
      if($from.Hash -ine $desired){
        $upgrade=Invoke-ManagedCoreChange $true
        LogRow @{op='upgrade-core';outcome=$upgrade.Outcome;node=(Get-Node);pinned=((Get-ManagedCoreIdentity $paths).Hash -ieq $desired)}
        Require ($upgrade.Outcome -ceq 'Enabled' -and (Get-Node)) 'core-upgrade'
      }
    }
    $view=Get-ModeReadback $true $true
    $id=Get-ManagedCoreIdentity $paths
    $cfg=(Invoke-MihomoPipeRequest $id.Pipe '/configs' -ExpectedCoreHash $id.Hash|ConvertFrom-Json)
    LogRow @{op='mode';mode=$view.Client.Mode;prot=$view.Policy.Mode;held=$view.Policy.Held;node=(Get-Node);tun=$view.Client.Tun;compat=$view.CoreCompatibility;port=$cfg.'mixed-port';guard=$view.Client.Interlock}
    Require (Get-Node) 'unexpected-node'
$step='load privacy'
[void][Reflection.Assembly]::LoadFrom('D:\PUBLIC.DLL')
$asm=[Reflection.Assembly]::Load([IO.File]::ReadAllBytes("$install\MihomoPrivacy.exe"))
$bf=[Reflection.BindingFlags]'Instance,Public,NonPublic'
$sf=[Reflection.BindingFlags]'Static,Public,NonPublic'
$storeClass=$asm.GetType('ClashPrivacy.PrivacyStore',$true)
$machineClass=$asm.GetType('ClashPrivacy.Machine',$true)
$allBrands=$asm.GetType('ClashPrivacy.Browser',$true).GetField('All',$sf).GetValue($null)
$levels=$asm.GetType('ClashPrivacy.Level',$true)
$limits=$asm.GetType('ClashPrivacy.Options',$true)
$engine=$asm.GetType('ClashKillSwitch',$true)
$pc=[Activator]::CreateInstance($machineClass,$true)
$store=[Activator]::CreateInstance($storeClass,$bf,$null,[object[]]@($pc,$true),$null)
$apply=@($storeClass.GetMethods($bf)|Where-Object {$_.Name -ceq 'SetBrowser' -and $_.GetParameters().Length -eq 3})[0]

function Read-All {
 $out=@()
 foreach($brand in $allBrands){$out+=[string]$storeClass.GetMethod('Inspect',$bf).Invoke($store,[object[]]@($brand))}
 return $out -join ','
}
function Read-Audit {
 return $storeClass.GetMethod('Audit',$bf).Invoke($store,$null)
}
function Apply-Privacy([bool]$enabled,[int]$index=-1) {
 $gateLock=$storeClass.GetMethod('Lock',$sf).Invoke($null,$null)
 try{
  $what=if($enabled){'Strict'}else{'Off'}
  $opts=if($enabled){7}else{0}
  foreach($i in 0..3){
   if($index -ge 0 -and $index -ne $i){continue}
   $apply.Invoke($store,[object[]]@($allBrands[$i],[Enum]::Parse($levels,$what),[Enum]::ToObject($limits,[int]$opts)))
  }
  if($index -lt 0){
   $v6=if($enabled){'AllModes'}else{'Default'}
   $storeClass.GetMethod('SetIPv6',$bf).Invoke($store,[object[]]@([Enum]::Parse($asm.GetType('ClashPrivacy.IPv6Choice'),$v6)))
  }
  LogRow @{op='privacy';want=$what;idx=$index;report=(Read-All);audit=(Read-Audit)}
 }finally{$gateLock.Dispose()}
}
function Real-Test([string]$what,[string]$route='core'){
 $code=[PublicTrial]::Real($route)
 if($code -ne 'HTTPS200' -and $code -notmatch 'AccessDenied|^connect-timeout$'){
  LogRow @{op='retry';what=$what;route=$route;code=$code}
  $code=[PublicTrial]::Real($route)
 }
 LogRow @{op='public';what=$what;route=$route;code=$code}
 return $code
}
function Tls-Ready {
 $a=Real-Test 'root-check' 'v4'
 $b=Real-Test 'trusted-baseline' 'v6'
 $c=Real-Test 'trusted-baseline' 'core'
 return ($a -eq 'HTTPS200' -and $b -eq 'HTTPS200' -and $c -eq 'HTTPS200')
}
function Run-Browser([int]$i,[string]$tag){
 $name=@('Chrome','Edge','Brave','Firefox')[$i]
 $exe=$storeClass.GetMethod('Installed',$bf).Invoke($store,[object[]]@($allBrands[$i]))
 Require ($exe -and (Test-Path -LiteralPath $exe)) "browser-$name"
 $version=(Get-Item -LiteralPath $exe).VersionInfo.FileVersion
 $dir=Join-Path $env:TEMP ("CKSPublic-"+[guid]::NewGuid().ToString('N'))
 [void][IO.Directory]::CreateDirectory($dir)
 $group=[array]::IndexOf([string[]]@('before','strict','rule','global','resident','restored'),$tag)
 Require ($group -ge 0) 'browser phase'
 $port=3480+$group*4+$i
 $srv=New-Object PublicTrial ([IO.File]::ReadAllText('D:\PAGE.HTM').Replace('ICE_PORT',[string]$port))
 $url=$srv.url
 $argsForBrowser="--no-first-run --disable-background-networking --no-default-browser-check --user-data-dir="+[char]34+$dir+[char]34+" --proxy-server=http://127.0.0.1:7897 --app=$url"
 if($i -eq 3){
   [IO.File]::WriteAllText("$dir\user.js",'user_pref("browser.shell.checkDefaultBrowser",false);user_pref("browser.startup.homepage_override.mstone","ignore");user_pref("browser.aboutwelcome.enabled",false);user_pref("network.proxy.type",1);user_pref("network.proxy.ssl","127.0.0.1");user_pref("network.proxy.ssl_port",7897);user_pref("network.proxy.no_proxies_on","localhost,127.0.0.1");')
   $argsForBrowser='-no-remote -profile "'+$dir+'" '+$url
 }
 $p=$null
 try{
   $p=Start-Process -FilePath $exe -ArgumentList $argsForBrowser -PassThru
   for($j=0;$j -lt 285 -and !$srv.outcome;$j++){Start-Sleep -Milliseconds 100}
   LogRow @{op='browser';port=$port;browser=$name;ver=$version;phase=$tag;result=$srv.outcome;stun=$srv.requests;loaded=$srv.pages;earlyExit=$p.HasExited}
 }finally{
   if($p -and !$p.HasExited){$null=$p.CloseMainWindow();if(!$p.WaitForExit(3300)){ $p.Kill(); $null=$p.WaitForExit(3500) }}
   $srv.Dispose()
   # Chromium / Firefox can relaunch themselves. Limit closes to the new test profile, executable and guest.
   $base=[IO.Path]::GetFileName($exe)
   foreach($own in @(Get-CimInstance Win32_Process -Filter "Name='$base'" | Where-Object {$_.ExecutablePath -ieq $exe -and $_.CommandLine.Contains($dir) -and $_.CommandLine -notlike '*--type=*'})){
     $child=Get-Process -Id $own.ProcessId -ErrorAction SilentlyContinue
     if($child -and $child.Path -ieq $exe){$null=$child.CloseMainWindow();if(!$child.WaitForExit(2200)){ $child.Kill();$null=$child.WaitForExit(2500) }}
   }
 }
}
function Run-Set([string]$tag){
 foreach($i in 0..3){Run-Browser $i $tag}
}
function Audit-Panel([string]$tag){
 $a=Start-Process -FilePath "$install\MihomoPrivacy.exe" -ArgumentList '--audit' -PassThru
 Require ($a.WaitForExit(25000)) 'audit-timeout'
 LogRow @{op='review';tag=$tag;code=$a.ExitCode;audit=(Read-Audit);evidence=(Read-All)}
}
function Check-Routes([string]$id){
 $rows=@()
 foreach($v in @($false,$true)){
  foreach($u in @($false,$true)){
    $rows+=[PublicTrial]::Probe($v,$u,$id)
  }
 }
 LogRow @{op='direct';stage=$id;outcome=($rows -join ',')}
}

function Start-Window([int]$id,[string]$kind){
  Require ($id -ge 1 -and $id -le 70) "window-id"
  LogRow @{op='window-start';phase=$id;label=$kind}
  $pulse=[PublicTrial+Pulse]::new($id)
  Start-Sleep -Milliseconds 260
  return $pulse
}
function Stop-Window($pulse,[int]$id,[string]$kind){
  Start-Sleep -Milliseconds 230
  $pulse.Dispose()
  LogRow @{op='window-end';phase=$id;label=$kind;attempts=($pulse.Counts -join ',');faults=($pulse.Failures -join ',');offline=($pulse.Offline -join ',');firstFault=($pulse.FirstFailure -join ',')}
}
function Test-Protocols([int]$id,[string]$kind){
  Push-Location $PSScriptRoot
  try{
    $lines=@(& 'D:\PROBE.EXE' $script:Trial $id)
    Require ($LASTEXITCODE -eq 0 -and $lines.Count -eq 8) 'transport-process'
    $answer=($lines|Sort-Object) -join ','
    LogRow @{op='transport';phase=$id;label=$kind;values=$answer}
  }finally{Pop-Location}
}
function Control([int]$id,[string]$kind){
 $pulse=Start-Window $id $kind
 try{Check-Routes $kind;Test-Protocols $id $kind;Require (Tls-Ready) 'control-https'}
 finally{Stop-Window $pulse $id $kind}
}
function Write-ActivationAttempts($probe){
 for($lane=0;$lane -lt 4;$lane++){
    LogRow @{op='activation-attempts';lane=$lane;count=$probe.Counts[$lane];faults=$probe.Failures[$lane];offline=$probe.Offline[$lane];samples=$probe.Attempts($lane)}
 }
}
function Select-ProtectedMode([int]$id,[string]$kind){
 $script:step=$kind
 $time=[diagnostics.stopwatch]::StartNew()
 # Start the measurement before the first destructive step. During the
 # initial OFF -> protected transition traffic before the hold is tagged separately.
 $pulse=$null
 $first=($id -eq 2 -or ($id -eq 5 -and $Run -eq 'Resident'))
 if($first){Prepare-ActivationHold}
 if($id -ne 2){$pulse=Start-Window $id $kind}
 try{
   if(!$first){Prepare-ActivationHold}
   if($id -in 23,24){
     $direction=if($id -eq 23){'rule'}else{'global'}
     $identity=Get-ManagedCoreBaseline $paths
     Invoke-VergeModeMenu $identity.Gui $identity.Mode $direction
     Wait-VergeModeSaved $direction
     $sample=Get-ModeReadback $true $true
     $next=Get-ResidentHandoff $sample
     LogRow @{op='follow';phase=$id;target=$direction;mode=$sample.Client.Mode;reserved=$sample.Policy.Requested;decision=$next;held=$sample.Policy.Held;ready=$sample.Policy.ProtectionReady;floor=[ClashKillSwitch]::ResidentVerified();node=(Get-Node)}
     Require ($next -ceq $direction -and [ClashKillSwitch]::PersistentModeHoldVerified()) 'external-hold'
     $settings.FollowMode=$true
   }
   if($first){$requested=[Diagnostics.Stopwatch]::GetTimestamp()}
   Start-ActivationGuard $kind
   $guarded=!!$state.ActivationHold
   if($first){
     Require ($guarded -and $state.ActivationHold.IsActivationHoldVerified()) 'first-hold'
     $committed=$state.ActivationHold.ActivationCommittedTicks
     $confirmed=$state.ActivationHold.ActivationVerifiedTicks
     Require ($requested -gt 0 -and $requested -le $committed -and $committed -le $confirmed) 'activation-order'
   }
   if($id -eq 2){
    Require ($guarded -and $state.ActivationHold.IsActivationHoldVerified()) 'initial-hold'
    $verifiedMs=1000.0*($confirmed-$requested)/[Diagnostics.Stopwatch]::Frequency
    foreach($item in $list){$item.phase='armed'}
    LogRow @{op='activation';prepared=$warm;prepareMs=$prepareMs;verifiedMs=$verifiedMs}
    $pulse=Start-Window $id $kind
   }
   $answer=& $action $kind $settings
   $settings.FollowMode=$false
   if($kind -in 'SelectGlobalProtection','SelectRuleProtection'){
    Require ($state.ActivationHold.IsActivationHoldVerified() -and (Test-ActivationReplacement $kind $answer)) 'mode-handoff'
   }
   Complete-ActivationHold $kind $answer
   $p=Invoke-ModeProtectionBroker status
   if($first){
     $ready=[Diagnostics.Stopwatch]::GetTimestamp()
     Require ($p.ProtectionReady -and !$p.Held) 'first-replacement'
     LogRow @{op='activation-clock';phase=$id;request=$requested;commit=$committed;verified=$confirmed;ready=$ready;frequency=[Diagnostics.Stopwatch]::Frequency}
   }
   LogRow @{op='switch';phase=$id;kind=$kind;ms=$time.ElapsedMilliseconds;mode=$p.Mode;hold=$p.Held;guarded=$guarded;ready=$p.ProtectionReady;rule=$p.RuleBoundary;resident=(Get-ResidentView $p $false);node=(Get-Node);audit=(Read-Audit);global=($TrayWorkerState.Session -and $TrayWorkerState.Session.OwnsGlobalPacketPolicy())}
 }finally{
   if($pulse){Stop-Window $pulse $id $kind}
   if($first -and $id -eq 5){Write-ActivationAttempts $pulse}
 }
}
function Check-Mode([int]$id,[string]$tag){
 $script:step=$tag
 Check-Routes $tag
 Test-Protocols $id $tag
 $null=Real-Test $tag 'v4';$null=Real-Test $tag 'v6';$null=Real-Test $tag
}
$settings=Get-KillSwitchSettings
$settings.PinUpstreamIps=$true
$settings.PacketLayerLock=$true
$settings.AllowLan=$false
$settings.BlockPhysicalIpv6=$true
$settings.SwitchVergeMode=$true

$step='prepared'
LogRow @{op='loaded';privacy=(Read-All);audit=(Read-Audit)}

function Get-BootId {return ((Get-CimInstance Win32_OperatingSystem).LastBootUpTime.ToUniversalTime().Ticks).ToString()}
$bootDir=Join-Path $env:ProgramFiles ('CKS-Boot-'+$script:Trial)
$bootJob='CKS-Lab-'+$script:Trial
function Install-EarlyCheck {
 Assert-Lab
 Require (!(Test-Path $bootDir) -and !(Get-ScheduledTask -TaskName $bootJob -ErrorAction SilentlyContinue)) 'boot-collision'
 [void][IO.Directory]::CreateDirectory($bootDir)
 foreach($file in 'EARLY.PS1','PUBLIC.DLL'){
    Copy-Item -LiteralPath "D:\$file" -Destination "$bootDir\$file"
    Require ((Get-FileHash "D:\$file").Hash -ceq (Get-FileHash "$bootDir\$file").Hash) 'boot-copy'
 }
 [IO.File]::WriteAllText("$bootDir\armed",(Get-BootId))
 $cmd=New-ScheduledTaskAction -Execute "$PSHOME\powershell.exe" -Argument ('-NoProfile -NonInteractive -ExecutionPolicy RemoteSigned -File "'+$bootDir+'\EARLY.PS1" '+$script:Trial)
 $trigger=New-ScheduledTaskTrigger -AtStartup
 $opts=New-ScheduledTaskSettingsSet -ExecutionTimeLimit (New-TimeSpan -Minutes 16) -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries
 $null=Register-ScheduledTask -TaskName $bootJob -Action $cmd -Trigger $trigger -Settings $opts -User 'SYSTEM'
}
function Finish-EarlyCheck {
 Assert-Lab
 $task=Get-ScheduledTask -TaskName $bootJob
 Require ($task.Actions.Arguments -like "*$bootDir*") 'boot-task'
 [IO.File]::WriteAllText("$bootDir\seal",'1')
 for($i=0;$i -lt 25 -and (Get-ScheduledTask -TaskName $bootJob).State -eq 'Running';$i++){Start-Sleep -Milliseconds 400}
 $rc=(Get-ScheduledTaskInfo -TaskName $bootJob).LastTaskResult
 Unregister-ScheduledTask -TaskName $bootJob -Confirm:$false
 if(!(Test-Path "$bootDir\early.jsonl")){
    LogRow @{op='early-missing';code=$rc;started=(Test-Path "$bootDir\started")}
    throw 'Missing pre-login record'
 }
 $records=@(Get-Content "$bootDir\early.jsonl" | ConvertFrom-Json)
 $ok=$true
 $last=$null
 $worst=0
 $progress=0
 $boot=Get-BootId
 foreach($r in $records){
    if($r.boot -cne $boot -or $r.trial -cne $script:Trial){$ok=$false}
    if($last){
       $delta=$r.uptime-$last.uptime
       $worst=[Math]::Max([int]$worst,[int]$delta)
       if($delta -lt 0){$ok=$false}
       if($r.op -eq 'progress' -and $last.op -eq 'progress'){
          $a=$last.counts.Split(',');$b=$r.counts.Split(',')
          foreach($j in 0..3){if([int]$b[$j] -le [int]$a[$j]){$ok=$false}}
          $progress++
       }
    }
    $last=$r
 }
 $gone=!(Get-ScheduledTask -TaskName $bootJob -ErrorAction SilentlyContinue)
 LogRow @{op='early-end';first=$records[0].uptime;last=$last.uptime;boot=$boot;counts=$last.counts;faults=$last.errors;complete=($last.op -eq 'complete' -and $last.sealed);progress=$progress;maxGapMs=$worst;laneGapMs=$last.gaps;offline=$last.offline;continuous=$ok;removed=$gone;code=$rc}
 Require ($rc -eq 0 -and $gone -and $last.sealed -and $ok -and $progress -gt 1 -and $worst -lt 4500 -and $last.gaps -match '^\d+,\d+,\d+,\d+$' -and !($last.gaps.Split(',') | Where-Object {[long]$_ -ge 4500})) 'early-coverage'
}
function Test-BootControl([int]$id){
 $pulse=[PublicTrial+Pulse]::new($id)
 try{Start-Sleep -Milliseconds 1100}finally{$pulse.Dispose()}
 LogRow @{op='boot-control';phase=$id;counts=($pulse.Counts -join ',');faults=($pulse.Failures -join ',')}
}
function Restore-LabTun([string]$expected){
 $clock=[Diagnostics.Stopwatch]::StartNew()
 $first=$true
 for($i=0;$i -lt 15;$i++){
    $observed=Get-ModeReadback $true $true
    if($first){
        LogRow @{op='tun-observed';expected=$expected;mode=$observed.Client.Mode;ready=$observed.Client.Tun;configured=$observed.TunRecoveryRequested;compatible=$observed.CoreCompatibility;held=$observed.Policy.Held}
        $first=$false
    }
    if(Test-TunRecoveryDue $observed){
        Require ($observed.Policy.Mode -ceq $expected) 'wrong-recovery-mode'
        Prepare-ActivationHold
        Start-ActivationGuard 'RecoverTun'
        Require ($state.ActivationHold.IsActivationHoldVerified()) 'recovery-hold'
        $fixed=& $action 'RecoverTun' $settings $observed.Policy.Mode
        Require (Test-ActivationReplacement 'RecoverTun' $fixed) 'recovery-replacement'
        Complete-ActivationHold 'RecoverTun' $fixed
        $read=Get-ModeReadback $true $true
        LogRow @{op='automatic-tun';expected=$expected;client=$read.Client.Mode;mode=$read.Policy.Mode;ready=$read.Policy.ProtectionReady;held=$read.Policy.Held;node=(Get-Node);tun=(Test-TunReady);verified=$fixed.RecoveredTun;duration=$clock.ElapsedMilliseconds}
        Require ($fixed.RecoveredTun -and $read.Client.Tun -and !$read.Policy.Held -and $read.Policy.ProtectionReady -and $read.Policy.Mode -ceq $expected -and (Get-Node)) 'recovery-final'
        return
    }
    Start-Sleep -Milliseconds 1100
 }
 throw 'No automatic TUN repair'
}
function Test-GlobalRecovery {
  $step='global-tun'
  $settings.SwitchVergeMode=$true
  Prepare-ActivationHold
  Start-ActivationGuard 'SelectGlobalProtection'
  $res=& $action 'SelectGlobalProtection' $settings
  Complete-ActivationHold 'SelectGlobalProtection' $res
  Require ($TrayWorkerState.Session.OwnsGlobalPacketPolicy()) 'global-start'
  $pulse=[PublicTrial+Pulse]::new(22)
  try{
    Assert-Lab
    $nic=Get-NetAdapter -Name Meta -ErrorAction Stop
    try{
       Disable-NetAdapter -Name $nic.Name -Confirm:$false
       Start-Sleep -Milliseconds 500
       $bad=Get-ModeReadback $true $true
       LogRow @{op='global-tun-down';tun=$bad.Client.Tun;unverified=$bad.Client.TunUnverified;global=$TrayWorkerState.Session.OwnsGlobalPacketPolicy()}
       Check-Routes 'globalTunDown'
    }finally{Get-NetAdapter -Name Meta -ErrorAction SilentlyContinue|Enable-NetAdapter -Confirm:$false -ErrorAction SilentlyContinue}
    Restore-LabTun 'global'
    Check-Routes 'globalTunUp'
    Require ((Real-Test 'globalTunUp') -eq 'HTTPS200') 'global-proxy-recovered'
    Require ($TrayWorkerState.Session.OwnsGlobalPacketPolicy()) 'global-recovered'
    Prepare-ActivationHold
    Start-ActivationGuard 'SelectRuleProtection'
    $res=& $action 'SelectRuleProtection' $settings
    Complete-ActivationHold 'SelectRuleProtection' $res
    Require ([ClashKillSwitch]::RuleBoundaryVerified()) 'back-to-rule'
  }finally{$pulse.Dispose()}
  LogRow @{op='global-tun-end';counts=($pulse.Counts -join ',');faults=($pulse.Failures -join ',');rule=[ClashKillSwitch]::RuleBoundaryVerified();node=(Get-Node)}
  $null=& $action 'DisableManagedProtection' $settings
}
if($Run -eq 'BootRead'){
 $p=Invoke-ModeProtectionBroker status
 $standby=(Get-ResidentView $p $false)
 LogRow @{op='boot-read';boot=(Get-BootId);standby=$standby;verified=[ClashKillSwitch]::ResidentVerified();node=(Get-Node)}
 Require ($standby -eq 'Standby' -and [ClashKillSwitch]::ResidentVerified()) 'boot-standby'
 $pulse=Start-Window 17 'boot'
 try{Check-Mode 17 'boot'} finally{Stop-Window $pulse 17 'boot'}
 Finish-EarlyCheck
 LogRow @{op='boot-sealed';boot=(Get-BootId);verified=[ClashKillSwitch]::ResidentVerified()}
 Start-Sleep -Milliseconds 2300
 $null=Invoke-ModeProtectionBroker resident-off
 $p=Invoke-ModeProtectionBroker status
 if($p.Held -or $p.Mode -in 'global','rule'){$null=Invoke-ModeProtectionBroker off}
 Control 18 'bootAfter'
 Test-BootControl 21
 $step='global-tun'
 Test-GlobalRecovery
 LogRow @{op='boot-done';node=(Get-Node);off=(!(Invoke-ModeProtectionBroker status).Resident);audit=(Read-Audit)}
 return
}
if($Run -eq 'Reset'){
 $p=Invoke-ModeProtectionBroker status
 if($p.Resident){$null=Invoke-ModeProtectionBroker resident-off}
 if($p.Mode -in 'rule','global'){$null=Invoke-ModeProtectionBroker off}
 Apply-Privacy $false
 LogRow @{op='reset';off=((Invoke-ModeProtectionBroker status).Mode -eq 'off');audit=(Read-Audit)}
 return
}
if($Run -eq 'Wake'){
 $p=Invoke-ModeProtectionBroker status
 LogRow @{op='after-wake';mode=$p.Mode;held=$p.Held;ready=$p.ProtectionReady;rule=[ClashKillSwitch]::RuleBoundaryVerified();node=(Get-Node);audit=(Read-Audit)}
 Check-Mode 31 'wake'
 return
}
function Test-StrictRoundTrip {
 $start=(Get-ManagedCoreIdentity $paths).Id
 Select-ProtectedMode 23 SelectRuleProtection
 Check-Mode 23 'followRule'
 Select-ProtectedMode 24 SelectGlobalProtection
 Check-Mode 24 'followGlobal'
 Select-ProtectedMode 25 SelectRuleProtection
 Check-Mode 25 'manualRule'
 Select-ProtectedMode 26 SelectGlobalProtection
 Check-Mode 26 'manualGlobal'
 $same=$start -eq (Get-ManagedCoreIdentity $paths).Id
 LogRow @{op='strict-roundtrip';sameCore=$same;node=(Get-Node)}
 Require ($same -and (Get-Node)) 'strict-roundtrip'
}
function Test-ResidentTrayLive {
 $script:step='strict-tray-start'
 Assert-Lab
 $seed=(Get-ManagedCoreIdentity $paths).Id
 $trayProcess=Start-MeasuredTray
 foreach($id in 33,34,35){
    $target=if($id -eq 34){'rule'}else{'global'}
    $tag='tray'+$id
    $script:step=$tag
    $pulse=Start-Window $id $tag
    try{
      $before=Get-ManagedCoreBaseline $paths
      Require ($before.Mode -ine $target -and $before.Identity.Id -eq $seed) 'tray-source'
      $timer=[Diagnostics.Stopwatch]::StartNew()
      Invoke-VergeModeMenu $before.Gui $before.Mode $target
      Wait-VergeModeSaved $target
      $reserved=$false
      do {
        $p=Invoke-ModeProtectionBroker status
        if($p.Held -and $p.Requested -ceq $target -and !$p.ProtectionReady){$reserved=$true}
        if($p.Mode -ceq $target -and $p.ResidentActive -and $p.ProtectionReady -and !$p.Held){break}
        Start-Sleep -Milliseconds 340
      }while($timer.Elapsed.TotalSeconds -lt 38 -and !$trayProcess.HasExited)
      LogRow @{op='tray-follow';phase=$id;ms=$timer.ElapsedMilliseconds;target=$target;reserved=$reserved;held=$p.Held;ready=$p.ProtectionReady;mode=$p.Mode;active=$p.ResidentActive;floor=$p.ResidentVerified;rule=$p.RuleBoundary;global=[ClashKillSwitch]::HasGlobalPacketPolicy();tray=(!$trayProcess.HasExited);node=(Get-Node);sameCore=((Get-ManagedCoreIdentity $paths).Id -eq $seed)}
      Require ($p.ResidentVerified -and $p.Mode -ceq $target -and $p.ResidentActive -and $p.ProtectionReady -and !$p.Held) 'tray-follow'
      Assert-VergeMode (Get-ModeProtectionController) $target
      Start-Sleep -Milliseconds 450
      Check-Mode $id $tag
    }finally{Stop-Window $pulse $id $tag}
 }
 $script:step='strict-tray-abort'
 $pulse=Start-Window 36 'noTray'
 try{
    Assert-Lab
    Require (!$trayProcess.HasExited -and $trayProcess.Path -ieq "$PSHOME\powershell.exe" -and
        (Get-CimInstance Win32_Process -Filter "ProcessId=$($trayProcess.Id)").CommandLine.Contains($install+'\TrayEntry.ps1')) 'own-launched-tray'
    $trayProcess.Kill()
    Require ($trayProcess.WaitForExit(4500)) 'tray-exit'
    Start-Sleep -Milliseconds 600
    $p=Invoke-ModeProtectionBroker status
    LogRow @{op='tray-loss';floor=$p.ResidentVerified;active=$p.ResidentActive;ready=$p.ProtectionReady;exited=$trayProcess.HasExited;mode=$p.Mode}
    Require ($p.ResidentVerified -and !$p.ResidentActive -and !$p.ProtectionReady) 'tray-closed'
    Check-Mode 36 'noTray'
 }finally{Stop-Window $pulse 36 'noTray'}
 Select-ProtectedMode 37 SelectRuleProtection
 Check-Mode 37 'afterTray'
}
function Test-StrictService {
 Select-ProtectedMode 27 ResidentOn
 Check-Mode 27 'armRule'
 $pulse=Start-Window 28 'noLease'
 try{
   $script:step='strict-rule-no-service'
   Assert-Lab
   $svc=Get-CimInstance Win32_Service -Filter "Name='MihomoAppGuard'"
   $owner=Get-Process -Id $svc.ProcessId
   Require ($svc.State -eq 'Running' -and $owner.Path -ieq "$install\MihomoAppGuard.exe") 'strict-lease-owner'
   $owner.Kill()
   Require ($owner.WaitForExit(4500)) 'strict-stop'
   Check-Routes 'leaseLoss'
   if((Get-Service MihomoAppGuard).Status -eq 'Stopped'){Start-Service MihomoAppGuard -ErrorAction SilentlyContinue}
   (Get-Service MihomoAppGuard).WaitForStatus('Running',[timespan]::FromSeconds(35))
   $p=Invoke-ModeProtectionBroker status
   LogRow @{op='lease-loss';exited=$owner.HasExited;floor=$p.ResidentVerified;active=$p.ResidentActive;held=$p.Held;ready=$p.ProtectionReady;rule=$p.RuleBoundary}
   Require ($p.ResidentVerified -and !$p.ResidentActive -and $p.Held -and !$p.ProtectionReady -and $p.RuleBoundary) 'lease-fail-closed'
   Check-Mode 28 'noLease'
 }finally{Stop-Window $pulse 28 'noLease'}
 Select-ProtectedMode 29 SelectRuleProtection
 Check-Mode 29 'leaseRestored'
 Test-ResidentTrayLive
 Select-ProtectedMode 30 ResidentOff
 Check-Mode 30 'ruleOnly'
}
if($Run -eq 'Resident'){
 Select-ProtectedMode 5 SelectGlobalProtection
 Select-ProtectedMode 6 ResidentOn
 Test-StrictRoundTrip
 Select-ProtectedMode 9 ResidentOff
 Select-ProtectedMode 10 SelectRuleProtection
 Test-StrictService
 $null=& $action 'DisableManagedProtection' $settings
 LogRow @{op='pilot-done';node=(Get-Node);mode=(Invoke-ModeProtectionBroker status).Mode}
 return
}
if($Run -eq 'Check'){Control 32 'dry';return}
if($Run -eq 'GlobalTun'){Test-GlobalRecovery;return}
if($Run -eq 'Apps' -or $Run -eq 'Final'){
  $step='apps'
  Require ($view.Policy.Mode -eq 'off' -and !$view.Policy.Held -and !$view.Policy.Resident) 'app-initial-policy'
  & { . D:\Apps.ps1 }
  if($Run -eq 'Apps'){return}
}
Require ($Run -in 'Final','Smoke','QuickTun','BootArm') 'scenario'
if($Run -ne 'BootArm'){
Require ($view.Policy.Mode -eq 'off' -and !$view.Policy.Held) 'initial-policy'
if($Run -eq 'QuickTun'){
  $settings.SwitchVergeMode=$true
  Select-ProtectedMode 4 SelectRuleProtection
}else{
Control 1 'before'
if($Run -eq 'Final'){Run-Set 'before'}
Apply-Privacy $true
Audit-Panel 'strict'
if($Run -eq 'Final'){Run-Set 'strict'}
$preparation=[Diagnostics.Stopwatch]::StartNew()
Prepare-ActivationHold
$prepareMs=$preparation.Elapsed.TotalMilliseconds
$warm=$null -ne $state.PreparedActivation
$list=@()
$firstPulse=[PublicTrial+Pulse]::new(40)
try{
 foreach($v in @($false,$true)){foreach($u in @($false,$true)){$list+=[PublicTrial+StreamCheck]::new($v,$u)}}
 Start-Sleep -Milliseconds 500
 $settings.SwitchVergeMode=($view.Client.Mode -ne 'rule')
 foreach($item in $list){$item.phase='start'}
 Select-ProtectedMode 2 SelectRuleProtection
 $firstPulse.Dispose()
 Write-ActivationAttempts $firstPulse
 $firstPulse=$null
 $settings.SwitchVergeMode=$true
 Check-Mode 2 'rule'
 if($Run -eq 'Final'){Run-Set 'rule'}
 $initialCore=(Get-ManagedCoreIdentity $paths).Id
 Select-ProtectedMode 3 SelectGlobalProtection
 Check-Mode 3 'global'
 if($Run -eq 'Final'){Run-Set 'global'}
 Select-ProtectedMode 4 SelectRuleProtection
 Check-Mode 4 'return'
 LogRow @{op='switch-check';sameCore=($initialCore -eq (Get-ManagedCoreIdentity $paths).Id);node=(Get-Node)}
 Select-ProtectedMode 5 SelectGlobalProtection
 Select-ProtectedMode 6 ResidentOn
 Check-Mode 6 'resident'
 if($Run -eq 'Final'){Run-Browser 1 'resident'}
 Test-StrictRoundTrip
 Select-ProtectedMode 7 DisableManagedProtection
 Check-Mode 7 'standby'
 Select-ProtectedMode 8 SelectGlobalProtection
 Check-Mode 8 'resume'
 Select-ProtectedMode 9 ResidentOff
 Select-ProtectedMode 10 SelectRuleProtection
 Test-StrictService
}finally{
 if($firstPulse){$firstPulse.Dispose()}
 $lane=0
 foreach($item in $list){$item.Dispose();LogRow @{op='existing';lane=$lane;attempts=$item.Sends;prefix=$item.PrefixTicks;armedAttempts=$item.ArmedAttempts;repliesAfterReady=$item.Hits;error=$item.error};$lane++}
}
}
$caseID=10
$faults=@('Service','Link','Tun','Crash')
if($Run -eq 'QuickTun'){$caseID=12;$faults=@('Tun')}
foreach($fault in $faults){
 $caseID++
 $step=$fault
 Assert-Lab
 $prior=Get-ManagedCoreIdentity $paths
 $adapter=Get-NetIPAddress -IPAddress 192.168.247.4 -ErrorAction Stop
 Require ([ClashKillSwitch]::RuleBoundaryVerified()) 'fault-start-rule'
 $pulse=Start-Window $caseID $fault
 try{
   if($fault -eq 'Service'){
     $guard=Get-CimInstance Win32_Service -Filter "Name='MihomoAppGuard'"
     $proc=Get-Process -Id $guard.ProcessId
     Require ($guard.State -eq 'Running' -and $proc.Path -ieq "$install\MihomoAppGuard.exe") 'test-service'
     $proc.Kill()
     Require ($proc.WaitForExit(4500)) 'service-exit'
     LogRow @{op='service-exit';exited=$proc.HasExited;rule=[ClashKillSwitch]::RuleBoundaryVerified();block=[ClashKillSwitch]::PersistentModeHoldVerified()}
     Check-Routes 'noService'
     if((Get-Service MihomoAppGuard).Status -eq 'Stopped'){ Start-Service MihomoAppGuard -ErrorAction SilentlyContinue }
     (Get-Service MihomoAppGuard).WaitForStatus('Running',[TimeSpan]::FromSeconds(35))
   }
   if($fault -eq 'Link'){
     $nic=Get-NetAdapter -InterfaceIndex $adapter.InterfaceIndex
     try{
      Disable-NetAdapter -Name $nic.Name -Confirm:$false
      Start-Sleep -Seconds 2
      LogRow @{op='nic-off';state=(Get-NetAdapter -Name $nic.Name).Status;rule=[ClashKillSwitch]::RuleBoundaryVerified()}
     }finally{Enable-NetAdapter -Name $nic.Name -Confirm:$false}
   }
   if($fault -eq 'Tun'){
    $obj=Get-NetAdapter -Name Meta -ErrorAction Stop
    try {
     Disable-NetAdapter -Name $obj.Name -Confirm:$false
     Start-Sleep -Milliseconds 500
     $read=Get-ModeReadback $true $true
     $disp=Get-RuleDisplay $read.Policy $read.Client
     LogRow @{op='tun-down';tun=(Test-TunReady);rule=[ClashKillSwitch]::RuleBoundaryVerified();held=(Invoke-ModeProtectionBroker status).Held;view=$disp.Level;unverified=$read.Client.TunUnverified;banner=(Get-ClientModeText $read.Client)}
     Check-Routes 'tunOff'
    }finally{ Get-NetAdapter -Name Meta -ErrorAction SilentlyContinue|Enable-NetAdapter -Confirm:$false -ErrorAction SilentlyContinue }
   }
   if($fault -eq 'Crash'){
    $proc=Get-Process -Id $prior.Id
    Require ($proc.ProcessName -eq 'verge-mihomo' -and (Get-FileHash $proc.Path).Hash -eq $prior.Hash) 'guest-core-identity'
    $proc.Kill();$null=$proc.WaitForExit(1800)
    LogRow @{op='core-exit';exited=$proc.HasExited;rule=[ClashKillSwitch]::RuleBoundaryVerified();held=(Invoke-ModeProtectionBroker status).Held}
    Check-Routes 'crash'
   }
   Start-Sleep -Seconds 4
   Check-Routes ('out'+$fault)
   $pol=Invoke-ModeProtectionBroker status
   LogRow @{op='fault-end';case=$fault;mode=$pol.Mode;held=$pol.Held;ready=$pol.ProtectionReady;rule=[ClashKillSwitch]::RuleBoundaryVerified();tun=(Test-TunReady);audit=(Read-Audit)}
   $null=Real-Test $fault
   if($fault -eq 'Tun'){Restore-LabTun 'rule'}
   for($j=0;$j -lt 45;$j++){
     try{$snap=Get-ModeReadback $true $true; if($snap.Client.Tun -and (Test-TunReady) -and (Get-Node) -and $snap.Policy.ProtectionReady -and !$snap.Policy.Held){break}}catch{}
     Start-Sleep -Milliseconds 500
   }
   $snap=Get-ModeReadback $true $true
   $disp=Get-RuleDisplay $snap.Policy $snap.Client
   LogRow @{op='recovered';case=$fault;tun=(Test-TunReady);rule=[ClashKillSwitch]::RuleBoundaryVerified();held=$snap.Policy.Held;ready=$snap.Policy.ProtectionReady;node=(Get-Node);view=$disp.Level}
   Check-Mode $caseID ('recover'+$fault)
   Require ($snap.Client.Tun -and $snap.Policy.ProtectionReady -and !$snap.Policy.Held -and $disp.Level -eq 'ready') 'recovery'
 }finally{Stop-Window $pulse $caseID $fault}
}
$step='release'
$null=& $action 'DisableManagedProtection' $settings
Apply-Privacy $false
Control 15 'after'
if($Run -eq 'Final'){Run-Set 'restored'}
LogRow @{op='done';node=(Get-Node);audit=(Read-Audit);mode=(Invoke-ModeProtectionBroker status).Mode}
}
if($Run -in 'Final','BootArm'){
 $step='arm-boot'
 Test-BootControl 19
 Install-EarlyCheck
 $null=Invoke-ModeProtectionBroker resident-on
 $p=Invoke-ModeProtectionBroker status
 Require ((Get-ResidentView $p $false) -eq 'Standby' -and [ClashKillSwitch]::ResidentVerified()) 'arm-standby'
 $pulse=Start-Window 16 'bootArm'
 try{Check-Mode 16 'bootArm'}finally{Stop-Window $pulse 16 'bootArm'}
 LogRow @{op='boot-armed';boot=(Get-BootId);verified=[ClashKillSwitch]::ResidentVerified()}
}
} catch {
 $reason=($_.Exception.GetBaseException().Message -replace '[^a-zA-Z ]','').Trim()
 $label=if($reason -match '^(TUN|Saved mode|Cannot verify the current|The proxy selection|Unexpected Verge|Protection changed|No automatic|App test|The active|Invalid managed|Untrusted)'){ $reason.Substring(0,[Math]::Min(42,$reason.Length)) }else{'other'}
 LogRow @{op='FAIL';part=$label;stage="$step";reason="$script:failedCheck";err=$_.Exception.GetBaseException().GetType().Name;line=$_.InvocationInfo.ScriptLineNumber;stack=([regex]::Matches($_.ScriptStackTrace, '(?<=: line )\d+')|ForEach-Object {$_.Value}) -join '-'}
 exit 1
}
