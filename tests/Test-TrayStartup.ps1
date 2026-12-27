#requires -Version 5.1
# Exercise the packaged view off screen, without WFP, services or a real scheduled task.
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
function Get-KillSwitchSettings { throw 'Setup read live preferences' }
function Get-SublayerAuditSummary { throw 'Setup accessed WFP' }
function Get-ScheduledTask { throw 'Synchronous task lookup' }
function Get-CimInstance { throw 'Synchronous task lookup' }
function Get-DefaultKillSwitchSettings {
    @{ PinUpstreamIps=$true; PacketLayerLock=$true; BlockPhysicalIpv6=$true; ExtraAllowedIps=@(); AutoMaintainCore=$false; AllowCoreUpdates=$false }
}
$tray = Join-Path $root 'Tray.ps1'
$source = [IO.File]::ReadAllText($tray)
& $tray -CheckInstallation
if ([Windows.Forms.Application]::OpenForms.Count) { throw 'Setup left a form open' }
$rejected = $false
try { & $tray -CheckInstallation -AutoEnable } catch { $rejected = $true }
if (!$rejected) { throw 'Setup allowed activation' }

# Use the actual form setup and restore callback, without a tray or a service.
& {
    $view = [IO.File]::ReadAllText((Join-Path $root 'TrayView.ps1'))
    $init = $view.IndexOf('$form = [Windows.Forms.Form]::new()')
    $end = $view.IndexOf('$form.KeyPreview =')
    $show = $source.IndexOf('$showWindow = {')
    if ($init -lt 0 -or $end -le $init -or $show -lt 0) { throw 'Missing tray window setup' }
    $appName = 'Tray window fixture'
    $winBg = [Drawing.Color]::White
    $textPrimary = [Drawing.Color]::Black
    . ([scriptblock]::Create($view.Substring($init, $end - $init)))
    . ([scriptblock]::Create($source.Substring($show).Split([char]10)[0]))
    try {
        $form.StartPosition = 'Manual'
        $form.Location = [Drawing.Point]::new(-20000, -20000)
        $form.Opacity = 0
        $form.Show()
        foreach ($round in 1..3) {
            $form.WindowState = 'Minimized'
            [Windows.Forms.Application]::DoEvents()
            if ($form.Visible -or $form.IsDisposed) { throw 'Minimizing must hide the window without closing the tray' }
            & $showWindow
            [Windows.Forms.Application]::DoEvents()
            if (!$form.Visible -or $form.WindowState -ne 'Normal' -or $form.ShowInTaskbar) { throw 'Tray restore failed' }
        }
        'PASS minimize and restore without a desktop caption (3 cycles)'
    } finally { $form.Dispose() }
}

# Use the real timer callback and worker with a simulated Task Scheduler.
$start = $source.IndexOf('$autoTaskPending = @{')
$end = $source.IndexOf('$updateAutoStartTask = {')
if ($start -lt 0 -or $end -lt $start) { throw 'Missing auto-start reader' }
$chkAutoStart = [Windows.Forms.CheckBox]::new()
$chkAutoEnableOnStart = [Windows.Forms.CheckBox]::new()
$chkAutoStart.Text = 'Auto start'
$tabs = [Windows.Forms.TabControl]::new()
$startupCard = [Windows.Forms.Panel]::new()
$detailsTip = [Windows.Forms.ToolTip]::new()
$progressLabel = [Windows.Forms.Label]::new()
$state = @{}
$okGreen = [Drawing.Color]::Green
$errRed = [Drawing.Color]::Red
function Show-ActionStage([string]$text) { $script:reported=$text }
$script:SuppressUiEvents = $false
$script:writes = 0
$chkAutoStart.Add_CheckedChanged({ if (!$script:SuppressUiEvents) { $script:writes++ } })
$chkAutoEnableOnStart.Add_CheckedChanged({ if (!$script:SuppressUiEvents) { $script:writes++ } })
function T($zh,$en) { $en }
. ([scriptblock]::Create($source.Substring($start,$end-$start).Replace('$PSScriptRoot','$root')))
$fixture = {
    function Get-CimInstance {
        if ($taskName -eq 'slow') { Start-Sleep -Milliseconds 160 }
        if ($taskName -in 'bad','fallback') { throw 'No CIM' }
        if ($script:registeredTask) { return $script:registeredTask }
        if ($taskName -eq 'none' -or $script:removed) { return }
        $action = @{Execute="$PSHOME\powershell.exe"; Arguments=('-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File "' + $scriptTarget + '"')}
        if ($taskName -ne 'manual') { $action.Arguments+=' -AutoEnable' }
        $t = @{TaskName=$taskName;TaskPath='\';State=3; Settings=@{Enabled=$true}
            Principal=@{UserId=[Security.Principal.WindowsIdentity]::GetCurrent().User.Value;LogonType=3;RunLevel=1}
            Triggers=@(@{CimClass=@{CimClassName='MSFT_TaskLogonTrigger'};Enabled=$true})
            Actions=@($action)}
        switch ($taskName) {
            'disabled' { $t.Settings.Enabled=$false }
            'stateDisabled' { $t.State=1 }
            'unknownState' { $t.State='Unknown' }
            'triggerOff' { $t.Triggers[0].Enabled=$false }
            'wrongTrigger' { $t.Triggers[0].CimClass.CimClassName='MSFT_TaskTimeTrigger' }
            'old' { $action.Arguments=$action.Arguments.Replace($scriptTarget,'C:\removed\TrayEntry.ps1') }
            'program' { $action.Execute='C:\removed\powershell.exe' }
            'args' { $action.Arguments+=' -Extra' }
            'wrongUser' { $t.Principal.UserId='S-1-5-18' }
            'low' { $t.Principal.RunLevel=0 }
            'duplicate' { $t }
            'nested' { $t.TaskPath='\other\' }
            'multiple' { $t.Actions+=@($action) }
        }
        $t
    }
    function Get-ScheduledTask { throw 'No scheduler' }
    function New-ScheduledTaskAction { param($Execute,$Argument) @{Execute=$Execute;Arguments=$Argument} }
    function New-ScheduledTaskTrigger {
        param([switch]$AtLogOn,$User)
        @{CimClass=@{CimClassName='MSFT_TaskLogonTrigger'};Enabled=[bool]$AtLogOn;UserId=$User}
    }
    function New-ScheduledTaskPrincipal { param($UserId,$LogonType,$RunLevel) @{UserId=$UserId;LogonType=$LogonType;RunLevel=$RunLevel} }
    function New-ScheduledTaskSettingsSet { @{Enabled=$true} }
    function Register-ScheduledTask {
        param($TaskName,$TaskPath,$Action,$Trigger,$Principal,$Settings,[switch]$Force)
        if ($TaskPath -ne '\' -or $TaskName -notin 'none','disabled' -or [bool]$Force -ne ($TaskName -eq 'disabled') -or
            $Action.Arguments -notlike '*-ExecutionPolicy RemoteSigned -File *' -or !$Trigger.UserId) { throw 'Unexpected registration' }
        $script:registeredTask = @{TaskName=$TaskName;TaskPath=$TaskPath;State=3;Actions=@($Action);Triggers=@($Trigger);Principal=$Principal;Settings=$Settings}
    }
    function Unregister-ScheduledTask {
        param($TaskName, $TaskPath, [switch]$Confirm, $ErrorAction)
        if ($TaskPath -ne '\') { throw 'Wrong scope' }
        if ($TaskName -eq 'refused') { throw 'Test failure' }
        if ($TaskName -eq 'manual') { $script:removed=$true }
    }
}
$signature='param($taskName, $scriptTarget, $change)'
if (!$readAutoTask.ToString().Contains($signature)) { throw 'Missing task provider boundary' }
$readAutoTask = [scriptblock]::Create($readAutoTask.ToString().Replace($signature, $signature+[Environment]::NewLine+$fixture.ToString()))
function Wait-ForTask {
    $watch=[Diagnostics.Stopwatch]::StartNew()
    while ($autoTaskPending.Pipeline -and $watch.ElapsedMilliseconds -lt 5000) {
        [Windows.Forms.Application]::DoEvents()
        Start-Sleep -Milliseconds 10
    }
    if ($autoTaskPending.Pipeline -or $script:writes) { throw 'Readback hung or triggered a write' }
}
try {
    foreach ($autoStartTaskName in 'on','slow','manual','disabled','stateDisabled','triggerOff','old','program','wrongTrigger','args','multiple','duplicate','wrongUser','low','nested','bad','unknownState','none') {
        Start-AutoTaskReadback
        if (!$autoTaskPending.Pipeline -or $chkAutoStart.Enabled -or $chkAutoEnableOnStart.Enabled) { throw 'Missing read lock' }
        $active=$autoTaskPending.Pipeline
        Start-AutoTaskReadback
        if ($autoTaskPending.Pipeline -ne $active) { throw 'Overlapping readback' }
        Wait-ForTask
        $valid=($autoStartTaskName -in 'on','slow','manual')
        $editable=($valid -or $autoStartTaskName -in 'none','disabled','stateDisabled','triggerOff')
        if ($chkAutoStart.Enabled -ne $editable -or $chkAutoStart.Checked -ne $valid -or
            $chkAutoEnableOnStart.Enabled -ne $valid -or $chkAutoEnableOnStart.Checked -ne ($autoStartTaskName -in 'on','slow')) {
            throw "Incorrect task state for $autoStartTaskName"
        }
    }
    foreach ($autoStartTaskName in 'none','disabled') {
        Start-AutoTaskReadback
        Wait-ForTask
        $auto=($autoStartTaskName -eq 'disabled')
        $script:reported=''
        Start-AutoTaskReadback @{Start=$true;Enable=$auto;Previous=$autoTaskPending.Status}
        Wait-ForTask
        if (!$chkAutoStart.Checked -or $chkAutoEnableOnStart.Checked -ne $auto -or $script:reported -notlike 'Auto-start*configured*') {
            throw "Registration did not read back for $autoStartTaskName"
        }
    }
    $autoStartTaskName='old'
    $blocked=$false
    try { & $readAutoTask $autoStartTaskName "$root\TrayEntry.ps1" @{Start=$true;Enable=$true;Previous='Missing'} }
    catch { $blocked=$_.Exception.Message -match 'changed|ownership' }
    if (!$blocked) { throw 'Foreign task update permitted' }
    foreach($autoStartTaskName in 'refused','stale','manual'){
        Start-AutoTaskReadback
        Wait-ForTask
        $script:reported=''
        Start-AutoTaskReadback @{Start=$false;Enable=$false;Previous=$autoTaskPending.Status}
        Wait-ForTask
        if($autoStartTaskName -eq 'manual'){
            if($chkAutoStart.Checked -or $script:reported -ne 'Auto-start disabled.'){throw 'Delete did not read back'}
        }elseif(!$chkAutoStart.Checked -or $script:reported -notlike 'Could not confirm*'){
            throw "Mismatched write for $autoStartTaskName shown as success"
        }
    }
} finally {
    $autoTaskTimer.Dispose()
    if ($autoTaskPending.Pipeline) { $autoTaskPending.Pipeline.Dispose() }
    foreach($control in $chkAutoStart,$chkAutoEnableOnStart,$tabs,$startupCard,$detailsTip,$progressLabel) { $control.Dispose() }
}
'PASS tray installation, scheduled task identity and asynchronous readback'
