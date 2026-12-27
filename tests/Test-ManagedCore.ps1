#Requires -Version 5.1
# Pure compatibility and polling tests. No service or WFP calls.
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
. (Join-Path $root 'CoreUpdates.ps1')
. (Join-Path $root 'ManagedCore.ps1')
$script:count=0
function Check($ok,$case) { if (!$ok) { throw "Failed $case" }; $script:count++ }

# Exercise the real image reader, including a change beyond its first buffer.
$source=Join-Path $root 'Clash-Kill-Switch.ps1'
$impl=[Management.Automation.Language.Parser]::ParseFile($source,[ref]$null,[ref]$null)
foreach ($fn in $impl.EndBlock.Statements) {
    if ($fn -is [Management.Automation.Language.FunctionDefinitionAst] -and
        $fn.Name -in 'Get-CoreImageHash','Get-PhysicalDhcpServerIps') { . ([scriptblock]::Create($fn.Extent.Text)) }
}
$file=[IO.Path]::GetTempFileName()
try {
    $bytes=[byte[]]::new(65537)
    [IO.File]::WriteAllBytes($file,$bytes)
    $first=Get-CoreImageHash $file
    Check ($first -ceq (Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash) 'full file digest'
    $stamp=[IO.File]::GetLastWriteTimeUtc($file)
    $bytes[65536]=1
    [IO.File]::WriteAllBytes($file,$bytes)
    [IO.File]::SetLastWriteTimeUtc($file,$stamp)
    $next=Get-CoreImageHash $file
    Check ($next -cne $first -and $next -ceq (Get-FileHash -LiteralPath $file).Hash) 'no reuse on same size and timestamp'
} finally { [IO.File]::Delete($file) }
$failed=$false
try { $null=Get-CoreImageHash $file } catch { $failed=$true }
Check $failed 'no digest on missing image'

# One live switch may reuse only an image that is still held read-only.
Add-Type -TypeDefinition ([IO.File]::ReadAllText((Join-Path $root 'KillSwitch.cs'))) -Language CSharp
& {
    $tray=[Management.Automation.Language.Parser]::ParseFile((Join-Path $root 'Tray.ps1'),[ref]$null,[ref]$null)
    $worker=($tray.EndBlock.Statements | Where-Object {
        $_ -is [Management.Automation.Language.AssignmentStatementAst] -and $_.Left.Extent.Text -eq '$runWorkerAction'
    }).Right.Expression.ScriptBlock.GetScriptBlock()
    $dir=Join-Path ([IO.Path]::GetTempPath()) ([guid]::NewGuid().ToString('N'))
    [void][IO.Directory]::CreateDirectory($dir)
    $one=Join-Path $dir 'one.exe'
    $two=Join-Path $dir 'two.exe'
    $script:fullReads=0
    function Get-FileHash($InputStream,$Algorithm) {
        $script:fullReads++
        Microsoft.PowerShell.Utility\Get-FileHash -InputStream $InputStream -Algorithm $Algorithm
    }
    function Get-ModeProtectionController {
        $a=Get-CoreImageHash $one
        $b=Get-CoreImageHash $one
        Check ($a -ceq $b -and $script:fullReads -eq 1) 'locked identity reuses one read'
        $pinned=$switchImageReads[$one].Stream
        $current=[IO.File]::OpenRead($two)
        try { Check (![ClashKillSwitch]::SameCoreImage($pinned,$current)) 'different file with identical attributes rejected' }
        finally { $current.Dispose() }
        $denied=$false
        try { $writer=[IO.File]::OpenWrite($one); $writer.Dispose() } catch [IO.IOException] { $denied=$true }
        Check $denied 'write blocked while worker owns the image'
        $denied=$false
        try { [IO.File]::Delete($one) } catch [IO.IOException] { $denied=$true }
        Check $denied 'deletion blocked while worker owns the image'
        Check ((Get-CoreImageHash $two) -cne $a -and $script:fullReads -eq 2) 'separate digest per file'
        return @{Pipe='mock'}
    }
    function Get-ManagedCorePaths { @{} }
    function Get-ManagedCoreRecord { $null }
    function Test-ManagedCorePair { $true }
    function Switch-ManagedVergeMode {
        throw 'intentional handoff failure'
    }
    try {
        [IO.File]::WriteAllBytes($one,[byte[]]@(0,1,2))
        [IO.File]::WriteAllBytes($two,[byte[]]@(0,1,3))
        [IO.File]::SetLastWriteTimeUtc($two,[IO.File]::GetLastWriteTimeUtc($one))
        $TrayWorkerState=@{Session=$null}
        $options=@{SwitchVergeMode=$true;PinUpstreamIps=$true;PacketLayerLock=$true}
        foreach ($kind in 'SelectGlobalProtection','SelectRuleProtection') {
            $script:fullReads=0
            $failed=$false
            try { $null=& $worker $kind $options '' } catch { $failed=$_.Exception.Message -like '*intentional handoff failure*' }
            Check ($failed -and $script:fullReads -eq 2) "fresh scope for $kind"
            foreach($path in $one,$two){
                $ex=[IO.File]::Open($path,'Open','ReadWrite','None')
                $ex.Dispose()
                Check $true 'failure releases every pinned image'
            }
        }
        $script:fullReads=0
        $null=Get-CoreImageHash $one
        $null=Get-CoreImageHash $one
        Check ($script:fullReads -eq 2) 'unscoped operations always hash independently'

        # A compatibility check owns a separate read scope even if invoked
        # from a live worker. Force a mid-read failure and verify cleanup.
        function Get-ManagedCorePaths { return @{Live=$one} }
        function Get-ManagedCoreRecord { return $null }
        function Get-ManagedCoreIdentity($paths) {
            $a = Get-CoreImageHash $paths.Live
            $b = Get-CoreImageHash $paths.Live
            if ($a -ceq $b) { $script:pairChecked = $true }
            throw 'intentional compatibility failure'
        }
        foreach ($attempt in 1,2) {
            $script:pairChecked=$false
            $script:fullReads=0
            Check ((Get-ManagedCoreCompatibility) -eq 'Unavailable' -and $script:pairChecked -and
                $script:fullReads -eq 1) 'one fresh digest per compatibility check'
            $ex=[IO.File]::Open($one,'Open','ReadWrite','None')
            $ex.Dispose()
            Check $true 'compatibility failure releases the image'
        }
    } finally {
        [IO.File]::Delete($one)
        [IO.File]::Delete($two)
        [IO.Directory]::Delete($dir)
    }
}

# The optional asynchronous audit may report conflicts or fail. Neither case
# may silently turn into a clean audit or trigger a duplicate enumeration.
& {
    $audit=$impl.EndBlock.Statements | Where-Object {
        $_ -is [Management.Automation.Language.FunctionDefinitionAst] -and $_.Name -eq 'Get-SublayerAuditSummary'
    }
    . ([scriptblock]::Create($audit.Extent.Text))
    $pending=[Threading.Tasks.TaskCompletionSource[object]]::new()
    $pending.SetResult(@([pscustomobject]@{IsKnownGuard=$false;HardPermitCount=1;Name='test';Weight=61440}))
    $view=Get-SublayerAuditSummary -PendingAudit $pending.Task
    Check (!$view.Ok -and $view.ConflictCount -eq 1) 'parallel audit preserves conflict'
    $pending=[Threading.Tasks.TaskCompletionSource[object]]::new()
    $pending.SetResult(@())
    Check (Get-SublayerAuditSummary -PendingAudit $pending.Task).Ok 'empty parallel audit'
    $pending=[Threading.Tasks.TaskCompletionSource[object]]::new()
    $pending.SetException([InvalidOperationException]::new('synthetic failure'))
    $view=Get-SublayerAuditSummary -PendingAudit $pending.Task
    Check (!$view.Ok -and $view.Summary -like 'Audit failed*') 'parallel audit propagates failure'
}

# Exercise a real Windows sharing violation without touching the user's profile.
& {
    $originalAppData=$env:APPDATA
    $scratch=Join-Path ([IO.Path]::GetTempPath()) ([guid]::NewGuid().ToString('N'))
    $dir=Join-Path $scratch 'io.github.clash-verge-rev.clash-verge-rev'
    $yaml=Join-Path $dir 'config.yaml'
    $fixture=@{Waits=0;Release=$true}
    function Start-Sleep([int]$Milliseconds) {
        if ($Milliseconds -ne 40) { throw 'unexpected retry delay' }
        $fixture.Waits++
        if ($fixture.Release) { $fixture.Lock.Dispose() }
    }
    try {
        $null=[IO.Directory]::CreateDirectory($dir)
        $env:APPDATA=$scratch
        [IO.File]::WriteAllText($yaml,'mode: rule')
        $fixture.Lock=[IO.File]::Open($yaml,'Open','Read','None')
        $pref=Get-VergeModePreference
        Check ($pref.Mode -eq 'rule' -and $fixture.Waits -eq 1) 'successful reread after sharing violation'
        $fixture.Release=$false
        $fixture.Waits=0
        $fixture.Lock=[IO.File]::Open($yaml,'Open','Read','None')
        $rejected=$false
        try { $null=Get-VergeModePreference } catch [IO.IOException] { $rejected=$true }
        Check ($rejected -and $fixture.Waits -eq 5) 'persistent lock never accepted'
        $fixture.Lock.Dispose()
        $fixture.Waits=0
        [IO.File]::WriteAllText($yaml,'mode: invalid')
        $rejected=$false
        try { $null=Get-VergeModePreference } catch { $rejected=$true }
        Check ($rejected -and !$fixture.Waits) 'invalid content not retried'
    } finally {
        $env:APPDATA=$originalAppData
        if ($fixture.Lock) { $fixture.Lock.Dispose() }
        [IO.File]::Delete($yaml)
        [IO.Directory]::Delete($dir)
        [IO.Directory]::Delete($scratch)
    }
}
function Get-ManagedCorePaths { return @{} }
function Get-ManagedCoreRecord($paths) { return $script:record }
function Get-InstalledModeProtectionCore { if ($script:damaged) {throw 'cache missing'}; return @{Hash='managed'} }
function Get-Item { @{VersionInfo=@{ProductVersion=$script:version}} }
function Get-CoreImageHash { $script:original }
$script:version='2.6.0'
$script:original='stock'
function Get-ManagedCoreIdentity($paths) {
    if (!$script:active) { throw 'No running core' }
    return @{Hash=$script:active}
}
function Get-ModeProtectionController {
    if (!$script:interface) { throw 'No compatible interface' }
    return @{Pipe='fixture'}
}
# Only a recorded v1.9.0 core on its original client can migrate in place.
& {
    $old='3FA902B62FDBADB5EC07E117EA5CC3831FAAE945A023D67024A602886B82790D'
    $vendorHash='AB30F18DBE4DAA7923CE119287E6493C190A63EB18CA12ECBC00AB2549AE7A89'
    $targetHash='B8F0BEB054AD9871D500DD065DE346F129D0EBE792546EDF9896A28894F54536'
    $registered=@{Phase='Enabled';Verge='2.6.0';Original=$vendorHash;Managed=$old}
    $baseline=@{Version='2.6.0';Identity=@{Hash=$old}}
    function Get-ManagedCoreRecord($paths) { $registered }
    function Get-ManagedCoreIdentity($paths) { $baseline.Identity }
    function Get-CoreImageHash { $vendorHash }
    function Get-InstalledModeProtectionCore([switch]$Bundled) { @{Hash=$targetHash} }
    Check ((Get-ManagedCoreCompatibility) -eq 'Changed') 'registered v1.9.0 requires migration'
    function Get-InstalledModeProtectionCore([switch]$Bundled) {
        if ($Bundled) { return @{Hash=$targetHash} }
        return @{Hash=$old}
    }
    Check ((Get-ManagedCoreCompatibility) -eq 'Changed') 'cached old selection must not hide the new bundle'
    Check ((Get-ManagedCoreUpdateTarget $registered).Hash -ceq $targetHash) 'prefer exact bundled successor'
    Assert-ManagedCoreSource @{} $registered $baseline $vendorHash
    $prefs=@{AutoMaintainCore=$true;AllowCoreUpdates=$true}
    Check (Test-CoreMaintenanceGrant $registered '2.6.0' $vendorHash $targetHash.ToLowerInvariant() $prefs) 'signed bundle with explicit update grant'
    Check (!(Test-CoreMaintenanceGrant $registered '2.6.0' $vendorHash ('C'*64) $prefs)) 'reject unknown replacement'
    foreach ($key in 'AutoMaintainCore','AllowCoreUpdates') {
        foreach ($bad in $false,'true',$null) {
            $wrong=$prefs.Clone()
            $wrong[$key]=$bad
            Check (!(Test-CoreMaintenanceGrant $registered '2.6.0' $vendorHash $targetHash $wrong)) "invalid migration grant $key"
        }
    }
    foreach ($case in 'missing','pending','disabled','client','backup','managed','live','vendor','version') {
        $priorCopy=$registered.Clone()
        $liveCopy=@{Version='2.6.0';Identity=@{Hash=$old}}
        $expectedVendor=$vendorHash
        switch ($case) {
            missing  { $priorCopy=$null }
            pending  { $priorCopy.Phase='Pending' }
            disabled { $priorCopy.Phase='Disabled' }
            client   { $priorCopy.Verge='2.5.0' }
            backup   { $priorCopy.Original='different' }
            managed  { $priorCopy.Managed='different' }
            live     { $liveCopy.Identity.Hash='different' }
            vendor   { $expectedVendor=$priorCopy.Original='different' }
            version  { $liveCopy.Version=$priorCopy.Verge='2.6.1' }
        }
        $rejected=$false
        try { Assert-ManagedCoreSource @{} $priorCopy $liveCopy $expectedVendor } catch { $rejected=$true }
        Check $rejected "reject v1.9.0 migration: $case"
    }
}
$script:record=$null
$script:active='stock'
Check ((Get-ManagedCoreCompatibility) -eq 'Stock') 'never configured'
$script:record=@{Phase='Enabled';Verge='2.6.0';Original='stock';Managed='managed'}
Check ((Get-ManagedCoreCompatibility) -eq 'Changed') 'official stock replaced managed core'
$script:active='managed'
$script:interface=$true
Check ((Get-ManagedCoreCompatibility) -eq 'Ready') 'matching hash and interface'
$script:version='2.6.1'
Check ((Get-ManagedCoreCompatibility) -eq 'Changed') 'new GUI with old managed service'
$script:version='2.6.0'
$script:original='replaced'
Check ((Get-ManagedCoreCompatibility) -eq 'Changed') 'new vendor with old managed service'
$script:original='stock'
$script:damaged=$true
Check ((Get-ManagedCoreCompatibility) -eq 'RecoveryPending') 'missing selected download offers recovery'
$script:damaged=$false
$script:interface=$false
Check ((Get-ManagedCoreCompatibility) -eq 'Unavailable') 'hash alone does not imply readiness'
$script:record.Phase='Pending'
$script:active=$null
Check ((Get-ManagedCoreCompatibility) -eq 'RecoveryPending') 'failed startup still offers recovery'

$ast=[Management.Automation.Language.Parser]::ParseFile((Join-Path $root 'Clash-Kill-Switch.ps1'),[ref]$null,[ref]$null)
$fn=$ast.EndBlock.Statements | Where-Object { $_ -is [Management.Automation.Language.FunctionDefinitionAst] -and $_.Name -eq 'Get-ModeReadback' }
. ([scriptblock]::Create($fn.Extent.Text))
function Get-ClientModeSnapshot { return @{Mode='global';Tun=$true} }
function Invoke-ModeProtectionBroker($action) { return @{Mode='off';Held=$false;RuleBoundary=$false;ProtectionReady=$false} }
$script:readCount=0
function Get-ManagedCoreCompatibility { ++$script:readCount; return $script:detected }
$script:detected='Ready'
Check ((Get-ModeReadback $true).CoreCompatibility -eq 'Ready') 'background read'
$script:detected='Changed'
Check ((Get-ModeReadback $true).CoreCompatibility -eq 'Ready' -and $script:readCount -eq 1) 'bounded polling interval'
$script:LastManagedCoreCheck=[datetime]::UtcNow.AddSeconds(-12)
Check ((Get-ModeReadback $true).CoreCompatibility -eq 'Changed' -and $script:readCount -eq 2) 'detect newly updated core'
Check ($null -eq (Get-ModeReadback $false).CoreCompatibility) 'portable mode does not poll'

# Exact-key local queries must be fresh and must not accept a different service.
$script:reads=0
function New-CimInstance($ClassName,$Key,$Property,[switch]$ClientOnly,$ErrorAction) {
    if (!$ClientOnly -or $ClassName -ne 'Win32_Service' -or $Key -ne 'Name' -or $Property.Name -cne 'clash_verge_service') {
        throw 'Only construct a local service key'
    }
    $Property
}
function Get-CimInstance($InputObject,$ErrorAction) {
    if ($InputObject.Name -cne 'clash_verge_service') { throw 'Expected instance lookup' }
    $script:reads++
    if ($script:reads -eq 1) { return @{Name=$InputObject.Name;State='Running'} }
    if ($script:reads -eq 2) { return @{Name=$InputObject.Name;State='Stopped'} }
    if ($script:reads -eq 3) { return @{Name='other'} }
    return $null
}
Check ((Get-ManagedVergeService).State -eq 'Running') 'service identified'
Check ((Get-ManagedVergeService).State -eq 'Stopped') 'fresh service status'
foreach ($bad in 'wrong name','absent') {
    $rejected=$false
    try { $null=Get-ManagedVergeService } catch { $rejected=$_.Exception.Message -like '*could not be identified*' }
    Check $rejected "reject service $bad"
}

$script:waits=@()
function Start-Sleep([int]$Milliseconds) { $script:waits+=$Milliseconds }
Wait-ManagedCoreSample 190 400
Wait-ManagedCoreSample 700 700
Wait-ManagedCoreSample 900 700
Wait-ManagedCoreSample 115 700
Check (($script:waits -join ',') -eq '210,585') 'do not sleep twice for time already spent checking'
function Invoke-MihomoPipeRequest { return '{"mode":"rule","tun":{"enable":true}}' }
function Get-ManagedCorePipeOwner($pipe) {
    return @{Id=$active.Id;StartTime=[datetime]::new($active.Started,[DateTimeKind]::Utc);Path=$paths.Live}
}
function Test-TunReady { return $true }
function Get-ManagedRuntimeStamp { return 1 }
function Get-ManagedVergeProcess($paths) {
    return @{Id=5;StartTime=[datetime]::new(0,[DateTimeKind]::Utc);HasExited=$false}
}
$script:observations=0
function Get-ManagedCoreIdentity($paths) {
    ++$script:observations
    $pidSample=if ($script:observations -eq 1) { 10 } else { 20 }
    return @{Id=$pidSample;Started=$pidSample;Pipe='fixture';Hash='expected'}
}
Wait-ManagedCoreReady @{} 'expected' 'rule' $true $false
Check ($script:observations -eq 4) 'restart resets the consecutive healthy observations'

# A bad observation resets the streak even when the process never changes.
$script:observations=0
function Get-ManagedCoreIdentity($paths) {
    ++$script:observations
    $hash=if ($script:observations -eq 3) { 'wrong' } else { 'expected' }
    return @{Id=1;Started=1;Pipe='fixture';Hash=$hash}
}
$script:interface=$true
Wait-ManagedCoreReady @{} 'expected' 'rule' $true $true
Check ($script:observations -eq 6) 'require three consecutive healthy observations after a bad hash'

# Service startup can yield a fully working controller before the GUI replaces it.
$script:observations=0
$script:stampReads=0
function Get-ManagedRuntimeStamp {
    ++$script:stampReads
    if ($script:stampReads -le 2) { return 9 }
    return 16
}
function Get-ManagedVergeProcess($paths) {
    $start=if ($script:observations -lt 5) { 12 } else { 13 }
    return @{Id=5;StartTime=[datetime]::new($start,[DateTimeKind]::Utc);HasExited=$false}
}
function Get-ManagedCoreIdentity($paths) {
    ++$script:observations
    $start=if ($script:observations -le 3) { 15 } else { 20 }
    return @{Id=$start;Started=$start;Pipe='fixture';Hash='expected'}
}
Wait-ManagedCoreReady @{} 'expected' 'rule' $true $true
Check ($script:observations -eq 8 -and $script:stampReads -eq 11) 'no probe before runtime publication, ignore interim core, reset on GUI restart'

$script:observations=0
$script:finalReads=0
function Get-ManagedCorePipeOwner($pipe) {
    $script:finalReads++
    $id=if ($script:finalReads -eq 1) { 30 } else { 20 }
    return @{Id=$id;StartTime=[datetime]::new($id,[DateTimeKind]::Utc);Path=$paths.Live}
}
Wait-ManagedCoreReady @{Live='fixture'} 'expected' 'rule' $true $true
Check ($script:observations -eq 11 -and $script:finalReads -eq 2) 'same hash PID change on last read requires three new samples'


# Only the initial wait can shorten. A failed hash discards the streak.
$script:intervals=@()
$script:observations=0
function Wait-ManagedCoreSample($elapsed,$ms) { $script:intervals+=$ms }
function Get-ManagedRuntimeStamp { 16 }
function Get-ManagedVergeProcess($paths) {
    @{Id=5;StartTime=[datetime]::new(12,[DateTimeKind]::Utc);HasExited=$false}
}
function Get-ManagedCoreIdentity($paths) {
    $script:observations++
    $hash=if ($script:observations -in 1,4) { 'bad' } else { 'expected' }
    @{Id=20;Started=20;Pipe='fixture';Hash=$hash}
}
Wait-ManagedCoreReady @{Live='fixture'} 'expected' 'rule' $true $true -ModeSwitch
Check ($script:observations -eq 7 -and ($script:intervals -join ',') -eq '120,700,700,120,700,700') 'mode switch never shortens a healthy streak'

# Don't accept a cached Running/Stopped status or act on a pending transition.
foreach ($goal in 'Running','Stopped') {
    $control=[pscustomobject]@{Status=$goal;Goal=$goal;Reads=0}
    Add-Member -InputObject $control -MemberType ScriptMethod -Name Refresh -Value {
        $this.Reads++
        if ($this.Reads -eq 1) { $this.Status='Pending' } else { $this.Status=$this.Goal }
    }
    $script:waits=@()
    Wait-VergeServiceStatus $control $goal
    Check ($control.Reads -eq 2 -and ($script:waits -join ',') -eq '30') "refresh before trusting service $goal"
}
Add-Member -InputObject $control -MemberType ScriptMethod -Name Refresh -Force -Value { throw 'lost service' }
$denied=$false
try { Wait-VergeServiceStatus $control 'Stopped' } catch { $denied=$true }
Check $denied 'failed refresh cannot accept stale service status'

# A transient TUN reading cannot become the rollback target.
$script:samples=0
$script:unstable=$false
function Get-ManagedCoreBaseline($paths) {
    $script:samples++
    $n=$script:samples
    $id=if ($n -le 2) { 1 } else { 2 }
    $on=if ($script:unstable) { $n % 2 -eq 0 } else { $n -ne 3 }
    @{Identity=@{Id=$id;Started=$id;Hash='fixture'};Mode='rule';Tun=$on}
}
$stable=Get-StableManagedCoreBaseline @{}
Check ($stable.Tun -and $stable.Identity.Id -eq 2 -and $script:samples -eq 6) 'stable TUN and process required'
$script:samples=0
$script:unstable=$true
function T($zh,$en) { $en }
$stopped=$false
try { $null=Get-StableManagedCoreBaseline @{} } catch { $stopped=$_.Exception.Message -like 'Core, mode or TUN is not stable*' }
Check ($stopped -and $script:samples -eq 6) 'unstable TUN rejected before any write'

# Exercise Windows' actual file replacement with a temporary test record.
function Set-ManagedCoreBackupOwner($path) {}
function Test-ProtectedExecutablePath($path,[switch]$RequireTrustedAncestors) { $true }
$scratch=Join-Path ([IO.Path]::GetTempPath()) ([guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($scratch)
$recordPaths=@{Store=$scratch;Record=(Join-Path $scratch 'switch.json')}
try {
    Save-ManagedCoreRecord $recordPaths @{Phase='Pending'}
    Save-ManagedCoreRecord $recordPaths @{Phase='Enabled'}
    $saved=(Get-Content -LiteralPath $recordPaths.Record -Raw)|ConvertFrom-Json
    Check ($saved.Phase -eq 'Enabled' -and @(Get-ChildItem -LiteralPath $scratch).Count -eq 1) 'atomic record replacement'
} finally {
    [IO.File]::Delete($recordPaths.Record)
    [IO.Directory]::Delete($scratch)
}
# Only the exact root field may be changed. Never touch nested keys or comments.
$sample = [string][char]0xFEFF + "mode: 'rule'  # saved" + [Environment]::NewLine + '  mode: direct'
$modeField = Read-VergeModeText $sample
Check ($modeField.Value -ceq 'rule' -and ($sample.Remove($modeField.Index,$modeField.Length).Insert($modeField.Index,'global') -ceq $sample.Replace("'rule'","'global'"))) 'exact mode field and BOM'
foreach ($bad in @('  mode: rule', 'mode: not-global', 'mode: [global]', ('mode: rule'+[char]10+'mode: global'),('mode: rule'+[char]10+'"mode": global'))) {
    $denied=$false
    try { $null=Read-VergeModeText $bad } catch { $denied=$true }
    Check $denied 'missing or ambiguous mode rejected'
}
function Get-VergeModePreference { @{Mode=$script:persisted} }
function Invoke-MihomoPipeRequest { $script:runtime }
function Test-TunReady { $script:tunUp }
$script:persisted='global'
$script:tunUp=$true
$script:runtime='{"mode":"global","tun":{"enable":true}}'
Check ($null -eq (Assert-VergeMode @{} 'global')) 'intermediate validation returns no pipeline output'
$view=Assert-VergeMode @{Interlock=$true} 'global' -PassThru
Check ($view.Mode -ceq 'global' -and $view.Tun -and $view.Interlock) 'return authenticated client state'
Check (!(Assert-VergeMode @{Interlock='false'} 'global' -PassThru).Interlock) 'do not invent interlock status'
foreach($scenario in 'verge-rule','core-rule','tun-down','missing','weak','array') {
    $script:persisted=if($scenario -eq 'verge-rule'){'rule'}else{'global'}
    $script:tunUp=$scenario -ne 'tun-down'
    $script:runtime=switch($scenario){
        'core-rule' { '{"mode":"rule","tun":{"enable":true}}' }
        'weak' { '{"mode":"global","tun":{"enable":"true"}}' }
        'array' { '{"mode":["global"],"tun":{"enable":true}}' }
        'missing' { '{"mode":"global"}' }
        default { '{"mode":"global","tun":{"enable":true}}' }
    }
    $denied=$false
    try { Assert-VergeMode @{} 'global' } catch { $denied=$true }
    Check $denied "no Global handoff on mismatch $scenario"
}

# Use different fallback values so partial results cannot pass unnoticed.
function Get-NetAdapter { $script:cards }
function Get-NetIPInterface { $script:bindings }
function Get-NetRoute { if ($case -eq 'failed') { throw 'route query' }; $script:routes }
function Get-NetIPConfiguration {
    $script:fallback++
    @{InterfaceIndex=6;IPv4DefaultGateway=@{NextHop='192.0.2.8'}}
    @{InterfaceIndex=9;IPv4DefaultGateway=@{NextHop='192.0.2.99'}}
}
function Get-CimInstance {
    @{InterfaceIndex=6;DHCPServer='192.0.2.2'}
    @{InterfaceIndex=9;DHCPServer='192.0.2.99'}
}
foreach ($case in 'normal','hidden','onlink','multiple','missing','alias','duplicate','wildcard','failed') {
    $script:fallback=0
    $script:cards=@(@{InterfaceIndex=5;Hidden=$false},@{InterfaceIndex=6;Hidden=($case -eq 'hidden')})
    $name=if ($case -eq 'wildcard') { 'B[1]' } else { 'B' }
    $script:bindings=@(@{InterfaceIndex=5;InterfaceAlias='A'},@{InterfaceIndex=6;InterfaceAlias=$name})
    $hop=if ($case -eq 'onlink') { '0.0.0.0' } else { '192.0.2.6' }
    $script:routes=@(
        @{InterfaceIndex=5;InterfaceAlias='A';DestinationPrefix='0.0.0.0/0';NextHop='192.0.2.5'}
        @{InterfaceIndex=6;InterfaceAlias=$name;DestinationPrefix='0.0.0.0/0';NextHop=$hop}
        @{InterfaceIndex=9;InterfaceAlias='Tun';DestinationPrefix='0.0.0.0/0';NextHop='192.0.2.99'}
        @{InterfaceIndex=5;InterfaceAlias='A';DestinationPrefix='192.0.2.0/24';NextHop='192.0.2.7'}
    )
    switch ($case) {
        'multiple' { $script:routes+=$script:routes[1] }
        'missing' { $script:cards=@($script:cards[0]) }
        'alias' { $script:bindings+=@{InterfaceIndex=6;InterfaceAlias='C'} }
        'duplicate' { $script:bindings+=@{InterfaceIndex=8;InterfaceAlias='B'} }
    }
    $want=switch ($case) {
        'normal' { '192.0.2.2,192.0.2.5,192.0.2.6' }
        {$_ -in 'hidden','onlink'} { '192.0.2.2,192.0.2.5' }
        default { '192.0.2.2,192.0.2.8' }
    }
    $got=(Get-PhysicalDhcpServerIps 9 | Sort-Object) -join ','
    Check ($got -ceq $want -and $script:fallback -eq [int]($case -notin 'normal','hidden','onlink')) "gateway set $case"
}

"PASS $script:count managed core compatibility checks"
