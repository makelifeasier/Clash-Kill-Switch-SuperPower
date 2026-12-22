#requires -Version 5.1
# No WFP calls. Only pure view/decision functions and a fake service are loaded.
$ErrorActionPreference='Stop'
$root=Split-Path $PSScriptRoot
$ast=[Management.Automation.Language.Parser]::ParseFile("$root/Tray.ps1",[ref]$null,[ref]$null)
foreach($definition in $ast.EndBlock.Statements) {
    if($definition -is [Management.Automation.Language.FunctionDefinitionAst] -and
        $definition.Name -in 'Get-ResidentView','Test-ResidentSettings','Complete-ActivationHold','Start-ActivationGuard','Get-ResidentHandoff'){
        . ([scriptblock]::Create($definition.Extent.Text))
    }
}
function T($cn,$en){$en}
function Check($test,$why){if(!$test){throw $why}}
$workerState=@{}
function Enter-ActivationHold {
    $state.ActivationHold=[pscustomobject]@{}
    $state.ActivationHold|Add-Member ScriptMethod IsActivationHoldVerified {return $true}
}
function Exit-ActivationHold {$state.ActivationHold=$false}
Add-Type 'public class ClashKillSwitch {
    public static bool Present,Verified;
    public static bool ResidentVerified(){return Verified;}
    public static bool ResidentHasObjects(){return Present;}
}'
$state=@{Standby=$true;ActivationHold=$false}
$mode=@{Ok=$true;Resident=$false;ResidentVerified=$false;ResidentActive=$false}
Check ((Get-ResidentView $mode $false) -eq 'Off') 'default'
Check ((Get-ResidentView $mode $true) -eq 'Unknown') 'stale'
Check ((Get-ResidentView @{Ok=$true;Resident=$false} $false) -eq 'Unknown') 'old service'
$mode.Resident='false'
Check ((Get-ResidentView $mode $false) -eq 'Unknown') 'string truthiness'
$mode.Resident=$true
Check ((Get-ResidentView $mode $false) -eq 'Incomplete') 'partial rules'
$mode.ResidentVerified=$true
Check ((Get-ResidentView $mode $false) -eq 'Standby') 'offline'
$mode.ResidentActive=$true
Check ((Get-ResidentView $mode $false) -eq 'Active') 'global'
Start-ActivationGuard ResidentOn
$reply=@{ModeProtection=$mode;ActivationId=$workerState.ActivationId}
$refused=$false
try{Complete-ActivationHold ResidentOn $reply}catch{$refused=$true}
Check ($refused -and $state.ActivationHold) 'stale resident response released the guard'
[ClashKillSwitch]::Present=[ClashKillSwitch]::Verified=$true
Complete-ActivationHold ResidentOn $reply
Check (!$state.ActivationHold -and !$state.Standby) 'verified handoff'
$mode.Resident=$mode.ResidentVerified=$mode.ResidentActive=$false
$refused=$false
try{Complete-ActivationHold ResidentOff $reply}catch{$refused=$true}
Check $refused 'off while rules remain'
[ClashKillSwitch]::Present=[ClashKillSwitch]::Verified=$false
Complete-ActivationHold ResidentOff $reply
$settings=@{PinUpstreamIps=$true;PacketLayerLock=$true;BlockPhysicalIpv6=$true;AllowLan=$false}
Check (Test-ResidentSettings $settings) 'valid policy rejected'
foreach($key in @($settings.Keys)){
    $settings[$key]=!$settings[$key]
    Check (!(Test-ResidentSettings $settings)) "weak setting $key"
    $settings[$key]=!$settings[$key]
}
$state=@{}
$pendingAction=@{}
$MihomoConfig=$null
foreach($goal in 'rule','global'){
    $from=if($goal -eq 'rule'){'global'}else{'rule'}
    $p=@{Ok=$true;Resident=$true;ResidentVerified=$true;ResidentActive=($from -eq 'global');Held=$true;
         ProtectionReady=$false;LegacySpecializedPolicy=$false;Mode=$from;Requested=$goal}
    $client=@{Mode=$goal;Tun=$true;Interlock=$true;TunUnverified=$false}
    $sample=@{Unavailable=$false;Policy=$p;Client=$client;CoreCompatibility='Ready'}
    Check ((Get-ResidentHandoff $sample) -ceq $goal) "follow $goal"
    foreach($item in $p,$client,$sample){
        foreach($k in @($item.Keys)){
            if($item[$k] -isnot [bool] -and $item[$k] -isnot [string]){continue}
            $saved=$item[$k]
            $item[$k]=if($saved -is [bool]){!$saved}else{'direct'}
            Check (!(Get-ResidentHandoff $sample)) "accepted bad $goal $k"
            $item[$k]=$saved
        }
    }
    $p.Held='true'
    Check (!(Get-ResidentHandoff $sample)) 'string hold'
    $p.Held=$true
    $state.Standby=$true
    Check (!(Get-ResidentHandoff $sample)) 'follow in offline standby'
    $state.Standby=$false
}
'PASS resident tray readback, settings and handoff'
