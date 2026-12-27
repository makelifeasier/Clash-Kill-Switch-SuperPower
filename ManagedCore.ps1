# Windows Clash Verge service-mode core switching. Loaded by the elevated tray.
# A change made only through Mihomo /configs is invisible to Verge. Read just
# its root mode, preserving all user settings byte for byte, including the BOM.
function Read-VergeModeText([string]$text) {
    $keys = [regex]::Matches($text,'(?im)^(?:\uFEFF)?(?:mode|''mode''|"mode")[ \t]*:')
    $items = [regex]::Matches($text,'(?im)^(?:\uFEFF)?mode:[ \t]*(?<quote>[''"]?)(?<value>global|rule|direct)\k<quote>[ \t]*(?:#[^\r\n]*)?\r?$')
    if ($keys.Count -ne 1 -or $items.Count -ne 1) { throw 'Cannot identify the saved Clash Verge mode.' }
    return $items[0].Groups['value']
}

function Get-VergeModePreference {
    $path = Join-Path $env:APPDATA 'io.github.clash-verge-rev.clash-verge-rev\config.yaml'
    # Verge can briefly own the file while saving the new mode.
    # Retry only Windows sharing/lock violations, validating the path on each read.
    for ($attempt = 0; ; $attempt++) {
        $file = Get-Item -LiteralPath $path -Force -ErrorAction Stop
        if ($file.PSIsContainer -or $file.Length -gt 4MB -or
            (($file.Attributes -bor $file.Directory.Attributes) -band [IO.FileAttributes]::ReparsePoint)) { throw 'Unexpected Clash Verge preferences.' }
        try {
            $bytes = [IO.File]::ReadAllBytes($path)
            break
        } catch [IO.IOException] {
            if ($attempt -ge 5 -or ($_.Exception.GetBaseException().HResult -band 0xFFFF) -notin 32,33) { throw }
            Start-Sleep -Milliseconds 40
        }
    }
    $text = [Text.UTF8Encoding]::new($false,$true).GetString($bytes)
    $field = Read-VergeModeText $text
    return @{Path=$path;File=$file;Text=$text;Mode=$field.Value.ToLowerInvariant();Field=$field}
}

function Assert-VergeMode($controller,[string]$target,[switch]$PassThru) {
    $cfg = (Invoke-MihomoPipeRequest $controller.Pipe '/configs' -ExpectedCoreHash $controller.Hash) | ConvertFrom-Json
    if ($cfg.mode -isnot [string] -or $cfg.mode -ine $target -or $cfg.tun.enable -isnot [bool] -or !$cfg.tun.enable -or
        !(Test-TunReady) -or (Get-VergeModePreference).Mode -cne $target) {
        throw (T 'Clash Verge 保存的模式、运行核心或 TUN 未同步，未确认接管。' 'Saved and active mode or TUN not verified.')
    }
    if ($PassThru -and $controller.HotSwitch) {
        Assert-HotSwitchHold
        Assert-HotSwitchSelection $controller.HotSwitch $controller
        Assert-HotSwitchOwner $controller.HotSwitch $controller
    }
    if ($PassThru) {
        # Display the authenticated reply, never a prediction from the clicked button.
        return @{ Mode=$cfg.mode.ToLowerInvariant(); Tun=$cfg.tun.enable; Interlock=($controller.Interlock -is [bool] -and $controller.Interlock) }
    }
}

function Set-VerifiedModeHold([ValidateSet('global','rule')][string]$target) {
    $stage = Invoke-ModeProtectionBroker stage -Mode $target
    if ($stage.Mode -ine $target -or $stage.Held -isnot [bool] -or !$stage.Held -or ![ClashKillSwitch]::PersistentModeHoldVerified()) {
        throw 'Could not verify the persistent network hold.'
    }
}

function Assert-HotSwitchHold {
    $hold = $TrayWorkerState.ActivationHold
    if (!$hold -or !$hold.IsActivationHoldVerified()) { throw 'No verified outer packet hold.' }
}

# Explorer may not have assigned a rectangle to a folded icon since sign-in.
# Open only Explorer's one verified overflow control, without global keystrokes.
function Initialize-VergeTray {
    $bar = [VergeModeMenu]::ExplorerWindow($false)
    if (!$bar.ToInt64() -or [VergeModeMenu]::ExplorerWindow($true).ToInt64()) { return $false }
    Add-Type -AssemblyName UIAutomationClient,UIAutomationTypes -ErrorAction Stop
    $uia = [Windows.Automation.AutomationElement]
    $shell = $uia::FromHandle($bar)
    $filter = [Windows.Automation.PropertyCondition]::new($uia::ClassNameProperty, 'SystemTray.NormalButton')
    $matches = @($shell.FindAll([Windows.Automation.TreeScope]::Descendants, $filter) | Where-Object {
        $_.Current.AutomationId -ceq 'SystemTrayIcon' -and $_.Current.IsEnabled -and !$_.Current.IsOffscreen -and
        $_.Current.Name -in 'Show hidden icons','显示隐藏的图标','显示隐藏图标','顯示隱藏的圖示','顯示隱藏圖示'
    })
    if ($matches.Count -ne 1 -or $bar -ne [VergeModeMenu]::ExplorerWindow($false)) { return $false }
    $button = $matches[0].GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern)
    $button.Invoke()
    $timer = [Diagnostics.Stopwatch]::StartNew()
    do {
        Start-Sleep -Milliseconds 30
        if ([VergeModeMenu]::ExplorerWindow($true).ToInt64()) {
            Start-Sleep -Milliseconds 120
            if ([VergeModeMenu]::ExplorerWindow($true).ToInt64()) { $button.Invoke() }
            return $true
        }
    } while ($timer.ElapsedMilliseconds -lt 1200)
    return $false
}

function Invoke-VergeModeMenu($gui, [string]$from, [string]$target) {
    try {
        if ([VergeModeMenu]::TrySwitch($gui, $from, $target)) { return }
        if (!(Initialize-VergeTray) -or ![VergeModeMenu]::TrySwitch($gui, $from, $target)) {
            throw 'Verge menu unavailable.'
        }
    }
    catch {
        throw ((T '未能确认 Clash Verge 托盘菜单，请关闭已展开的菜单后重试。' 'Cannot verify the Clash Verge tray menu. Close any open menu and retry.') + ' ' + $_.Exception.GetBaseException().Message)
    }
}

# A hot change must keep the ORIGINAL owner. A replacement with the same
# executable hash is a different session, even if it reports the correct mode.
function Assert-HotSwitchOwner($ticket, $controller) {
    $base = $ticket.Base
    $paths = $ticket.Paths
    $gui = Get-ManagedVergeProcess $paths
    $svc = Get-ManagedVergeService
    $identity = Get-ManagedCoreIdentity $paths
    if ($base.Gui.HasExited -or $base.Service.HasExited -or $gui.Id -ne $base.Gui.Id -or
        $gui.StartTime.ToUniversalTime().Ticks -ne $base.GuiStarted -or $svc.State -ne 'Running' -or
        (Get-Process -Id $svc.ProcessId -ErrorAction Stop).StartTime.ToUniversalTime().Ticks -ne $base.ServiceStarted -or
        $svc.StartName -ine 'LocalSystem' -or $svc.PathName.Trim('"') -ine $paths.ServiceImage -or
        $svc.ProcessId -ne $base.Service.Id -or $identity.Id -ne $base.Identity.Id -or
        $identity.Started -ne $base.Identity.Started -or $identity.Pipe -cne $base.Identity.Pipe -or
        $identity.Hash -cne $base.Identity.Hash -or $controller.Hash -ine $identity.Hash -or
        $controller.Pipe -cne $identity.Pipe -or $controller.Interlock -isnot [bool] -or !$controller.Interlock) {
        throw 'Clash Verge, service or core changed during live handoff.'
    }
}

function Assert-HotSwitchSelection($ticket, $controller) {
    if ($ticket.Selection -cne (Get-HotSwitchSelection $controller)) {
        throw (T '节点选择已变化，已停止切换。请检查 Clash Verge。' 'Proxy selection changed during the switch. Check Clash Verge.')
    }
}

function Wait-VergeModeSaved([string]$target) {
    $clock = [Diagnostics.Stopwatch]::StartNew()
    do {
        if ((Get-VergeModePreference).Mode -ceq $target) { return }
        Start-Sleep -Milliseconds 40
    } while ($clock.ElapsedMilliseconds -lt 4500)
    throw (T 'Clash Verge 未确认保存目标模式，已保持阻断。' 'Verge did not save the requested mode. Traffic stays blocked.')
}

function Switch-ManagedVergeMode($controller,[ValidateSet('global','rule')][string]$target) {
    Assert-HotSwitchHold
    $lock = [Threading.Mutex]::new($false,'Global\MihomoKillSwitch.ManagedCore')
    $owns = $staged = $false
    try {
        try { $owns=$lock.WaitOne(0) } catch [Threading.AbandonedMutexException] { $owns=$true }
        if (!$owns) { throw 'Another core switch is in progress.' }
        $paths = Get-ManagedCorePaths
        $base = Get-ManagedCoreBaseline $paths
        if ($base.Identity.Hash -ine $controller.Hash -or $base.Identity.Pipe -cne $controller.Pipe -or
            $controller.Interlock -isnot [bool] -or !$controller.Interlock -or !$base.Tun -or !(Test-TunReady) -or
            !(Test-ManagedCorePair $paths (Get-ManagedCoreRecord $paths) $controller.Hash)) { throw 'Core identity or TUN changed.' }
        $saved = (Get-VergeModePreference).Mode
        if ($saved -notin 'rule','global' -or $base.Mode -ine $saved) {
            throw (T '请先确认 Clash Verge 中的模式和已保存的设置一致。' 'Confirm the saved and active Verge modes match first.')
        }
        $ticket = @{ Base=$base; Paths=$paths; Selection=(Get-HotSwitchSelection $controller) }
        if (!$ticket.Selection) { throw 'Missing proxy selection.' }
        Set-VerifiedModeHold $target
        $staged = $true
        if ($saved -cne $target) {
            Invoke-VergeModeMenu $base.Gui $saved $target
            Wait-VergeModeSaved $target
        }
        # Never carry old TCP/UDP flows across a mode boundary. Verge's own
        # automatic disconnection is optional and cannot be assumed.
        Assert-HotSwitchHold
        Close-HotSwitchConnections $controller
        $timer = [Diagnostics.Stopwatch]::new()
        for ($n=0; $n -lt 3; $n++) {
            if ($n) { Wait-ManagedCoreSample $timer.ElapsedMilliseconds 700 }
            $timer.Restart()
            $controller = Get-ModeProtectionController
            Assert-HotSwitchOwner $ticket $controller
            Assert-VergeMode $controller $target
            Assert-HotSwitchSelection $ticket $controller
        }
        Assert-HotSwitchHold
        $controller.HotSwitch = $ticket
        return $controller
    } catch {
        # The interlock may have acknowledged Rule already. Reassert a
        # persistent hold before reporting failure. Keep the outer hold too.
        if ($staged) { Set-VerifiedModeHold $target }
        throw
    } finally { if ($owns) { $lock.ReleaseMutex() }; $lock.Dispose() }
}

# A live /configs hint is insufficient to authorize restarting Verge. Also
# require an unambiguous, saved TUN preference, and never write preferences.
function Test-VergeTunRequested {
    $path = Join-Path $env:APPDATA 'io.github.clash-verge-rev.clash-verge-rev\verge.yaml'
    $file = Get-Item -LiteralPath $path -Force -ErrorAction Stop
    if ($file.PSIsContainer -or $file.Length -gt 4MB -or
        (($file.Attributes -bor $file.Directory.Attributes) -band [IO.FileAttributes]::ReparsePoint)) { return $false }
    $text = [IO.File]::ReadAllText($path,[Text.UTF8Encoding]::new($false,$true))
    $keys = [regex]::Matches($text,'(?im)^(?:enable_tun_mode|''enable_tun_mode''|"enable_tun_mode")[ \t]*:')
    return ($keys.Count -eq 1 -and $text -cmatch '(?m)^enable_tun_mode:[ \t]*true[ \t]*(?:#[^\r\n]*)?\r?$')
}

function Restore-ManagedTun([ValidateSet('rule','global')][string]$target, $confirmedRecovery = $null) {
    Assert-HotSwitchHold
    $lock = Enter-NamedMutex 'Global\MihomoKillSwitch.ManagedCore' 'Another core operation is in progress.'
    $staged = $false
    try {
        $paths = Get-ManagedCorePaths
        $base = Get-ManagedCoreBaseline $paths
        $controller = Get-ModeProtectionController
        $policy = Invoke-ModeProtectionBroker status
        $old = $TrayWorkerState.Session
        $started = $TrayWorkerState.Started
        if ($MihomoConfig -or !$base.Tun -or $base.Mode -ine $target -or !(Test-ActiveModeReceipt $policy $target) -or
            !(Test-ManagedCorePair $paths (Get-ManagedCoreRecord $paths) $controller.Hash) -or
            ($target -eq 'rule' -and $old) -or
            ($target -eq 'global' -and (!$old -or ![object]::ReferenceEquals($old,$started.Session) -or
                !$started.Effective.PinUpstreamIps -or !$started.Effective.PacketLayerLock -or !$started.UpstreamFingerprint -or
                !$old.OwnsGlobalPacketPolicy()))) { throw 'TUN recovery preconditions changed.' }
        $ticket = @{ Base=$base; Paths=$paths; Selection=(Get-HotSwitchSelection $controller) }
        $selectors = Get-HotSwitchSelection $controller -AcrossRestart
        if (!$ticket.Selection -or !$selectors) { throw 'Cannot verify the current proxy selection.' }
        if ($null -ne $confirmedRecovery -and (
            $confirmedRecovery.Selection -isnot [string] -or $confirmedRecovery.Selection -cne $ticket.Selection -or
            $confirmedRecovery.CoreHash -isnot [string] -or $confirmedRecovery.CoreHash -ine $controller.Hash -or
            $confirmedRecovery.Resident -isnot [bool] -or $confirmedRecovery.Resident -ne $policy.Resident)) {
            throw 'Recovery preflight changed. Check protection and the selected proxy again.'
        }
        Assert-HotSwitchOwner $ticket $controller
        Assert-HotSwitchSelection $ticket $controller
        if (!(Test-VergeTunRequested) -or (Get-VergeModePreference).Mode -cne $target) { throw 'Saved mode or TUN changed.' }
        $preflight = Invoke-ModeProtectionBroker status
        if (!(Test-ActiveModeReceipt $preflight $target) -or $preflight.Resident -ne $policy.Resident) {
            throw 'Protection changed before TUN recovery.'
        }
        Assert-HotSwitchHold
        Set-VerifiedModeHold $target
        $staged = $true
        Assert-HotSwitchHold
        # Skip a restart if Windows has already recovered. Rebind either
        # way because the restored adapter can have a different interface id.
        if (!(Test-TunReady -RequireReading)) {
            $cfg = (Invoke-MihomoPipeRequest $controller.Pipe '/configs' -ExpectedCoreHash $controller.Hash) | ConvertFrom-Json
            if ($cfg.mode -ine $target -or $cfg.tun.enable -isnot [bool] -or !$cfg.tun.enable -or !(Test-VergeTunRequested)) {
                throw 'TUN or mode was changed before recovery.'
            }
            Assert-HotSwitchOwner $ticket $controller
            Assert-HotSwitchSelection $ticket $controller
            $stage = Invoke-ModeProtectionBroker status
            if ($stage.Mode -cne $target -or $stage.Held -isnot [bool] -or !$stage.Held -or
                $null -ne $stage.Requested -or $stage.Resident -isnot [bool] -or $stage.Resident -ne $policy.Resident -or
                $stage.ResidentVerified -isnot [bool] -or $stage.ResidentVerified -ne $policy.Resident) {
                throw 'The service hold changed before restarting Verge.'
            }
            Assert-HotSwitchHold
            Stop-ManagedVerge $paths -ModeSwitch -ExpectedOwner $base
            Assert-HotSwitchHold
            Start-ManagedVerge $paths -ModeSwitch
            Wait-ManagedCoreReady $paths $base.Identity.Hash $target $true $true -ModeSwitch
            Assert-HotSwitchHold
            $next = Get-ManagedCoreBaseline $paths
            if ($next.Identity.Hash -cne $base.Identity.Hash -or $next.Version -cne $base.Version -or
                $next.Mode -ine $target -or !$next.Tun -or
                !(Test-ManagedCorePair $paths (Get-ManagedCoreRecord $paths) $next.Identity.Hash)) { throw 'Unexpected Verge restart.' }
            $controller = Get-ModeProtectionController
            $ticket = @{ Base=$next; Paths=$paths; Selection=(Get-HotSwitchSelection $controller) }
        }
        if (!$ticket.Selection -or $selectors -cne (Get-HotSwitchSelection $controller -AcrossRestart) -or !(Test-VergeTunRequested)) {
            throw 'The proxy selection or TUN preference changed during recovery.'
        }
        $controller.HotSwitch = $ticket
        Assert-VergeMode $controller $target -PassThru | Out-Null
        $live = Invoke-ModeProtectionBroker status
        if ($live.Mode -cne $target -or $null -ne $live.Requested -or $live.Resident -isnot [bool] -or
            $live.Resident -ne $policy.Resident -or $live.ResidentVerified -isnot [bool] -or
            $live.ResidentVerified -ne $policy.Resident) { throw 'Protection changed during recovery.' }
        # Startup can already have acknowledged a hold. Use a fresh generation
        # to bind the restored adapter, without changing the selected mode.
        Set-VerifiedModeHold $target
        Assert-HotSwitchHold
        if ($target -eq 'global') {
            $slot = if ($old.ActiveSlot -eq 0) { 1 } else { 0 }
            $new = Start-Protection $false $started.Effective $slot
            if ($new.UpstreamFingerprint -cne $started.UpstreamFingerprint -or !$new.Session.OwnsGlobalPacketPolicy()) {
                $new.Session.Dispose()
                throw 'Global IP lock changed during TUN recovery.'
            }
            $TrayWorkerState.Started = $new
            $TrayWorkerState.Session = $new.Session
            $old.Dispose()
        }
        Assert-HotSwitchHold
        $null = Invoke-MihomoPipeRequest $controller.Pipe '/clashkill-interlock' -Method POST -ExpectedCoreHash $controller.Hash
        $status = Invoke-ModeProtectionBroker status
        if (!(Test-ActiveModeReceipt $status $target) -or $status.Resident -ne $policy.Resident -or
            ($target -eq 'global' -and $new.TunIfIndex -ne (Get-ValidatedTunAdapter).ifIndex)) { throw 'TUN handoff not verified.' }
        $view = Assert-VergeMode $controller $target -PassThru
        return @{ ClientMode=$view; ModeProtection=$status; RecoveredTun=$true; Started=$TrayWorkerState.Started
            ActivationId=$TrayWorkerState.ActivationId; Message=(T 'TUN 已恢复，原模式、节点和防护均已核验。' 'TUN restored. Mode, proxy and protection verified.') }
    } catch {
        if ($staged) { Set-VerifiedModeHold $target }
        throw
    } finally { Exit-NamedMutex $lock }
}

function Get-ManagedCorePaths {
    $product = Split-Path -Parent $script:SettingsPath
    $verge = Join-Path $env:ProgramFiles 'Clash Verge'
    $service = Join-Path $env:ProgramData 'clash-verge-service'
    $records = Join-Path $product 'CoreSwitch'
    @{
        Gui = Join-Path $verge 'clash-verge.exe'
        Installer = Join-Path $verge 'resources\clash-verge-service-install.exe'
        ServiceImage = Join-Path $service 'bin\clash-verge-service.exe'
        Live = Join-Path $service 'cores\verge-mihomo.exe'
        Original = Join-Path $verge 'verge-mihomo.exe'
        Package = Join-Path $product 'verge-mihomo.exe'
        Store = $records
        Record = Join-Path $records 'switch.json'
    }
}

function Set-ManagedCoreBackupOwner([string]$path) {
    $acl = Get-Acl -LiteralPath $path
    $owner = [Security.Principal.SecurityIdentifier]::new('S-1-5-32-544')
    $acl.SetOwner($owner)
    Set-Acl -LiteralPath $path -AclObject $acl
    if (!(Test-ProtectedExecutablePath $path -RequireTrustedAncestors)) { throw 'Core recovery file permissions are not protected.' }
}

function New-ManagedCoreBackupDirectory([string]$path) {
    if (!(Test-Path -LiteralPath $path)) {
        if (!(Test-ProtectedExecutablePath (Split-Path -Parent $path) -RequireTrustedAncestors)) { throw 'Untrusted recovery parent.' }
        [void](New-Item -ItemType Directory -Path $path)
        Set-ManagedCoreBackupOwner $path
    }
    if (!(Test-Path -LiteralPath $path -PathType Container) -or !(Test-ProtectedExecutablePath $path -RequireTrustedAncestors)) {
        throw 'Untrusted core recovery directory.'
    }
}

function Get-ManagedCoreRecord($paths) {
    if (!(Test-Path -LiteralPath $paths.Record)) { return $null }
    if (!(Test-ProtectedExecutablePath $paths.Record -RequireTrustedAncestors) -or
        (Get-Item -LiteralPath $paths.Record).Length -gt 4096) { throw 'Untrusted core recovery record.' }
    $record = [IO.File]::ReadAllText($paths.Record) | ConvertFrom-Json
    if ($record.Schema -ne 1 -or $record.Original -cnotmatch '^[A-F0-9]{64}$' -or
        $record.Managed -cnotmatch '^[A-F0-9]{64}$' -or $record.Phase -notin 'Pending','Enabled','Restored' -or
        $record.Mode -notin 'global','rule','direct' -or $record.Tun -isnot [bool] -or
        $record.Verge -notmatch '^\d+\.\d+\.\d+$') { throw 'Invalid core recovery record.' }
    return $record
}

function Save-ManagedCoreRecord($paths, $record) {
    $temp = Join-Path $paths.Store ([guid]::NewGuid().ToString('N') + '.tmp')
    $previous = $temp + '.previous'
    try {
        [IO.File]::WriteAllText($temp, ($record | ConvertTo-Json -Compress))
        Set-ManagedCoreBackupOwner $temp
        if (Test-Path -LiteralPath $paths.Record) {
            if (!(Test-ProtectedExecutablePath $paths.Record -RequireTrustedAncestors)) { throw 'Untrusted core recovery record.' }
            [IO.File]::Replace($temp, $paths.Record, $previous)
        } else { [IO.File]::Move($temp, $paths.Record) }
    } finally {
        foreach ($scratch in @($temp,$previous)) {
            if (Test-Path -LiteralPath $scratch) { [IO.File]::Delete($scratch) }
        }
    }
}

function Get-ManagedCorePipeOwner([string]$pipeName) {
    $pipe = [IO.Pipes.NamedPipeClientStream]::new('.', $pipeName, [IO.Pipes.PipeDirection]::InOut)
    try {
        $pipe.Connect(1200)
        Get-Process -Id ([ClashKillSwitch]::NamedPipeServerProcessId($pipe))
    } finally { $pipe.Dispose() }
}

function Get-ManagedCoreIdentity($paths) {
    $client = Get-MihomoClientContext
    if (!$client.Pipe) { throw 'A local Clash Verge controller pipe is required.' }
    $owner = Get-ManagedCorePipeOwner $client.Pipe
    if ($owner.Path -ine $paths.Live -or !(Test-ProtectedExecutablePath $paths.Live -RequireTrustedAncestors)) {
        throw 'The active core is not the protected Clash Verge stable service core.'
    }
    @{
        Pipe = $client.Pipe
        Id = $owner.Id
        Started = $owner.StartTime.ToUniversalTime().Ticks
        Hash = Get-CoreImageHash $paths.Live
    }
}

function Test-ManagedCorePair($paths,$record,[string]$hash) {
    if (!$record) { return $true }
    return ($record.Phase -eq 'Enabled' -and $hash -ieq $record.Managed -and
        (Get-Item -LiteralPath $paths.Gui).VersionInfo.ProductVersion -ceq $record.Verge -and
        (Get-CoreImageHash $paths.Original) -ceq $record.Original)
}

function Get-ManagedCoreCompatibility {
    $paths = Get-ManagedCorePaths
    # Pin only for this read. Get-CoreImageHash still reopens the current
    # path and verifies file identity before reusing a digest.
    $switchImageReads = [Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
    try {
        $record = Get-ManagedCoreRecord $paths
        if ($record -and $record.Phase -eq 'Pending') { return 'RecoveryPending' }
        $identity = Get-ManagedCoreIdentity $paths
        if ($record -and $record.Phase -eq 'Enabled') {
            if (!(Test-ManagedCorePair $paths $record $identity.Hash)) { return 'Changed' }
            # A damaged download must not prevent restoring a known original.
            try { $package = Get-ManagedCoreUpdateTarget $record } catch { return 'RecoveryPending' }
            if ($identity.Hash -ine $package.Hash) {
                try {
                    Assert-ManagedCoreSource $paths $record @{Identity=$identity;Version=$record.Verge} $record.Original
                    if (Test-BundledCoreMigration $record $record.Verge $record.Original $package.Hash) {
                        return 'Changed'
                    }
                    # Other migrations still require an explicit request.
                    return 'Stock'
                } catch { return 'RecoveryPending' }
            }
        } else { $package = Get-InstalledModeProtectionCore }
        if ($identity.Hash -eq $package.Hash -and (Test-ManagedCorePair $paths $record $identity.Hash)) {
            $null = Get-ModeProtectionController
            return 'Ready'
        }
        return 'Stock'
    } catch { return 'Unavailable' }
    finally {
        foreach ($image in $switchImageReads.Values) { $image.Stream.Dispose() }
        $switchImageReads.Clear()
    }
}

# Construct only a local lookup key. Read a fresh service instance on every check,
# including immediately before stopping Verge. Do not enumerate unrelated services.
function Get-ManagedVergeService {
    $key = New-CimInstance -ClassName Win32_Service -Key Name -Property @{Name='clash_verge_service'} -ClientOnly -ErrorAction Stop
    $service = Get-CimInstance -InputObject $key -ErrorAction Stop
    if (!$service -or $service.Name -ine 'clash_verge_service') { throw 'The Clash Verge service could not be identified.' }
    return $service
}

function Get-ManagedVergeProcess($paths) {
    $gui = @(Get-Process -Name 'clash-verge' -ErrorAction SilentlyContinue)
    if ($gui.Count -ne 1 -or $gui[0].Path -ine $paths.Gui -or
        $gui[0].SessionId -ne (Get-Process -Id $PID).SessionId) { throw 'Open the installed Clash Verge in this Windows session first.' }
    return $gui[0]
}

function Get-ManagedCoreBaseline($paths) {
    foreach ($path in @($paths.Gui,$paths.Installer,$paths.ServiceImage,$paths.Live,$paths.Original,$paths.Package)) {
        if (!(Test-ProtectedExecutablePath $path -RequireTrustedAncestors)) { throw 'Clash Verge or the managed core is not in its protected install directory.' }
    }
    $vergeVersion = (Get-Item -LiteralPath $paths.Gui).VersionInfo.ProductVersion
    if ($vergeVersion -notmatch '^\d+\.\d+\.\d+$') { throw 'Could not identify Clash Verge.' }
    $registered = Get-ManagedVergeService
    if (!$registered -or $registered.State -ne 'Running' -or $registered.StartName -ne 'LocalSystem' -or
        $registered.PathName.Trim('"') -ine $paths.ServiceImage) { throw 'The supported Clash Verge service is not running.' }
    $gui = Get-ManagedVergeProcess $paths
    $service = Get-Process -Id $registered.ProcessId -ErrorAction Stop
    $guiStarted = $gui.StartTime.ToUniversalTime().Ticks
    $serviceStarted = $service.StartTime.ToUniversalTime().Ticks
    $identity = Get-ManagedCoreIdentity $paths
    $cfg = (Invoke-MihomoPipeRequest $identity.Pipe '/configs' -ExpectedCoreHash $identity.Hash) | ConvertFrom-Json
    if ($cfg.mode -notin 'global','rule','direct' -or $cfg.tun.enable -isnot [bool]) { throw 'Cannot verify the current mode and TUN status.' }
    @{
        Version = $vergeVersion
        Service = $service
        ServiceStarted = $serviceStarted
        Gui = $gui
        GuiStarted = $guiStarted
        Identity = $identity
        Mode = [string]$cfg.mode
        Tun = [bool]$cfg.tun.enable
    }
}

# Space the starts of successive probes. A slow hash or adapter check already
# accounts for part of the interval; never shorten the gap between start times.
function Wait-ManagedCoreSample([long]$elapsedMs, [int]$intervalMs) {
    $remaining = $intervalMs - $elapsedMs
    if ($remaining -gt 0) { Start-Sleep -Milliseconds $remaining }
}

# During startup /configs can briefly report TUN off while the adapter is still up.
# Never make a single transient reading the rollback target.
function Get-StableManagedCoreBaseline($paths) {
    $previous = $null
    $count = 0
    $sampleTimer = [Diagnostics.Stopwatch]::new()
    for ($i = 0; $i -lt 6; $i++) {
        if ($i) { Wait-ManagedCoreSample $sampleTimer.ElapsedMilliseconds 400 }
        $sampleTimer.Restart()
        $sample = Get-ManagedCoreBaseline $paths
        $id = $sample.Identity
        $key = '{0}:{1}:{2}:{3}:{4}' -f $id.Id,$id.Started,$id.Hash,$sample.Mode,$sample.Tun
        if ($previous -cne $key) { $count = 0 }
        $previous = $key
        if ($sample.Tun -ne (Test-TunReady)) { $count = 0; continue }
        if ((++$count) -ge 3) { return $sample }
    }
    throw (T '核心、模式或 TUN 尚未稳定，未执行切换。请稍后重试。' 'Core, mode or TUN is not stable. No switch was made. Try again shortly.')
}

# Verge publishes its runtime YAML before starting the session core.
# This is only a timing hint. Never use the file contents as a trust decision.
function Get-ManagedRuntimeStamp {
    $file = Join-Path (Get-ClashAppDataDir) 'clash-verge.yaml'
    return (Get-Item -LiteralPath $file -Force -ErrorAction Stop).LastWriteTimeUtc.Ticks
}

function Wait-ManagedCoreReady($paths, [string]$hash, [string]$mode, [bool]$tun, [bool]$managed, [switch]$ModeSwitch) {
    $total = [Diagnostics.Stopwatch]::StartNew()
    $sampleTimer = [Diagnostics.Stopwatch]::new()
    $observed = $null
    $healthy = 0
    do {
        # Look for the new GUI and runtime promptly. Keep all three healthy
        # observations spaced at least 700 ms apart, as for a full upgrade.
        if ($sampleTimer.IsRunning) {
            $interval = if ($ModeSwitch -and !$healthy) { 120 } else { 700 }
            Wait-ManagedCoreSample $sampleTimer.ElapsedMilliseconds $interval
        }
        if ($total.ElapsedMilliseconds -ge 24000) { break }
        $sampleTimer.Restart()
        try {
            # A temporary service core can answer for several seconds, even after
            # the GUI opens. Avoid connecting until the new runtime is published.
            $gui = Get-ManagedVergeProcess $paths
            $guiStarted = $gui.StartTime.ToUniversalTime().Ticks
            $stamp = Get-ManagedRuntimeStamp
            if ($stamp -lt $guiStarted) { throw 'Waiting for Verge to publish the session configuration.' }
            $active = Get-ManagedCoreIdentity $paths
            if ($active.Started -lt $stamp -or $active.Hash -cne $hash) { throw 'Another core still answers the controller.' }
            $cfg = (Invoke-MihomoPipeRequest $active.Pipe '/configs' -ExpectedCoreHash $hash) | ConvertFrom-Json
            if ($cfg.mode -ine $mode -or $cfg.tun.enable -isnot [bool] -or $cfg.tun.enable -ne $tun) { throw 'Mode or TUN changed.' }
            if ($tun -and !(Test-TunReady)) { throw 'TUN is still starting.' }
            if ($managed) { $null = Get-ModeProtectionController }
            if ($gui.HasExited) { throw 'Clash Verge exited during startup.' }
            $key = '{0}:{1}:{2}:{3}:{4}' -f $gui.Id,$guiStarted,$stamp,$active.Id,$active.Started
            if ($key -ne $observed) { $observed = $key; $healthy = 0 }
            if ((++$healthy) -ge 3) {
                # A replacement with the same hash can race the last controller call.
                $owner = Get-ManagedCorePipeOwner $active.Pipe
                if ($owner.Id -ne $active.Id -or $owner.StartTime.ToUniversalTime().Ticks -ne $active.Started -or
                    $owner.Path -ine $paths.Live -or $owner.HasExited -or $gui.HasExited -or (Get-ManagedRuntimeStamp) -ne $stamp) {
                    throw 'The controller changed during the final check.'
                }
                return
            }
        } catch { $observed = $null; $healthy = 0 }
    } while ($total.ElapsedMilliseconds -lt 24000)
    throw 'Clash Verge did not return with the expected core, mode and TUN.'
}

# ServiceController.WaitForStatus sleeps in 250 ms steps. For mode changes
# read fresh SCM status promptly, with the same deadline and exact end state.
function Wait-VergeServiceStatus($control, [ValidateSet('Running','Stopped')][string]$wanted) {
    $timer = [Diagnostics.Stopwatch]::StartNew()
    do {
        $control.Refresh()
        if ($control.Status -eq $wanted) { return }
        Start-Sleep -Milliseconds 30
    } while ($timer.ElapsedMilliseconds -lt 10000)
    throw "Clash Verge service did not reach $wanted."
}

function Stop-ManagedVerge($paths, [switch]$ModeSwitch, $ExpectedOwner = $null) {
    $gui = @(Get-Process -Name 'clash-verge' -ErrorAction SilentlyContinue)
    foreach ($item in $gui) {
        if ($item.Path -ine $paths.Gui -or $item.SessionId -ne (Get-Process -Id $PID).SessionId) {
            throw 'An unrelated Clash Verge process is running.'
        }
    }
    $svc = Get-ManagedVergeService
    if (!$svc -or $svc.PathName.Trim('"') -ine $paths.ServiceImage -or
        !(Test-ProtectedExecutablePath $paths.ServiceImage -RequireTrustedAncestors)) { throw 'The Clash Verge service changed.' }
    if ($ExpectedOwner -and ($gui.Count -ne 1 -or $gui[0].Id -ne $ExpectedOwner.Gui.Id -or
        $gui[0].StartTime.ToUniversalTime().Ticks -ne $ExpectedOwner.GuiStarted -or $svc.ProcessId -ne $ExpectedOwner.Service.Id -or
        $ExpectedOwner.Service.HasExited -or $ExpectedOwner.Gui.HasExited)) { throw 'Clash Verge changed before recovery.' }
    foreach ($item in $gui) {
        Stop-Process -InputObject $item -ErrorAction Stop
        if (!$item.WaitForExit(5000)) { throw 'Clash Verge is still running.' }
    }
    $control = Get-Service -Name 'clash_verge_service'
    if ($control.Status -ne 'Stopped') {
        Stop-Service -InputObject $control -NoWait:$ModeSwitch -ErrorAction Stop
        if ($ModeSwitch) { Wait-VergeServiceStatus $control 'Stopped' }
        else { $control.WaitForStatus('Stopped',[timespan]::FromSeconds(10)) }
    }
    foreach ($item in @(Get-Process -Name 'verge-mihomo' -ErrorAction SilentlyContinue)) {
        if ($item.Path -ine $paths.Live) { throw 'An unrelated stable core is running.' }
        Stop-Process -InputObject $item -ErrorAction Stop
        if (!$item.WaitForExit(5000)) { throw 'The old stable core is still running.' }
    }
}

function Start-ManagedVerge($paths, [switch]$ModeSwitch) {
    if ($ModeSwitch) {
        $svc = Get-ManagedVergeService
        if ($svc.StartName -ine 'LocalSystem' -or $svc.PathName.Trim('"') -ine $paths.ServiceImage -or
            !(Test-ProtectedExecutablePath $paths.ServiceImage -RequireTrustedAncestors)) { throw 'The Clash Verge service changed.' }
    }
    $control = Get-Service -Name 'clash_verge_service'
    if ($ModeSwitch -and $control.Status -eq 'Stopped') {
        $control.Start()
        Wait-VergeServiceStatus $control 'Running'
    } elseif ($control.Status -ne 'Running') {
        Start-Service -InputObject $control -ErrorAction Stop
        $control.WaitForStatus('Running',[timespan]::FromSeconds(10))
    }
    $shell = New-Object -ComObject Shell.Application
    $desktop = $shell.Windows().FindWindowSW([ref]0, [ref]$null, 8, [ref]0, 1)
    $desktop.Document.Application.ShellExecute($paths.Gui, '', (Split-Path -Parent $paths.Gui), 'open', 1)
}

function Publish-ManagedVergeCore($paths, [string]$source, [string]$hash, [string]$expectedLiveHash) {
    if (!(Test-ProtectedExecutablePath $paths.Installer -RequireTrustedAncestors) -or
        !(Test-ProtectedExecutablePath $source -RequireTrustedAncestors) -or
        !(Test-ProtectedExecutablePath $paths.Live -RequireTrustedAncestors) -or
        (Get-FileHash -LiteralPath $source).Hash -cne $hash -or
        (Get-FileHash -LiteralPath $paths.Live).Hash -cne $expectedLiveHash) { throw 'Core files changed before publication.' }
    $args = '--install-core "{0}" --sha256 {1}' -f $source,$hash
    $proc = Start-Process -FilePath $paths.Installer -ArgumentList $args -WindowStyle Hidden -PassThru
    try {
        if (!$proc.WaitForExit(15000)) { $proc.Kill(); $proc.WaitForExit(); throw 'Clash Verge core installer timed out.' }
        if ($proc.ExitCode -ne 0 -or (Get-FileHash -LiteralPath $paths.Live).Hash -cne $hash) {
            throw 'Clash Verge did not publish the expected core.'
        }
    } finally { $proc.Dispose() }
}

function Assert-ManagedCoreSwitchIdle {
    $status = Invoke-ModeProtectionBroker status
    if ($status.Ok -isnot [bool] -or !$status.Ok -or $status.Mode -isnot [string] -or $status.Mode -ne 'off') {
        throw (T '请先确认全局、规则和常驻保护已关闭。现有保护保持不变。' 'Global, Rule and always-on protection must be off. Existing protection was kept.')
    }
    foreach ($key in 'Held','Resident','RuleBoundary','ProtectionReady','LegacySpecializedPolicy') {
        if ($status.$key -isnot [bool] -or $status.$key) {
            throw (T '无法确认防护已空闲，已取消核心切换。' 'Cannot confirm that protection is idle. Core switch cancelled.')
        }
    }
    if ([ClashKillSwitch]::IsActive() -or [ClashKillSwitch]::ResidentHasObjects() -or
        [ClashKillSwitch]::ModeInterlockHasObjects() -or [ClashKillSwitch]::RuleBoundaryHasObjects()) {
        throw (T '检测到现有防护规则，无法自动切换核心。现有保护保持不变。' 'Protection rules are present. Existing protection was kept.')
    }
}

function Assert-ManagedCoreSource($paths, $prior, $base, [string]$vendor) {
    # A reviewed in-place update is valid only for this exact predecessor and vendor.
    # It can never replace the saved vendor backup or select a different downloaded core.
    $predecessor = ($base.Version -ceq '2.6.0' -and
        $vendor -ceq 'AB30F18DBE4DAA7923CE119287E6493C190A63EB18CA12ECBC00AB2549AE7A89' -and
        $base.Identity.Hash -ceq '69F200DF78D392510C15ACB1AF9BE249DC7473EE51811768E7D2D9379B8917E6' -and
        (!$prior -or ($prior.Phase -ceq 'Enabled' -and $prior.Verge -ceq $base.Version -and
            $prior.Original -ceq $vendor -and $prior.Managed -ceq $base.Identity.Hash)))
    if (!$predecessor -and $prior -and $base.Identity.Hash -cne $vendor -and $base.Identity.Hash -ceq $prior.Managed) {
        $bundled = Get-InstalledModeProtectionCore -Bundled
        $predecessor = Test-BundledCoreMigration $prior $base.Version $vendor $bundled.Hash
    }
    if (($prior -and $prior.Phase -eq 'Pending') -or ($base.Identity.Hash -cne $vendor -and !$predecessor)) {
        throw (T '当前核心并非可核验的原版，或上次切换尚未恢复。请检查防护选项。' 'Check Protection Options. The current core is not verified stock or recovery is pending.')
    }
    if ($prior -and $prior.Phase -eq 'Enabled' -and [version]$base.Version -lt [version]$prior.Verge) {
        throw (T '检测到客户端版本回退，未自动覆盖核心。' 'Clash Verge was downgraded. The core was not overwritten.')
    }
}

# Read-only preflight. The actual switch repeats these checks under the core mutex.
function Get-RuleCorePlan([switch]$InspectOnly) {
    $paths = Get-ManagedCorePaths
    $prior = Get-ManagedCoreRecord $paths
    if ($prior -and $prior.Phase -eq 'Pending') {
        throw (T '请先在「防护选项」恢复原核心。' 'Recover the original core in Protection Options first.')
    }
    $controller = try { Get-ModeProtectionController } catch { $null }
    if ($controller) {
        if (!(Test-ManagedCorePair $paths $prior $controller.Hash)) { throw (T '客户端或原核心已变化，请检查配套核心。' 'Client or original core changed. Check the managed core.') }
        return 'Ready'
    }
    $null = Get-InstalledModeProtectionCore -Bundled
    if (Test-ModeCoreOffline) { return 'Offline' }
    Assert-ManagedCoreSwitchIdle
    $base = Get-ManagedCoreBaseline $paths
    $vendor = (Get-FileHash -LiteralPath $paths.Original).Hash
    Assert-ManagedCoreSource $paths $prior $base $vendor
    if ($InspectOnly) { return $vendor }
    # Fetch and verify before activating the network hold. Recheck offline under the mutex.
    $null = Resolve-ManagedCorePackage $paths $base $vendor
    return $vendor
}

function Invoke-ManagedCoreChange([bool]$enable, [string]$ExpectedOriginal = '', [switch]$Maintenance) {
    $paths = Get-ManagedCorePaths
    $lock = [Threading.Mutex]::new($false,'Global\MihomoKillSwitch.ManagedCore')
    $held = $false
    $barrier = $null
    try {
        try { $held = $lock.WaitOne(0) } catch [Threading.AbandonedMutexException] { $held = $true }
        if (!$held) { throw 'Another core switch is in progress.' }
        Assert-ManagedCoreSwitchIdle
        $prior = Get-ManagedCoreRecord $paths
        $approved = $null
        if ($enable) {
            try { $approved = Get-ManagedCoreUpdateTarget $prior }
            catch { $approved = Get-InstalledModeProtectionCore -Bundled }
        }
        try {
            $base = if (!$enable -and $prior.Phase -eq 'Pending') { Get-ManagedCoreBaseline $paths }
                else { Get-StableManagedCoreBaseline $paths }
        }
        catch {
            if ($enable -or !$prior -or $prior.Phase -ne 'Pending') { throw }
            foreach ($path in @($paths.Gui,$paths.Installer,$paths.ServiceImage,$paths.Live,$paths.Original)) {
                if (!(Test-ProtectedExecutablePath $path -RequireTrustedAncestors)) { throw 'The recovery paths could not be verified.' }
            }
            $base = @{
                Version = (Get-Item -LiteralPath $paths.Gui).VersionInfo.ProductVersion
                Identity = @{Hash=(Get-FileHash -LiteralPath $paths.Live).Hash}
                Mode = $prior.Mode
                Tun = $prior.Tun
            }
        }
        $live = $base.Identity.Hash
        if ($enable -and $live -eq $approved.Hash -and (Test-ManagedCorePair $paths $prior $live)) {
            $null = Get-ModeProtectionController
            return @{ Outcome='Enabled'; Hold=$null }
        }
        $vendor = (Get-FileHash -LiteralPath $paths.Original).Hash
        if ($enable) {
            Assert-ManagedCoreSource $paths $prior $base $vendor
            if ($ExpectedOriginal -and $ExpectedOriginal -cne $vendor) {
                throw (T '确认后原核心已更换，请重新选择规则保护。' 'The original core changed after confirmation. Select Rule again.')
            }
            if ($Maintenance -and !(Test-CoreMaintenanceGrant $prior $base.Version $vendor $prior.Managed (Get-KillSwitchSettings))) {
                throw (T '跨版本适配尚未授权。请在防护选项确认自动维护。' 'Review automatic core updates in Protection Options.')
            }
            $approved = Resolve-ManagedCorePackage $paths $base $vendor -CacheOnly:([bool]$ExpectedOriginal)
            if ($Maintenance -and !(Test-CoreMaintenanceGrant $prior $base.Version $vendor $approved.Hash (Get-KillSwitchSettings))) {
                throw 'Core maintenance permission changed.'
            }
            $record = [pscustomobject]@{ Schema=1; Original=$vendor; Managed=$approved.Hash.ToUpperInvariant(); Verge=$base.Version; Mode=$base.Mode; Tun=$base.Tun; Phase='Pending' }
        } else {
            # A crash after saving Pending may leave the exact predecessor on disk.
            # Accept it only for restoration of the verified vendor backup.
            if (!$prior -or $prior.Verge -ne $base.Version -or $vendor -cne $prior.Original -or
                ($live -cnotin @($prior.Managed,$prior.Original) -and !($prior.Phase -ceq 'Pending' -and
                    (Test-InterlockUpgradePair $base.Version $vendor $live $prior.Managed))) -or
                ($live -eq $prior.Original -and $prior.Phase -ne 'Pending')) {
                throw 'No matching original core to restore. A core replaced by an update will not be overwritten.'
            }
            $record = $prior
            $record.Phase = 'Pending'
            $record.Mode = $base.Mode
            $record.Tun = $base.Tun
        }
        New-ManagedCoreBackupDirectory $paths.Store
        $backupDir = Join-Path $paths.Store $record.Original
        New-ManagedCoreBackupDirectory $backupDir
        $backup = Join-Path $backupDir 'verge-mihomo.exe'
        if (!(Test-Path -LiteralPath $backup)) {
            [IO.File]::Copy($paths.Original,$backup,$false)
            Set-ManagedCoreBackupOwner $backup
        }
        if (!(Test-ProtectedExecutablePath $backup -RequireTrustedAncestors) -or (Get-FileHash -LiteralPath $backup).Hash -cne $record.Original) {
            throw 'The original stable core backup could not be verified.'
        }
        $barrier = [ClashKillSwitch]::HoldForModeTransition($false)
        $checkBarrier = {
            if (!$barrier.IsActivationHoldVerified()) { throw 'Could not verify the temporary network block.' }
        }
        # Core shutdown and health checks can outlive the dynamic WFP session.
        # Renew only for recovery. A lost hold must never authorize publication.
        $repairBarrier = {
            $verified = try { $barrier.IsActivationHoldVerified() } catch { $false }
            if (!$verified) {
                $fresh = [ClashKillSwitch]::HoldForModeTransition($false)
                try {
                    if (!$fresh.IsActivationHoldVerified()) { throw 'Could not renew the temporary network block.' }
                } catch { $fresh.Dispose(); throw }
                $oldBarrier = $barrier
                $barrier = $fresh
                $oldBarrier.Dispose()
            }
        }
        & $checkBarrier
        Assert-ManagedCoreSwitchIdle
        if ((Get-Item -LiteralPath $paths.Gui).VersionInfo.ProductVersion -cne $base.Version -or
            (Get-FileHash -LiteralPath $paths.Original).Hash -cne $vendor -or (Get-FileHash -LiteralPath $paths.Live).Hash -cne $live) {
            throw 'Clash Verge changed during preparation.'
        }
        if ($enable) {
            if ($Maintenance -and !(Test-CoreMaintenanceGrant $prior $base.Version $vendor $approved.Hash (Get-KillSwitchSettings))) {
                throw 'Core maintenance permission changed before handoff.'
            }
            $latest = Get-ManagedCoreBaseline $paths
            if ($latest.Identity.Id -ne $base.Identity.Id -or $latest.Identity.Started -ne $base.Identity.Started -or
                $latest.Identity.Hash -cne $live -or $latest.Mode -ne $base.Mode -or $latest.Tun -ne $base.Tun) {
                throw 'The running core or its configuration changed during preparation.'
            }
        }
        Save-ManagedCoreRecord $paths $record
        try {
            & $checkBarrier
            if ($enable) { Select-ManagedCoreApproval $paths $approved }
            & $checkBarrier
            Stop-ManagedVerge $paths
            $source = if ($enable) {$approved.Path} else {$backup}
            $wanted = if ($enable) {$record.Managed} else {$record.Original}
            if ((Get-FileHash -LiteralPath $paths.Original).Hash -cne $record.Original -or
                (Get-Item -LiteralPath $paths.Gui).VersionInfo.ProductVersion -cne $record.Verge) { throw 'Clash Verge changed during publication.' }
            & $checkBarrier
            if ($wanted -cne $live) { Publish-ManagedVergeCore $paths $source $wanted $live }
            & $checkBarrier
            Start-ManagedVerge $paths
            Wait-ManagedCoreReady $paths $wanted $base.Mode $base.Tun $enable
            & $checkBarrier
            if (!$enable) { Reset-ManagedCoreApproval $paths }
            $record.Phase = if ($enable) {'Enabled'} else {'Restored'}
            Save-ManagedCoreRecord $paths $record
            & $checkBarrier
            return @{ Outcome=$record.Phase; Hold=$null }
        } catch {
            $reason = $_.Exception.Message
            try {
                . $repairBarrier
                Stop-ManagedVerge $paths
                $actual = (Get-FileHash -LiteralPath $paths.Live).Hash
                if ((Get-Item -LiteralPath $paths.Gui).VersionInfo.ProductVersion -cne $record.Verge -or
                    (Get-FileHash -LiteralPath $paths.Original).Hash -cne $record.Original) {
                    throw 'Clash Verge was updated during the operation.'
                }
                if ($actual -cne $record.Original) {
                    if ($actual -cne $record.Managed -and $actual -cne $live) { throw 'The approved core was replaced by another operation.' }
                    & $checkBarrier
                    Publish-ManagedVergeCore $paths $backup $record.Original $actual
                }
                & $checkBarrier
                Start-ManagedVerge $paths
                Wait-ManagedCoreReady $paths $record.Original $base.Mode $base.Tun $false
                & $checkBarrier
                Reset-ManagedCoreApproval $paths
                $record.Phase = 'Restored'
                Save-ManagedCoreRecord $paths $record
                & $checkBarrier
                return @{ Outcome='RolledBack'; Hold=$null; Reason=$reason }
            } catch {
                $recoveryReason = $_.Exception.Message
                try { . $repairBarrier } catch { $recoveryReason += ' ' + $_.Exception.Message }
                $failure = @{ Outcome='RecoveryPending'; Hold=$barrier; Reason=$reason; RecoveryReason=$recoveryReason }
                $barrier = $null
                return $failure
            }
        }
    } finally {
        if ($barrier) { $barrier.Dispose() }
        if ($held) { $lock.ReleaseMutex() }
        $lock.Dispose()
    }
}
