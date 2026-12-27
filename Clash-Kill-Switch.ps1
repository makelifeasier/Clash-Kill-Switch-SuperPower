[CmdletBinding()]
param(
    [string]$TunAlias = 'Meta',
    [string]$ClashExe = "$env:ProgramFiles\Clash Verge\verge-mihomo.exe",
    [string]$CageExe = '',
    [string]$MihomoConfig,
    [switch]$Validate,
    [switch]$Diagnose,
    [switch]$Status,
    [switch]$Tray,
    [switch]$CheckInstallation,
    [switch]$AutoEnable,
    [switch]$Probe,
    [switch]$AuditSublayers,
    [switch]$AppStatus,
    [switch]$AppEmergencyRemove,
    [Nullable[bool]]$PinUpstream = $null,
    [Nullable[bool]]$PacketFallback = $null,
    [Nullable[bool]]$BlockPhysicalIpv6 = $null,
    [Nullable[bool]]$AllowLan = $null,
    [switch]$AllowLanDns53,
    [string[]]$ExtraAllowedIp = @(),
    [switch]$Json
)

$ErrorActionPreference = 'Stop'
if ($Diagnose -and @($PSBoundParameters.Keys | Where-Object { $_ -notin 'Diagnose','Json' }).Count) {
    throw 'Use -Diagnose alone or with -Json.'
}
if ($CheckInstallation -and (!$Tray -or $PSBoundParameters.Count -ne 2)) {
    throw 'Use -CheckInstallation only with -Tray.'
}
$localClientFile = Join-Path $PSScriptRoot 'client.local.json'
if (!$Diagnose -and (Test-Path -LiteralPath $localClientFile -PathType Leaf)) {
    $localClient = Get-Content -LiteralPath $localClientFile -Raw -Encoding UTF8 | ConvertFrom-Json
    foreach ($key in @('MihomoConfig', 'TunAlias', 'ClashExe', 'CageExe')) {
        $entry = $localClient.PSObject.Properties[$key]
        if ($entry -and !$PSBoundParameters.ContainsKey($key)) {
            if ($entry.Value -isnot [string]) { throw "client.local.json: $key must be a string." }
            Set-Variable -Name $key -Value $entry.Value
            $PSBoundParameters[$key] = $entry.Value
        }
    }
}
$script:ExplicitClashExe = $PSBoundParameters.ContainsKey('ClashExe')
$script:ExplicitCageExe = $PSBoundParameters.ContainsKey('CageExe')
if ($MihomoConfig) {
    if (!$script:ExplicitClashExe -or [string]::IsNullOrWhiteSpace($ClashExe)) {
        throw 'MihomoConfig requires ClashExe pointing to the running Mihomo core.'
    }
    $configFile = Get-Item -LiteralPath $MihomoConfig
    if ($configFile.PSIsContainer) { throw 'MihomoConfig must point to the active YAML file.' }
    $MihomoConfig = $configFile.FullName
}
$script:SettingsPath = Join-Path $PSScriptRoot 'settings.json'

$identity = [Security.Principal.WindowsIdentity]::GetCurrent()
$principal = [Security.Principal.WindowsPrincipal]::new($identity)
if (!$Diagnose -and !$principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    throw 'Run this script in an administrator PowerShell.'
}

# TrayEntry can supply the already verified, compiled implementation.
# Standalone and portable invocations keep their original source build.
if (!$Diagnose -and (!$Tray -or !$verifiedTrayAssembly -or [ClashKillSwitch].Assembly -ne $verifiedTrayAssembly)) {
    Add-Type -Path (Join-Path $PSScriptRoot 'KillSwitch.cs')
}

if ($Status) {
    if ([ClashKillSwitch]::IsActive()) { 'ACTIVE' } else { 'OFF' }
    return
}

if ($AuditSublayers) {
    $items = [ClashKillSwitch]::AuditHighWeightSublayers([ClashKillSwitch]::SwitchSublayerWeight)
    if ($Json) { $items | ConvertTo-Json -Depth 4 } else { $items | Format-Table Name, Weight, IsKnownGuard, HardPermitCount, SoftPermitCount, BlockCount -AutoSize }
    return
}

# Application Protection is served by MihomoAppGuard.exe, the only writer of application rules.
# -Status above stays the legacy Global Protection check; these switches report or recover application mode.
$script:AppGuardExe = Join-Path $PSScriptRoot 'MihomoAppGuard.exe'
if ($AppStatus -or $AppEmergencyRemove) {
    if (!(Test-Path -LiteralPath $script:AppGuardExe -PathType Leaf)) { throw 'MihomoAppGuard.exe is not installed next to this script.' }
    $verb = if ($AppEmergencyRemove) { '--emergency-remove' } else { '--status' }
    & $script:AppGuardExe $verb
    exit $LASTEXITCODE
}

function Enter-NamedMutex([string]$Name, [string]$BusyMessage) {
    $namedMutex = [Threading.Mutex]::new($false, $Name)
    $owned = $false
    try {
        try { $owned = $namedMutex.WaitOne(0) }
        catch [Threading.AbandonedMutexException] { $owned = $true }
        if (!$owned) { throw $BusyMessage }
        return $namedMutex
    } catch {
        $namedMutex.Dispose()
        throw
    }
}

function Exit-NamedMutex([Threading.Mutex]$NamedMutex) {
    if ($null -eq $NamedMutex) { return }
    try { $NamedMutex.ReleaseMutex() } finally { $NamedMutex.Dispose() }
}

function Get-DefaultKillSwitchSettings {
    [ordered]@{
        AutoMaintainCore  = $false
        AllowCoreUpdates  = $false
        PinUpstreamIps    = $true
        PacketLayerLock   = $true
        BlockPhysicalIpv6 = $true
        AllowLan          = $false
        BlockLanDns53     = $true
        ExtraAllowedIps   = @()
    }
}

function Get-KillSwitchSettings {
    $defaults = Get-DefaultKillSwitchSettings
    if (![string]::IsNullOrWhiteSpace($script:SettingsPath) -and (Test-Path -LiteralPath $script:SettingsPath)) {
        try {
            $raw = Get-Content -LiteralPath $script:SettingsPath -Raw -Encoding UTF8
            if (![string]::IsNullOrWhiteSpace($raw)) {
                $parsed = $raw | ConvertFrom-Json
                foreach ($key in @('PinUpstreamIps', 'PacketLayerLock', 'AllowLan', 'AutoMaintainCore', 'AllowCoreUpdates')) {
                    if ($parsed.$key -is [bool]) { $defaults[$key] = $parsed.$key }
                }
                if ($null -ne $parsed.ExtraAllowedIps) {
                    $defaults.ExtraAllowedIps = @($parsed.ExtraAllowedIps | ForEach-Object { "$_".Trim() } | Where-Object { $_ })
                }
            }
        } catch {
            # Ignore corrupt user preferences and fall back cleanly to strongest defaults.
        }
    }
    return $defaults
}

function Save-KillSwitchSettings([hashtable]$Settings) {
    if ([string]::IsNullOrWhiteSpace($script:SettingsPath)) { return }
    # Never persist dynamically resolved public proxy IPs here; only booleans and explicit user entries.
    $payload = [ordered]@{
        AutoMaintainCore  = ($Settings.AutoMaintainCore -is [bool] -and $Settings.AutoMaintainCore)
        AllowCoreUpdates  = ($Settings.AutoMaintainCore -is [bool] -and $Settings.AutoMaintainCore -and $Settings.AllowCoreUpdates -is [bool] -and $Settings.AllowCoreUpdates)
        PinUpstreamIps    = [bool]$Settings.PinUpstreamIps
        PacketLayerLock   = ([bool]$Settings.PacketLayerLock -and [bool]$Settings.PinUpstreamIps)
        BlockPhysicalIpv6 = $true
        AllowLan          = [bool]$Settings.AllowLan
        BlockLanDns53     = $true
        ExtraAllowedIps   = @($Settings.ExtraAllowedIps | ForEach-Object { "$_".Trim() } | Where-Object { $_ } | Select-Object -Unique)
    }
    $json = $payload | ConvertTo-Json -Depth 3
    $path = $script:SettingsPath
    if ([IO.File]::Exists($path) -and [IO.File]::ReadAllText($path).Trim() -ceq $json.Trim()) { return }
    $tempPath = Join-Path (Split-Path -Parent $path) ('.settings-' + [guid]::NewGuid().ToString('N') + '.tmp')
    try {
        [IO.File]::WriteAllText($tempPath, $json, [Text.UTF8Encoding]::new($false))
        if (![IO.File]::Exists($path)) {
            try { [IO.File]::Move($tempPath, $path); return }
            catch [IO.IOException] { if (![IO.File]::Exists($path)) { throw } }
        }
        [IO.File]::Replace($tempPath, $path, [NullString]::Value)
    } finally {
        [IO.File]::Delete($tempPath)
    }
}

function Resolve-EffectiveSettings {
    $s = Get-KillSwitchSettings
    if ($null -ne $PinUpstream) { $s.PinUpstreamIps = [bool]$PinUpstream }
    if ($null -ne $PacketFallback) { $s.PacketLayerLock = [bool]$PacketFallback }
    if ($BlockPhysicalIpv6 -eq $false -or $AllowLanDns53) {
        throw 'Physical IPv6 and LAN DNS port 53 restrictions are required during Global protection.'
    }
    if ($null -ne $AllowLan) { $s.AllowLan = [bool]$AllowLan }
    if ($ExtraAllowedIp -and $ExtraAllowedIp.Count -gt 0) {
        $s.ExtraAllowedIps = @(@($s.ExtraAllowedIps) + @($ExtraAllowedIp) | Where-Object { ![string]::IsNullOrWhiteSpace($_) } | Select-Object -Unique)
    }
    if (!$s.PinUpstreamIps) { $s.PacketLayerLock = $false }
    return $s
}

function Test-ProtectedExecutablePath([string]$Path, [switch]$RequireTrustedAncestors) {
    if ([string]::IsNullOrWhiteSpace($Path) -or !(Test-Path -LiteralPath $Path)) { return $false }
    $allowedSids = @('S-1-5-18', 'S-1-5-32-544', 'S-1-5-80-956008885-3418522649-1831038044-1853292631-2271478464')
    $leafWriteMask = [System.Security.AccessControl.FileSystemRights]::WriteData -bor
                     [System.Security.AccessControl.FileSystemRights]::AppendData -bor
                     [System.Security.AccessControl.FileSystemRights]::WriteAttributes -bor
                     [System.Security.AccessControl.FileSystemRights]::WriteExtendedAttributes -bor
                     [System.Security.AccessControl.FileSystemRights]::Delete -bor
                     [System.Security.AccessControl.FileSystemRights]::DeleteSubdirectoriesAndFiles -bor
                     [System.Security.AccessControl.FileSystemRights]::TakeOwnership -bor
                     [System.Security.AccessControl.FileSystemRights]::ChangePermissions
    $ancestorDangerMask = [System.Security.AccessControl.FileSystemRights]::Delete -bor
                          [System.Security.AccessControl.FileSystemRights]::DeleteSubdirectoriesAndFiles -bor
                          [System.Security.AccessControl.FileSystemRights]::TakeOwnership -bor
                          [System.Security.AccessControl.FileSystemRights]::ChangePermissions -bor
                          [System.Security.AccessControl.FileSystemRights]::WriteAttributes -bor
                          [System.Security.AccessControl.FileSystemRights]::WriteExtendedAttributes
    $cur = Get-Item -LiteralPath $Path -Force
    $depth = 0
    while ($null -ne $cur) {
        if (($cur.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { return $false }
        $acl = $cur.GetAccessControl()
        $isLeafOrParent = $depth -lt 2
        if ($isLeafOrParent -or $RequireTrustedAncestors) {
            $owner = $acl.GetOwner([Security.Principal.SecurityIdentifier])
            if (!$owner -or $allowedSids -notcontains $owner.Value) { return $false }
        }
        $mask = if ($isLeafOrParent) { $leafWriteMask } else { $ancestorDangerMask }
        foreach ($ace in $acl.GetAccessRules($true, $true, [Security.Principal.SecurityIdentifier])) {
            if ($ace.AccessControlType -ne [System.Security.AccessControl.AccessControlType]::Allow) { continue }
            if (($ace.PropagationFlags -band [System.Security.AccessControl.PropagationFlags]::InheritOnly) -ne 0) { continue }
            if (([int64]$ace.FileSystemRights -band [int64]$mask) -eq 0) { continue }
            if ($allowedSids -notcontains $ace.IdentityReference.Value) { return $false }
        }
        $depth++
        $cur = if ($cur.PSIsContainer) { $cur.Parent } else { $cur.Directory }
    }
    return $true
}

function Get-ClashAppDataDir {
    $clientDefs = @(
        @{ Name = 'Verge'; Dir = (Join-Path $env:APPDATA 'io.github.clash-verge-rev.clash-verge-rev'); PipePat = 'verge-mihomo'; Cfg = 'clash-verge.yaml' },
        @{ Name = 'VergeLegacy'; Dir = (Join-Path $env:APPDATA 'clash-verge'); PipePat = 'verge-mihomo'; Cfg = 'clash-verge.yaml' },
        @{ Name = 'MihomoParty'; Dir = (Join-Path $env:APPDATA 'mihomo-party'); PipePat = 'mihomo-party'; Cfg = 'config.yaml' },
        @{ Name = 'FlClash'; Dir = (Join-Path $env:APPDATA 'FlClash'); PipePat = 'flclash'; Cfg = 'config.yaml' },
        @{ Name = 'Nyanpasu'; Dir = (Join-Path $env:APPDATA 'clash-nyanpasu'); PipePat = 'clash-nyanpasu|nyanpasu'; Cfg = 'config.yaml' }
    )
    $present = @($clientDefs | Where-Object { Test-Path -LiteralPath $_.Dir })
    if ($present.Count -eq 0) { return $null }
    if ($present.Count -eq 1) { return $present[0].Dir }
    $pipes = @([System.IO.Directory]::GetFiles('\\.\pipe\') -replace '^\\\\\.\\pipe\\', '')
    $active = @($present | Where-Object { ($pipes -match $_.PipePat).Count -gt 0 })
    if ($active.Count -eq 1) { return $active[0].Dir }
    if ($active.Count -gt 1) { throw 'Multiple active Mihomo clients detected. Specify -MihomoConfig and -ClashExe explicitly.' }
    return $present[0].Dir
}

# Verge replaces its generated YAML atomically during startup. Do not keep a
# non-delete-sharing handle open while it is publishing the new configuration.
function Read-MihomoConfigHeader([string]$path) {
    $stream = $reader = $null
    try {
        $stream = [IO.File]::Open($path, 'Open', 'Read', ([IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete))
        $reader = [IO.StreamReader]::new($stream, [Text.Encoding]::UTF8, $true)
        for ($i = 0; $i -lt 40; $i++) {
            $line = $reader.ReadLine()
            if ($null -eq $line) { break }
            $line
        }
    } catch [IO.IOException] {
        # A concurrent replacement may remove this generation. Fall back to the live pipes.
    } catch [UnauthorizedAccessException] {
        # Do not change the client's file permissions.
    } finally {
        if ($reader) { $reader.Dispose() } elseif ($stream) { $stream.Dispose() }
    }
}

function Resolve-MihomoPipeName([string]$appDir = (Get-ClashAppDataDir)) {
    $pipeFilter = if ($appDir -match 'mihomo-party') { 'mihomo-party|mihomo' }
        elseif ($appDir -match 'FlClash') { 'flclash|mihomo' }
        elseif ($appDir -match 'clash-nyanpasu') { 'clash-nyanpasu|nyanpasu|mihomo' }
        else { 'verge-mihomo' }
    # Filter the fresh enumeration in bulk. Keep the array even with a single match.
    $names = @([System.IO.Directory]::GetFiles('\\.\pipe\') -replace '^\\\\\.\\pipe\\', '')
    $pipes = @(($names -match $pipeFilter) -match '^[a-zA-Z0-9_.-]+$')
    if ($pipes.Count -eq 1) { return $pipes[0] }
    if ($appDir) {
        foreach ($cfgName in @('clash-verge.yaml', 'config.yaml', 'mihomo.yaml')) {
            $yamlPath = Join-Path $appDir $cfgName
            if (Test-Path -LiteralPath $yamlPath) {
                foreach ($line in (Read-MihomoConfigHeader $yamlPath)) {
                    if ($line -match '^\s*external-controller-pipe:\s*[''"]?(?:\\\\\.\\pipe\\)?([^\s''"]+)[''"]?\s*$') {
                        $configured = $Matches[1]
                        if ($pipes.Count -eq 0 -or ($pipes -contains $configured)) { return $configured }
                        # Verge writes a sidecar pipe to YAML even when its service runs a production pipe.
                        if ($configured -match '^verge-mihomo-sidecar-(?:release|debug)-([a-z0-9]+)$') {
                            $productionName = 'verge-mihomo-production-' + $Matches[1]
                            if ($pipes -contains $productionName) { return $productionName }
                        }
                    }
                }
            }
        }
    }
    $production = @($pipes | Where-Object { $_ -like 'verge-mihomo-production-*' })
    if ($production.Count -eq 1) { return $production[0] }
    if ($pipes.Count -gt 1) { throw 'Multiple Mihomo controllers found. Specify the active MihomoConfig and ClashExe.' }
    return $null
}

function Get-MihomoClientContext {
    if (!$MihomoConfig) {
        $directory = Get-ClashAppDataDir
        if (!$directory) { throw 'Verge configuration not found. Set MihomoConfig and ClashExe for portable installs or other clients.' }
        return @{
            Directory = $directory
            Config = Join-Path $directory 'clash-verge.yaml'
            Pipe = Resolve-MihomoPipeName $directory
        }
    }

    $client = @{ Directory = Split-Path -Parent $MihomoConfig; Config = $MihomoConfig }
    $values = @{}
    foreach ($line in (Get-Content -LiteralPath $MihomoConfig -Encoding UTF8)) {
        if ($line -match '^(external-controller(?:-pipe)?|secret):\s*(.*)$') {
            $values[$Matches[1]] = Unquote-YamlScalar $Matches[2]
        }
    }
    if ($values.'external-controller-pipe') {
        $pipeName = $values.'external-controller-pipe' -replace '^\\\\\.\\pipe\\', ''
        if ($pipeName -notmatch '^[A-Za-z0-9_.-]+$') { throw 'Invalid local Mihomo named pipe.' }
        $client.Pipe = $pipeName
        return $client
    }

    $address = $values.'external-controller'
    if ($address -notmatch '^(127\.0\.0\.1|\[::1\]):(\d{1,5})$' -or [int]$Matches[2] -lt 1 -or [int]$Matches[2] -gt 65535) {
        throw 'Configure a local Mihomo controller at 127.0.0.1:PORT or [::1]:PORT, or specify a local named pipe.'
    }
    $ip = $Matches[1].Trim('[', ']')
    $port = [int]$Matches[2]
    $corePath = (Get-Item -LiteralPath $ClashExe).FullName
    $listeners = @(Get-NetTCPConnection -LocalAddress $ip -LocalPort $port -State Listen -ErrorAction SilentlyContinue)
    $owners = @($listeners | Select-Object -ExpandProperty OwningProcess -Unique)
    if ($owners.Count -ne 1 -or (Get-Process -Id $owners[0] -ErrorAction SilentlyContinue).Path -ine $corePath) {
        throw 'The local controller is not owned by the configured Mihomo executable.'
    }
    $client.Http = "http://$address"
    $client.Secret = $values.secret
    return $client
}

function Find-BytePattern([byte[]]$Buffer, [int]$Start, [byte[]]$Pattern) {
    $limit = $Buffer.Length - $Pattern.Length
    for ($i = $Start; $i -le $limit; $i++) {
        $match = $true
        for ($j = 0; $j -lt $Pattern.Length; $j++) {
            if ($Buffer[$i + $j] -ne $Pattern[$j]) { $match = $false; break }
        }
        if ($match) { return $i }
    }
    return -1
}

function ConvertFrom-HttpResponseBytes([byte[]]$Bytes, [int]$ExpectedStatus = 200, [switch]$RequireResponse) {
    if ($null -eq $Bytes -or $Bytes.Length -eq 0) {
        if ($RequireResponse) { throw 'The approved Mihomo controller returned no HTTP response.' }
        return ''
    }
    $crlf2 = [byte[]]@(13, 10, 13, 10)
    $crlf = [byte[]]@(13, 10)
    $sepIdx = Find-BytePattern $Bytes 0 $crlf2
    if ($sepIdx -lt 0) {
        if ($RequireResponse) { throw 'The approved Mihomo controller returned incomplete HTTP headers.' }
        return ''
    }
    $headerText = [System.Text.Encoding]::ASCII.GetString($Bytes, 0, $sepIdx)
    if ($headerText -notmatch ("^HTTP/1\.[01] {0}\b" -f $ExpectedStatus)) { throw "Mihomo controller did not return HTTP $ExpectedStatus." }
    $bodyStart = $sepIdx + 4
    if ($headerText -notmatch '(?im)^Transfer-Encoding:\s*chunked\b') {
        return [System.Text.Encoding]::UTF8.GetString($Bytes, $bodyStart, $Bytes.Length - $bodyStart)
    }
    $outMs = [System.IO.MemoryStream]::new()
    try {
        $pos = $bodyStart
        while ($pos -lt $Bytes.Length) {
            $lineEnd = Find-BytePattern $Bytes $pos $crlf
            if ($lineEnd -lt 0) { break }
            $hexLen = ([System.Text.Encoding]::ASCII.GetString($Bytes, $pos, $lineEnd - $pos).Split(';')[0]).Trim()
            if ([string]::IsNullOrEmpty($hexLen)) { break }
            $chunkLen = [Convert]::ToInt32($hexLen, 16)
            $pos = $lineEnd + 2
            if ($chunkLen -le 0) { break }
            $available = [Math]::Min($chunkLen, $Bytes.Length - $pos)
            if ($available -gt 0) { $outMs.Write($Bytes, $pos, $available) }
            $pos += $chunkLen + 2
        }
        return [System.Text.Encoding]::UTF8.GetString($outMs.ToArray())
    } finally {
        $outMs.Dispose()
    }
}

# The switching worker holds the original read handle without write/delete
# sharing. Still reopen on every check, including every authenticated request.
function Get-CoreImageHash([string]$path) {
    $stream = [IO.FileStream]::new($path, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::Read, 65536)
    try {
        $reads = $ExecutionContext.SessionState.PSVariable.GetValue('switchImageReads')
        $scoped = $null -ne $reads -and $path -cmatch '\A[A-Za-z]:\\[^:]+\.exe\z'
        if ($scoped -and $reads.ContainsKey($path)) {
            $held = $reads[$path]
            if ([ClashKillSwitch]::SameCoreImage($held.Stream, $stream)) { return $held.Hash }
        }
        $hash = (Get-FileHash -InputStream $stream -Algorithm SHA256 -ErrorAction Stop).Hash
        if ($scoped -and !$reads.ContainsKey($path)) {
            $reads.Add($path, @{ Stream=$stream; Hash=$hash })
            $stream = $null
        }
        return $hash
    } finally { if ($stream) { $stream.Dispose() } }
}

function Invoke-MihomoPipeRequest(
    [string]$PipeName,
    [string]$ApiPath,
    [ValidateSet('GET', 'PATCH', 'PUT', 'POST', 'DELETE')][string]$Method = 'GET',
    [string]$Body = '',
    [string]$ExpectedCoreHash = ''
) {
    # Disconnect only through the authenticated, local core used for this handoff.
    if ($Method -eq 'DELETE' -or $ApiPath -eq '/connections') {
        if (![string]::Equals($ApiPath, '/connections', [StringComparison]::Ordinal) -or
            $Method -cnotin 'GET','DELETE' -or $Body.Length -or
            $ExpectedCoreHash -notmatch '\A[0-9A-F]{64}\z' -or $PipeName -notmatch '\A[a-z0-9_.-]+\z') {
            throw 'Invalid connection handoff request.'
        }
    } elseif ($ApiPath -notin '/configs', '/proxies', '/rules', '/clashkill-interlock') {
        throw 'Unexpected local Mihomo controller resource.'
    }
    $pipe = [System.IO.Pipes.NamedPipeClientStream]::new('.', $PipeName,
        [System.IO.Pipes.PipeDirection]::InOut, [System.IO.Pipes.PipeOptions]::Asynchronous)
    $ms = [System.IO.MemoryStream]::new()
    try {
        $pipe.Connect(2500)
        if ($ExpectedCoreHash) {
            $serverProcessId = [ClashKillSwitch]::NamedPipeServerProcessId($pipe)
            $coreImage = (Get-Process -Id $serverProcessId).Path
            if (!$coreImage -or !(Test-ProtectedExecutablePath $coreImage) -or
                (Get-CoreImageHash $coreImage) -ine $ExpectedCoreHash) {
                throw 'The live control pipe is not served by the installed, approved Mihomo core.'
            }
        }
        $eol = [string][char]13 + [char]10
        $bodyBytes = [Text.Encoding]::UTF8.GetBytes($Body)
        $headers = if ($bodyBytes.Length) { 'Content-Type: application/json{0}Content-Length: {1}{0}' -f $eol,$bodyBytes.Length } else { '' }
        $head = '{0} {1} HTTP/1.0{2}Host: localhost{2}Connection: close{2}{3}{2}' -f $Method,$ApiPath,$eol,$headers
        $req = [byte[]]([Text.Encoding]::ASCII.GetBytes($head) + $bodyBytes)
        $write = $pipe.WriteAsync($req, 0, $req.Length)
        if (!$write.Wait(2500)) { throw 'Mihomo controller write timed out.' }
        $buf = New-Object byte[] 8192
        $deadline = [Diagnostics.Stopwatch]::StartNew()
        $readTimeout = if ($Method -eq 'GET') { 3000 } else { 22000 }
        $status = if ($Method -eq 'GET') { 200 } else { 204 }
        while ($true) {
            $read = $pipe.ReadAsync($buf, 0, $buf.Length)
            if (!$read.Wait([Math]::Max(0, $readTimeout - [int]$deadline.ElapsedMilliseconds))) {
                throw 'Mihomo controller response timed out.'
            }
            $n = $read.Result
            if ($n -le 0) { break }
            $ms.Write($buf, 0, $n)
            if ($ms.Length -gt 8MB) { throw 'Mihomo controller response is too large.' }
        }
        return (ConvertFrom-HttpResponseBytes $ms.ToArray() $status -RequireResponse:([bool]$ExpectedCoreHash))
    } finally {
        $pipe.Dispose()
        $ms.Dispose()
    }
}

# Include every manual selector, plus the fixed GLOBAL chain. The live proxy
# identity detects a replaced node with an unchanged display name. Exclude RTT,
# traffic and other changing metadata. No node names leave this function.
function Get-HotSwitchSelection($controller, [switch]$AcrossRestart) {
    if (!$controller.Pipe -or $controller.Hash -notmatch '\A[0-9A-F]{64}\z') { throw 'Invalid switch controller.' }
    $raw = Invoke-MihomoPipeRequest $controller.Pipe '/proxies' -ExpectedCoreHash $controller.Hash
    try {
        $snapshot = ConvertFrom-Json -InputObject $raw -ErrorAction Stop
        if ($snapshot.proxies -isnot [System.Management.Automation.PSCustomObject]) { throw 'proxies' }
        $nodes = [Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
        $rows = [Collections.Generic.List[string]]::new()
        foreach ($entry in $snapshot.proxies.PSObject.Properties) {
            $node = $entry.Value
            if ($node.type -isnot [string] -or !$node.type) { throw 'proxy' }
            $nodes.Add($entry.Name, $node)
            if ($node.type -ceq 'Selector') {
                if ($node.now -isnot [string] -or [string]::IsNullOrWhiteSpace($node.now)) { throw 'selection' }
                $rows.Add(('{0}:{1}{2}:{3}' -f $entry.Name.Length,$entry.Name,$node.now.Length,$node.now))
            }
        }
        $rows.Sort([StringComparer]::Ordinal)
    } catch { throw 'Could not verify the live proxy selections.' }

    # Verge may automatically move GLOBAL off DIRECT or REJECT when entering
    # Global mode. Refuse before requesting a change, including indirect bypasses.
    if ($nodes['GLOBAL'].type -cne 'Selector') { throw 'Missing GLOBAL selector.' }
    $visited = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    $name = 'GLOBAL'
    while ($true) {
        $node = $nodes[$name]
        if (!$node -or !$visited.Add($name) -or $name -in 'DIRECT','REJECT','REJECT-DROP','PASS','COMPATIBLE' -or
            $node.type -in 'Direct','Reject','RejectDrop','Pass','PassRule','Compatible','Dns','URLTest','Fallback','LoadBalance','Relay','Smart') {
            throw 'Select a fixed proxy for GLOBAL before switching.'
        }
        if ($node.type -ceq 'Selector') { $name = $node.now; continue }
        # Mihomo assigns a new random outbound id on process creation. Keep
        # that id mandatory for hot switches and within each live session.
        $id = if (!$AcrossRestart) { $node.id }
        if (!$AcrossRestart -and ($id -isnot [string] -or [string]::IsNullOrWhiteSpace($id))) {
            throw 'Missing live proxy identity.'
        }
        foreach ($field in $name,$node.type,$id,$node.'dialer-proxy') {
            if ($null -ne $field -and $field -isnot [string]) { throw 'Invalid live proxy identity.' }
            $rows.Add(('{0}:{1}' -f ([string]$field).Length,$field))
        }
        if (!$node.'dialer-proxy') { break }
        $name = $node.'dialer-proxy'
    }
    $sha = [Security.Cryptography.SHA256]::Create()
    try { return [BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes(($rows -join '|')))).Replace('-', '') }
    finally { $sha.Dispose() }
}

function Get-HotSwitchConnectionIds($controller) {
    $raw = Invoke-MihomoPipeRequest $controller.Pipe '/connections' -ExpectedCoreHash $controller.Hash
    try {
        $snapshot = ConvertFrom-Json -InputObject $raw -ErrorAction Stop
        # Mihomo's empty snapshot serializes a nil slice as null. A missing
        # property, malformed ID or partial response cannot prove disconnection.
        if ($snapshot -isnot [System.Management.Automation.PSCustomObject] -or !$snapshot.PSObject.Properties['connections'] -or
            ($null -ne $snapshot.connections -and $snapshot.connections -isnot [array])) { throw 'snapshot' }
        $ids = [Collections.Generic.HashSet[guid]]::new()
        foreach ($item in $snapshot.connections) {
            $id = [guid]::Empty
            if ($item.id -isnot [string] -or ![guid]::TryParseExact($item.id, 'D', [ref]$id) -or
                $id -eq [guid]::Empty -or !$ids.Add($id)) { throw 'id' }
        }
        return ,$ids
    } catch { throw 'Could not verify the active Mihomo connections.' }
}

# Called after the mode has changed, before releasing the outer packet hold.
# DELETE returns 204 even on individual close failures. Re-read the tracker
# list and reject any surviving old ID, allowing new target-mode connections.
function Close-HotSwitchConnections($controller) {
    $old = Get-HotSwitchConnectionIds $controller
    $null = Invoke-MihomoPipeRequest $controller.Pipe '/connections' -Method DELETE -ExpectedCoreHash $controller.Hash
    $current = Get-HotSwitchConnectionIds $controller
    if ($old.Overlaps($current)) { throw 'Old Mihomo connections remain after switching.' }
}

function Invoke-MihomoPipeGet([string]$PipeName, [string]$ApiPath) {
    Invoke-MihomoPipeRequest $PipeName $ApiPath
}

# The controller reports a routing mode. It cannot authorize release of a WFP hold.
function Get-ClientModeSnapshot {
    $view = [pscustomobject]@{ Mode='unknown'; Tun=$null; TunUnverified=$false; Interlock=$false }
    try {
        $client = Get-MihomoClientContext
        if (!$client.Pipe -and !$client.Http) { return $view }
        $settings = (Invoke-LocalMihomoGet $client '/configs') | ConvertFrom-Json
        if ($settings.mode -isnot [string] -or $settings.mode -notin 'rule','global','direct' -or
            $settings.tun.enable -isnot [bool]) { return $view }
        $view.Mode = $settings.mode.ToLowerInvariant()
        $view.Tun = $settings.tun.enable
        if ($client.Pipe -and $view.Mode -in 'rule','global') {
            # Both switch directions need the hint. The worker verifies the server image and hash.
            $capability = (Invoke-MihomoPipeGet $client.Pipe '/clashkill-interlock') | ConvertFrom-Json
            $view.Interlock = ($capability.version -is [int] -or $capability.version -is [long]) -and $capability.version -eq 1
        }
    } catch { } # Preserve a valid /configs reply when a stock core lacks the second endpoint.
    return $view
}

function Test-ModeCoreOffline {
    # Never stage a new disconnect just because the running core did not authenticate.
    if ($MihomoConfig) { return $false }
    try {
        $names = @([IO.Directory]::GetFiles('\\.\pipe\') | ForEach-Object { $_.Substring(9) })
        if ($names -match '^(?:verge-mihomo|mihomo|clash-meta|clash-nyanpasu|flclash)') { return $false }
        return !@(Get-Process -ErrorAction Stop | Where-Object { $_.ProcessName -match '^(?:verge-mihomo|mihomo|clash-meta)(?:$|-)' }).Count
    } catch { return $false }
}

# Only local status and configuration reads. No policy, address, node name, path,
# connection identifier or free-form exception is part of the returned report.
# Read only on demand. Keep untrusted messages, addresses, paths and policy
# contents out of the report. A missing source is never a zero measurement.
function Get-GuardEvidence([bool]$SessionApp) {
    $snapshot = @{ Drops=$null; UdpCount=$null; Last=$null; Browsers=$null; IPv6=$null; App=$null; Session=$SessionApp }
    try { $snapshot.Drops = [ClashKillSwitch]::ReadGuardDrops() } catch {}
    $root = Split-Path -Parent $script:SettingsPath
    try {
        if (!$MihomoConfig -and !(Test-Path -LiteralPath (Join-Path $root 'client.local.json'))) {
            $core = Get-InstalledModeProtectionCore
            $client = Get-MihomoClientContext
            if ($client.Pipe -and $core.Hash -cmatch '\A[A-Fa-f0-9]{64}\z') {
                $cap = (Invoke-MihomoPipeRequest $client.Pipe '/clashkill-interlock' -ExpectedCoreHash $core.Hash) | ConvertFrom-Json
                $count = $cap.udpBlockedCount
                $stamp = $cap.udpBlockedLastUnix
                if ($cap.version -eq 1 -and ($count -is [int] -or $count -is [long]) -and
                    ($stamp -is [int] -or $stamp -is [long]) -and $count -ge 0 -and $stamp -ge 0 -and
                    (($count -eq 0) -eq ($stamp -eq 0))) {
                    $when = [DateTimeOffset]::FromUnixTimeSeconds($stamp)
                    if ($when -le [DateTimeOffset]::UtcNow) {
                        $snapshot.UdpCount = $count
                        if ($count) { $snapshot.Last = $when.LocalDateTime }
                    }
                }
            }
        }
    } catch {}
    try {
        $key = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey('SOFTWARE\ClashKillSwitch\Privacy')
        $policies = @{}
        if ($key) {
            try {
                for ($i=0; $i -lt 4; $i++) {
                    $id = 'Browser' + $i
                    if ($null -ne $key.GetValue($id+'Pending')) { $policies[$i] = -1 }
                    elseif ($null -ne $key.GetValue($id)) { $policies[$i] = $key.GetValue($id) }
                }
                $snapshot.IPv6 = $key.GetValue('IPv6')
            } finally { $key.Dispose() }
        }
        $snapshot.Browsers = $policies
    } catch {}
    try {
        $exe = Join-Path $root 'MihomoAppGuard.exe'
        if (Test-ProtectedExecutablePath $exe -RequireTrustedAncestors) {
            $argsText = if ($SessionApp) { '--status --session' } else { '--status' }
            $start = [Diagnostics.ProcessStartInfo]::new($exe, $argsText)
            $start.UseShellExecute = $false
            $start.CreateNoWindow = $true
            $start.RedirectStandardOutput = $true
            $start.RedirectStandardError = $true
            $proc = [Diagnostics.Process]::Start($start)
            try {
                $output = $proc.StandardOutput.ReadToEndAsync()
                $discard = $proc.StandardError.ReadToEndAsync()
                if ($proc.WaitForExit(3500)) {
                    if ($proc.ExitCode -eq 0 -and $output.Wait(300)) {
                        $reply = $output.Result | ConvertFrom-Json
                        if ($reply.Ok -is [bool] -and $reply.Ok) {
                            $snapshot.App = $reply.Status | Select-Object Hosting,PolicyEnabled,RulesActive,Inconsistent,StrictExit,
                                StrictState,StrictReason,StrictIsolated,SystemDnsRouteVerified,DnsListenerVerified,
                                IsolationDedicatedMachine,IsolationImageVerified,StrictTransitions
                            $dns = if ($reply.Status.Dns -is [string] -and $reply.Status.Dns -cmatch '\ASYSTEM_DNS_(RESTRICTED|CLOSED|UNVERIFIED):') { $Matches[1] }
                            $snapshot.App | Add-Member -NotePropertyName DnsState -NotePropertyValue $dns
                        }
                    }
                } else { $proc.Kill() } # Only our read-only status client.
            } finally { $proc.Dispose() }
        }
    } catch {}
    $snapshot.At = [DateTime]::Now
    return $snapshot
}

function Get-ProtectionDiagnosis([bool]$Chinese, [bool]$SessionApp = $false, [bool]$ConsoleOnly = $false) {
    $root = Split-Path -Parent $script:SettingsPath
    if ($ConsoleOnly -and !(Test-Path -LiteralPath (Join-Path $root 'MihomoAppGuard.exe'))) {
        $root = Join-Path $env:ProgramFiles 'Mihomo-Kill-Switch'
    }
    $exe = Join-Path $root 'MihomoAppGuard.exe'
    $policy = $app = $client = $v6 = $null
    $browser = 'Unknown'
    try {
        if (Test-ProtectedExecutablePath $exe) {
            try {
                $reply = (& $exe --mode-interlock-status 2>$null) | ConvertFrom-Json
                if ($LASTEXITCODE -eq 0 -and $reply.Ok -is [bool] -and $reply.Ok) { $policy = $reply }
            } catch {}
            $argsForStatus = @('--status')
            if ($SessionApp) { $argsForStatus += '--session' }
            $reply = (& $exe @argsForStatus 2>$null) | ConvertFrom-Json
            if ($LASTEXITCODE -eq 0 -and $reply.Ok -is [bool] -and $reply.Ok) { $app = $reply.Status }
        }
    } catch {}
    try {
        # Do not open a user-specified HTTP controller or read its credentials.
        if (!$MihomoConfig -and !(Test-Path -LiteralPath (Join-Path $root 'client.local.json'))) {
            $client = Get-ClientModeSnapshot
        }
        if ($client.Tun -is [bool] -and $client.Tun) {
            $client.TunUnverified = $true
            $adapter = Get-ValidatedTunAdapter
            $client.TunUnverified = $false
            $prefixes = @(Get-NetRoute -InterfaceIndex $adapter.ifIndex -AddressFamily IPv6 -ErrorAction Stop |
                ForEach-Object DestinationPrefix)
            $v6 = '::/0' -in $prefixes -or ('::/1' -in $prefixes -and '8000::/1' -in $prefixes)
        }
    } catch {}
    try {
        $key = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey('SOFTWARE\ClashKillSwitch\Privacy')
        $names = @()
        if ($key) {
            try { $names = @($key.GetValueNames() | Where-Object { $_ -match '^Browser[0-3](Pending)?$' }) }
            finally { $key.Dispose() }
        }
        $browser = if ($names -match 'Pending$') { 'Pending' } elseif ($names.Count) { 'Recorded' } else { 'Absent' }
    } catch {}
    $fixed = $null
    if (!$ConsoleOnly -and $client.Mode -ceq 'global' -and $client.Interlock -and $policy.Mode -ceq 'global') {
        try {
            $controller = Get-ModeProtectionController
            $fixed = $false
            $fingerprint = Get-HotSwitchSelection $controller
            $fixed = $fingerprint -is [string] -and $fingerprint -cmatch '\A[A-F0-9]{64}\z'
        } catch {
            if ($null -eq $fixed) { $fixed = 'CoreUnverified' }
        }
    }
    # Only the installed elevated tray may invoke the existing read-only audit.
    # Never request elevation from the ordinary-user diagnostic command.
    if (!$ConsoleOnly -and $browser -ceq 'Recorded') {
        try {
            $tool = Join-Path $root 'MihomoPrivacy.exe'
            $principal = [Security.Principal.WindowsPrincipal]::new([Security.Principal.WindowsIdentity]::GetCurrent())
            if ($principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator) -and
                (Test-ProtectedExecutablePath $tool -RequireTrustedAncestors)) {
                $audit = Start-Process -FilePath $tool -ArgumentList '--audit' -WindowStyle Hidden -WorkingDirectory $root -PassThru -ErrorAction Stop
                try {
                    if ($audit.WaitForExit(5000) -and $audit.ExitCode -ge 0 -and $audit.ExitCode -lt 256) {
                        $browser = if ($audit.ExitCode) { 'Review' } else { 'NoAlert' }
                    }
                } finally { $audit.Dispose() }
            }
        } catch { $browser = 'Recorded' }
    }
    return Format-ProtectionDiagnosis $Chinese $policy $client $app $v6 $browser $SessionApp $fixed
}

# A ready receipt must agree with the service's mode, boundary and resident state.
# Use the same test for diagnosis, recovery preflight and the final handoff.
function Test-ActiveModeReceipt($policy, [string]$target) {
    if ($target -cnotin 'global','rule' -or $policy.Mode -isnot [string] -or $policy.Mode -cne $target -or
        $null -ne $policy.Requested -or $policy.Claude) { return $false }
    if ($policy -is [Collections.IDictionary]) {
        if (!$policy.Contains('Requested')) { return $false }
    } elseif (!$policy.PSObject.Properties['Requested']) { return $false }
    foreach ($name in 'Ok','Held','LegacySpecializedPolicy','AwaitingGlobal','ProtectionReady','RuleBoundary',
        'Resident','ResidentActive','ResidentVerified') {
        if ($policy.$name -isnot [bool]) { return $false }
    }
    return ($policy.Ok -and !$policy.Held -and !$policy.LegacySpecializedPolicy -and !$policy.AwaitingGlobal -and
        $policy.ProtectionReady -and $policy.RuleBoundary -eq ($target -ceq 'rule') -and
        $policy.Resident -eq $policy.ResidentVerified -and $policy.Resident -eq $policy.ResidentActive)
}

function Format-ProtectionDiagnosis([bool]$Chinese, $policy, $client, $app, $v6, $browser, [bool]$SessionApp, $fixed = $null) {
    function LocalText([string]$zh, [string]$en) { if ($Chinese) { $zh } else { $en } }
    $unknown = LocalText '未知，请核实后再使用敏感应用。' 'Unknown. Verify before using sensitive apps.'
    $result = [ordered]@{}
    $valid = $policy.Ok -is [bool] -and $policy.Ok -and $policy.Mode -is [string] -and
        $policy.Mode -cin 'global','rule','off' -and $policy.Held -is [bool] -and $policy.ProtectionReady -is [bool]
    $ready = $valid -and (Test-ActiveModeReceipt $policy $policy.Mode)
    $result.Machine = if (!$valid) { LocalText '服务状态未知，请检查服务和权限。' 'Service status unknown. Check service and permissions.' }
        elseif ($policy.Held -and !$policy.ProtectionReady) { LocalText '服务保持阻断。检查模式交接。' 'Service block held. Check the mode transition.' }
        elseif ($policy.Held -or $null -ne $policy.Requested -or $policy.LegacySpecializedPolicy -or
            $policy.AwaitingGlobal -or ($policy.ProtectionReady -and !$ready) -or
            ($policy.Mode -ceq 'off' -and $policy.RuleBoundary)) { $unknown }
        elseif ($policy.Mode -ceq 'off') { LocalText '模式保护关闭。请另查常驻和托盘会话。' 'Mode off. Check always-on and any tray session separately.' }
        elseif (!$policy.ProtectionReady) { LocalText '模式保护未就绪。检查防护规则。' 'Mode protection unready. Check filters.' }
        elseif ($policy.Mode -ceq 'rule' -and $policy.RuleBoundary -is [bool] -and $policy.RuleBoundary) {
            LocalText '规则边界已核验。DIRECT 规则允许直连。' 'Rule boundary verified. DIRECT rules allow direct traffic.'
        } elseif ($policy.Mode -ceq 'global') { LocalText '全局规则已核验。' 'Global filters verified.' } else { $unknown }
    $result.Resident = if (!$valid -or $policy.Resident -isnot [bool] -or $policy.ResidentActive -isnot [bool] -or
        $policy.ResidentVerified -isnot [bool] -or (!$policy.Resident -and ($policy.ResidentActive -or $policy.ResidentVerified))) { $unknown }
        elseif (!$policy.Resident) { LocalText '常驻关闭。' 'Always-on off.' }
        elseif ($policy.ResidentVerified -isnot [bool] -or !$policy.ResidentVerified -or $policy.ResidentActive -isnot [bool]) { $unknown }
        elseif ($policy.ResidentActive) { LocalText '常驻已核验，运行中。' 'Always-on verified and active.' }
        else { LocalText '常驻规则存在，尚未接管。请检查待命状态。' 'Always-on filters present but inactive. Check standby.' }
    $known = $client.Mode -is [string] -and $client.Mode -cin 'global','rule','direct'
    $result.Core = if (!$known) { LocalText '无法读取本地核心。检查客户端和控制管道。' 'Core unavailable. Check the client and local pipe.' }
        elseif ($client.Mode -ceq 'direct') { LocalText '客户端处于直连模式。' 'Client is in Direct mode.' }
        elseif ($valid -and $policy.Mode -cne 'off' -and $client.Mode -cne $policy.Mode) {
            LocalText '客户端与保护模式不一致。请先核对模式。' 'Client and protection modes differ. Check both modes.'
        } elseif ($client.Interlock -is [bool] -and $client.Interlock) {
            LocalText '本地核心报告支持模式联动。' 'Local core reports mode interlock support.'
        } else { LocalText '未确认模式联动。检查配套核心。' 'Interlock unverified. Check the managed core.' }
    $result.Tun = if (!$known -or $client.Tun -isnot [bool]) { $unknown }
        elseif (!$client.Tun) { LocalText '客户端未开启 TUN。请检查原设置。' 'TUN off in client. Check saved preferences.' }
        elseif ($client.TunUnverified -isnot [bool] -or $client.TunUnverified) {
            LocalText '系统未确认 TUN 路由。检查网卡，符合条件时可尝试安全恢复。' 'TUN route unverified. Check adapter or try Safe Recovery if eligible.'
        } else { LocalText '已读到 TUN 网卡及路由。' 'TUN adapter and route observed.' }
    $result.Upstream = if ($ready -and $policy.Mode -ceq 'global') {
            if ($fixed -is [string] -and $fixed -ceq 'CoreUnverified') {
                LocalText '未能核验控制管道和核心身份。请检查权限及配套核心，节点状态未知。' 'Control pipe and core identity unverified. Check permissions and the managed core. Selection unknown.'
            } elseif ($fixed -isnot [bool]) { LocalText '未复核固定节点。上游连通性和最终出口未测。' 'Selection unchecked. Upstream connectivity and final exit untested.' }
            elseif ($fixed) { LocalText '已核对固定节点选择。最终公网出口未测。' 'Fixed proxy selection checked. Public exit untested.' }
            else { LocalText '未确认固定节点。请核对全局选择及核心。' 'Fixed proxy unconfirmed. Check the Global selector and core.' }
        } else { LocalText '未确认上游锁定。未发起公网请求。' 'Upstream lock unconfirmed. No public request sent.' }
    $result.ApplicationScope = if ($SessionApp) { LocalText '托盘应用会话' 'Tray app session' } else { LocalText '应用服务' 'Application service' }
    $hosting = if ($SessionApp) { 'Session' } else { 'Persistent' }
    $result.Application = if ($app.PolicyEnabled -isnot [bool] -or $app.Inconsistent -isnot [bool] -or $app.Inconsistent -or
        $app.Hosting -isnot [string] -or $app.Hosting -cne $hosting -or $app.RulesActive -isnot [bool] -or
        $app.RulesState -isnot [string] -or $app.RulesActive -ne ($app.RulesState -ceq 'Active')) { $unknown }
        elseif (!$app.PolicyEnabled -and $app.RulesState -is [string] -and $app.RulesState -ceq 'Off') { LocalText '此层未启用。' 'Off in this scope.' }
        elseif (!$app.PolicyEnabled -or $app.RulesActive -isnot [bool] -or !$app.RulesActive) {
            LocalText '应用规则未核实。请检查应用保护。' 'App filters unverified. Check App Protection.'
        } elseif ($app.StrictExit -isnot [bool]) { $unknown }
        elseif ($app.StrictExit) {
            if ($app.StrictState -isnot [string]) { $unknown }
            elseif ($app.StrictState -ceq 'Ready' -and $app.ProxyPathVerified -is [bool] -and $app.ProxyPathVerified -and
                $app.LaunchPathVerified -is [bool] -and $app.LaunchPathVerified -and
                $app.ProxyListenerVerified -is [bool] -and $app.ProxyListenerVerified -and
                $app.StrictIsolated -is [bool] -and !$app.StrictIsolated -and
                ($app.StrictSuccesses -is [int] -or $app.StrictSuccesses -is [long]) -and $app.StrictSuccesses -eq 2 -and
                $app.ExitVerificationScope -is [string] -and $app.ExitVerificationScope -ceq 'ObserverRequestOnly') {
                LocalText '严格核验就绪，仅证明核验站本次请求。' 'Strict check ready for the observer request only.'
            } elseif ($app.StrictState -ceq 'Isolated' -and $app.StrictIsolated -is [bool] -and $app.StrictIsolated -and
                $app.ProxyPathVerified -is [bool] -and !$app.ProxyPathVerified -and
                $app.LaunchPathVerified -is [bool] -and !$app.LaunchPathVerified) {
                LocalText '严格核验已隔离。请等待连续两次新匹配。' 'Strict policy isolated. Wait for two fresh matches.'
            } elseif ($app.StrictState -ceq 'Checking') { LocalText '严格核验进行中。等待结果。' 'Strict check in progress. Wait for a result.' }
            else { LocalText '严格核验或隔离未确认。暂停敏感应用。' 'Strict check or isolation unconfirmed. Pause sensitive apps.' }
        } else { LocalText '应用规则生效，未开启严格出口核验。' 'App filters active. Strict exit check off.' }
    $result.Dns = if ($app.Dns -is [string] -and $app.Dns.StartsWith('NOT_PROTECTED:')) {
            LocalText '未启用独立系统 DNS 保护。' 'Separate system DNS protection off.'
        } elseif ($app.Dns -is [string] -and $app.Dns.StartsWith('SYSTEM_DNS_RESTRICTED:') -and
            $app.SystemDnsRouteVerified -is [bool] -and $app.SystemDnsRouteVerified -and
            $app.DnsListenerVerified -is [bool] -and $app.DnsListenerVerified) {
            LocalText '已核验本地 DNS 路由和监听。' 'Local DNS route and listener verified.'
        } else { LocalText '未确认系统 DNS 可用性。检查解析器和应用状态。' 'System DNS availability unknown. Check resolver and app status.' }
    $result.IPv6 = if ($v6 -isnot [bool]) { LocalText 'TUN IPv6 路由未知，公网未测。' 'TUN IPv6 route unknown. Public path untested.' }
        elseif ($v6) { LocalText '读到 TUN IPv6 路由，公网未测。' 'TUN IPv6 route present. Public path untested.' }
        else { LocalText '未读到完整 TUN IPv6 默认路由，公网未测。' 'Full TUN IPv6 default route absent. Public path untested.' }
    $result.Browser = switch -CaseSensitive ($browser) {
        'NoAlert' { LocalText '自动复查未报警。手动复核项请另查。' 'No automatic audit alerts. Check manual items separately.' }
        'Review' { LocalText '浏览器版本或策略需复核。请检查防护选项。' 'Review browser version or policy in Options.' }
        'Pending' { LocalText '浏览器策略有待处理项。请在防护选项复核。' 'Browser policy pending. Review in Options.' }
        'Recorded' { LocalText '存在浏览器管理记录。请另行核验实际策略。' 'Browser settings recorded. Check effective policies separately.' }
        'Absent' { LocalText '未找到本产品的浏览器管理记录。' 'No product browser records found.' }
        default { $unknown }
    }
    return [pscustomobject]$result
}

function Format-LocalReport($report, [bool]$Chinese) {
    $labels = if ($Chinese) { '整机','常驻','核心','TUN','上游','应用范围','应用','DNS','IPv6','浏览器' }
        else { 'Machine','Always-on','Core','TUN','Upstream','App scope','Apps','DNS','IPv6','Browser' }
    $fields = 'Machine','Resident','Core','Tun','Upstream','ApplicationScope','Application','Dns','IPv6','Browser'
    $lines = for ($i=0; $i -lt $fields.Count; $i++) { $labels[$i] + '  ·  ' + $report.($fields[$i]) }
    return ($lines -join [Environment]::NewLine)
}

function Get-ModeReadback([bool]$Managed, [bool]$RefreshCore = $false, [bool]$AtSignIn = $false) {
    $client = Get-ClientModeSnapshot
    $policy = $null
    $failed = $false
    if ($Managed) {
        try {
            $policy = Invoke-ModeProtectionBroker status
            if ($policy.Mode -notin 'off','rule','global' -or $policy.Held -isnot [bool] -or
                $policy.RuleBoundary -isnot [bool] -or $policy.ProtectionReady -isnot [bool]) { throw 'Incomplete protection status.' }
        } catch { $failed = $true; $policy = $null }
    }
    # A controller can keep tun.enable=true while Windows has disconnected
    # the adapter. A live filter receipt alone cannot confirm the route.
    $requested = $false
    if (($AtSignIn -or ($policy -and $policy.Mode -in 'rule','global')) -and $client.Tun) {
        # An unreadable adapter is not evidence that restarting Verge will repair it.
        try { $ready = Test-TunReady -RequireReading } catch { $ready = $null }
        if (!$ready) {
            $client.TunUnverified = $true
            $client.Tun = $false
            if ($ready -is [bool] -and $client.Interlock -and !$MihomoConfig -and
                (Get-Command Test-VergeTunRequested -ErrorAction SilentlyContinue)) {
                try { $requested = Test-VergeTunRequested } catch { $requested = $false }
            }
        }
    }
    $compatibility = $null
    if ($Managed -and (Get-Command Get-ManagedCoreCompatibility -ErrorAction SilentlyContinue)) {
        if ($RefreshCore -or !$script:LastManagedCoreCheck -or ([datetime]::UtcNow - $script:LastManagedCoreCheck).TotalSeconds -ge 9) {
            $script:LastManagedCoreCheck = [datetime]::UtcNow
            $script:ManagedCoreCompatibility = Get-ManagedCoreCompatibility
        }
        $compatibility = $script:ManagedCoreCompatibility
    }
    return [pscustomobject]@{ Client=$client; Policy=$policy; Unavailable=$failed; CoreCompatibility=$compatibility; TunRecoveryRequested=$requested }
}

function Get-InstalledModeProtectionCore([switch]$Bundled) {
    $root = Split-Path -Parent $script:SettingsPath
    $selected = Join-Path $root 'CoreSwitch\approved.sha256'
    $useSelected = !$Bundled -and (Test-Path -LiteralPath $selected)
    $approval = if ($useSelected) { $selected } else { Join-Path $root 'managed-core.sha256' }
    $manifest = Get-Item -LiteralPath $approval -Force -ErrorAction SilentlyContinue
    if (!$manifest -or $manifest.PSIsContainer -or !(Test-ProtectedExecutablePath $manifest.FullName -RequireTrustedAncestors)) {
        throw 'Rule protection requires the approved Mihomo core and its manifest from the ClashKill installer.'
    }
    $hash = [IO.File]::ReadAllText($manifest.FullName).Trim()
    if ($hash -notmatch '^[0-9a-f]{64}$') { throw 'Invalid installed Mihomo core manifest.' }
    $path = if ($useSelected) { Join-Path $root "CoreSwitch\core-$hash\verge-mihomo.exe" } else { Join-Path $root 'verge-mihomo.exe' }
    if (!(Test-ProtectedExecutablePath $path -RequireTrustedAncestors) -or (Get-CoreImageHash $path) -ine $hash) {
        throw 'The installed managed Mihomo core failed local verification.'
    }
    return @{ Path = $path; Hash = $hash }
}

function Get-ModeProtectionController {
    $installed = Get-InstalledModeProtectionCore
    $hash = $installed.Hash
    $client = Get-MihomoClientContext
    if (!$client.Pipe) { throw 'Rule protection requires an approved Mihomo local named pipe.' }
    $capability = (Invoke-MihomoPipeRequest $client.Pipe '/clashkill-interlock' -ExpectedCoreHash $hash) | ConvertFrom-Json
    # ConvertFrom-Json returns Int32 on Windows PowerShell and Int64 on PowerShell 7.
    if (($capability.version -isnot [int] -and $capability.version -isnot [long]) -or $capability.version -ne 1) {
        throw 'The running Mihomo core does not support the required mode interlock.'
    }
    return @{ Pipe = $client.Pipe; Hash = $hash; Interlock = $true }
}

function Invoke-ModeProtectionBroker(
    [ValidateSet('status','stage','off','hold','conflict','resident-on','resident-off')][string]$Action,
    [ValidateSet('global','rule')][string]$Mode
) {
    $root = Split-Path -Parent $script:SettingsPath
    $exe = Get-Item -LiteralPath (Join-Path $root 'MihomoAppGuard.exe') -Force -ErrorAction SilentlyContinue
    if (!$exe -or $exe.PSIsContainer -or !(Test-ProtectedExecutablePath $exe.FullName)) {
        throw 'The ClashKill mode protection service is unavailable.'
    }
    # Only installed tray reads use the embedded CLI transport. Open a
    # fresh authenticated pipe every time. Mutations still use the CLI.
    $assembly = [ClashKillSwitch].Assembly
    $reader = $assembly.GetType('MihomoAppGuard.AppGuardClient', $false)
    if ($Action -eq 'status' -and $reader) {
        $constants = $assembly.GetType('MihomoAppGuard.AppGuardConstants', $true)
        $parser = $assembly.GetType('MihomoAppGuard.PolicyJson', $true)
        $raw = $reader::Send($constants::PipeName, '{"Command":"mode-interlock-status"}', $exe.FullName, 2500, $true, 6000)
        $parsed = $parser::ParseValue($raw)
        if ($parsed -isnot [Collections.Generic.Dictionary[string,object]] -or
            $parsed['Ok'] -isnot [bool] -or !$parsed['Ok']) { throw 'Service status not confirmed.' }
        $reply = $raw | ConvertFrom-Json
    } else {
        $argsForBroker = @("--mode-interlock-$Action")
        if ($Action -eq 'stage') {
            if (!$Mode) { throw 'Invalid requested protection mode.' }
            $argsForBroker += $Mode
        }
        $output = @(& $exe.FullName @argsForBroker)
        $exit = $LASTEXITCODE
        if ($exit -ne 0) { throw "The ClashKill mode protection service rejected the request ($exit)." }
        $reply = ($output -join [Environment]::NewLine) | ConvertFrom-Json
    }
    if ($Action -in 'resident-on','resident-off') {
        $on = $Action -eq 'resident-on'
        if ($reply.Ok -isnot [bool] -or !$reply.Ok -or $reply.Resident -isnot [bool] -or
            $reply.ResidentVerified -isnot [bool] -or $reply.Resident -ne $on -or $reply.ResidentVerified -ne $on) {
            throw 'Resident strict protection was not confirmed. Check the service and retry.'
        }
    }
    if ($reply.Ok -isnot [bool] -or !$reply.Ok -or $reply.Held -isnot [bool] -or
        (($Action -in 'stage','hold','conflict') -and !$reply.Held) -or
        ($Action -eq 'stage' -and ($reply.Mode -isnot [string] -or $reply.Mode -cne $Mode)) -or
        ($Action -eq 'off' -and ($reply.Held -or $reply.Mode -cne 'off'))) {
        throw 'The ClashKill service did not verify the requested network state.'
    }
    return $reply
}

function Invoke-LocalMihomoGet([hashtable]$Client, [string]$ApiPath) {
    if ($Client.Pipe) { return Invoke-MihomoPipeGet $Client.Pipe $ApiPath }
    if (!$Client.Http) { throw 'No local Mihomo controller found.' }
    $request = [Net.HttpWebRequest]::Create("$($Client.Http)$ApiPath")
    $request.Proxy = $null
    $request.AllowAutoRedirect = $false
    $request.Timeout = 2500
    $request.ReadWriteTimeout = 2500
    if ($Client.Secret) { $request.Headers['Authorization'] = "Bearer $($Client.Secret)" }
    $response = $request.GetResponse()
    try {
        if ([int]$response.StatusCode -ne 200) { throw 'Mihomo controller did not return HTTP 200.' }
        $stream = $response.GetResponseStream()
        $reader = [IO.StreamReader]::new($stream)
        try {
            $buffer = New-Object char[] 8192
            $body = [Text.StringBuilder]::new()
            $clock = [Diagnostics.Stopwatch]::StartNew()
            while (($count = $reader.Read($buffer, 0, $buffer.Length)) -gt 0) {
                [void]$body.Append($buffer, 0, $count)
                if ($body.Length -gt 8MB -or $clock.ElapsedMilliseconds -gt 4000) {
                    throw 'Mihomo controller response exceeds the size or time limit.'
                }
            }
            return $body.ToString()
        } finally { $reader.Dispose() }
    } finally { $response.Dispose() }
}

function Unquote-YamlScalar([string]$Raw) {
    if ([string]::IsNullOrWhiteSpace($Raw)) { return '' }
    $s = $Raw.Trim()
    if ($s.StartsWith("'") -and $s.Length -ge 2) {
        $end = $s.IndexOf("'", 1)
        if ($end -ge 1) { return $s.Substring(1, $end - 1).Trim() }
    } elseif ($s.StartsWith('"') -and $s.Length -ge 2) {
        $end = $s.IndexOf('"', 1)
        if ($end -ge 1) { return $s.Substring(1, $end - 1).Trim() }
    }
    $hashIdx = $s.IndexOf(' #')
    if ($hashIdx -gt 0) { $s = $s.Substring(0, $hashIdx).Trim() }
    return $s
}

function Get-YamlProxyServers([string[]]$YamlPaths, [string[]]$TargetNodeNames) {
    $targetSet = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach ($n in $TargetNodeNames) { if (![string]::IsNullOrWhiteSpace($n)) { [void]$targetSet.Add($n) } }
    $servers = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    if ($targetSet.Count -eq 0) { return @() }

    foreach ($path in $YamlPaths) {
        if ([string]::IsNullOrWhiteSpace($path) -or !(Test-Path -LiteralPath $path)) { continue }
        $lines = Get-Content -LiteralPath $path -Encoding UTF8 -ErrorAction SilentlyContinue
        if (!$lines) { continue }
        $inProxiesSection = $false
        $itemDashIndent = -1
        $curName = ''
        $curServer = ''

        $flushItem = {
            if (![string]::IsNullOrWhiteSpace($curName) -and $targetSet.Contains($curName) -and ![string]::IsNullOrWhiteSpace($curServer)) {
                [void]$servers.Add($curServer)
            }
        }

        foreach ($line in $lines) {
            if ($line -match '^([a-zA-Z0-9_-]+):\s*(?:#.*)?$') {
                & $flushItem
                $curName = ''; $curServer = ''; $itemDashIndent = -1
                $inProxiesSection = ($Matches[1] -eq 'proxies')
                continue
            }
            if (!$inProxiesSection) { continue }
            if ([string]::IsNullOrWhiteSpace($line) -or $line -match '^\s*#') { continue }

            # Measure leading spaces for list-item boundary tracking.
            if ($line -match '^(\s*)-\s+(.*)$') {
                $indent = $Matches[1].Length
                $rest = $Matches[2]
                if ($itemDashIndent -lt 0 -or $indent -eq $itemDashIndent) {
                    $itemDashIndent = $indent
                    & $flushItem
                    $curName = ''; $curServer = ''
                    if ($rest -match '^\{(.+)\}\s*(?:#.*)?$') {
                        $flow = $Matches[1]
                        if ($flow -match '(?:^|,)\s*name:\s*[''"]?([^,''"}]+?)[''"]?(?:\s*,|\s*$)') { $curName = $Matches[1].Trim() }
                        if ($flow -match '(?:^|,)\s*server:\s*[''"]?([^,''"}]+?)[''"]?(?:\s*,|\s*$)') { $curServer = $Matches[1].Trim() }
                        & $flushItem
                        $curName = ''; $curServer = ''
                    } elseif ($rest -match '^name:\s*(.+)$') {
                        $curName = Unquote-YamlScalar $Matches[1]
                    } elseif ($rest -match '^server:\s*(.+)$') {
                        $curServer = Unquote-YamlScalar $Matches[1]
                    }
                }
                continue
            }

            if ($itemDashIndent -ge 0 -and $line -match '^(\s*)(name|server):\s*(.+)$') {
                $keyIndent = $Matches[1].Length
                # Accept direct properties of the proxy mapping (skip deeper nested blocks).
                if ($keyIndent -le ($itemDashIndent + 4)) {
                    if ($Matches[2] -eq 'name') { $curName = Unquote-YamlScalar $Matches[3] }
                    elseif ($Matches[2] -eq 'server') { $curServer = Unquote-YamlScalar $Matches[3] }
                }
            }
        }
        & $flushItem
    }
    return @($servers)
}

function Get-UpstreamIpFingerprint([string[]]$Ips) {
    $normalized = @($Ips | Where-Object { ![string]::IsNullOrWhiteSpace($_) } |
        ForEach-Object { $_.Trim().ToLowerInvariant() } |
        Sort-Object -Unique)
    $joined = $normalized -join "`n"
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        $bytes = [System.Text.Encoding]::UTF8.GetBytes($joined)
        $hash = $sha.ComputeHash($bytes)
        return ([BitConverter]::ToString($hash)).Replace('-', '').ToLowerInvariant()
    } finally {
        $sha.Dispose()
    }
}

function Get-UpstreamResolution([string[]]$ExtraIps, [bool]$ExcludeIpv6, [string]$RequiredTun) {
    $result = [ordered]@{
        Success         = $false
        LeafNodes       = @()
        Hosts           = @()
        Ips             = @()
        MaskedSummary   = 'Unresolved'
        Error           = ''
        DirectDetected  = $false
        Mode            = ''
        IpFingerprint   = ''
    }

    $client = Get-MihomoClientContext
    $appDir = $client.Directory
    $leafNames = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)

    if ($client.Pipe -or $client.Http) {
        try {
            $cfgRaw = Invoke-LocalMihomoGet $client '/configs'
            if ([string]::IsNullOrWhiteSpace($cfgRaw)) {
                $result.Error = '控制器未返回当前运行模式（mode），锁定上游 IP 要求处于 GLOBAL 模式。(The controller did not report its current mode; GLOBAL mode is required when upstream IP pinning is enabled.)'
                $result.MaskedSummary = "Unavailable ($($result.Error))"
                return $result
            }

            $cfgJson = $cfgRaw | ConvertFrom-Json
            if ($RequiredTun) { Assert-MihomoTun $cfgJson $RequiredTun }
            $mode = if ($null -ne $cfgJson.mode) { "$($cfgJson.mode)".Trim().ToLowerInvariant() } else { '' }
            $result.Mode = $mode

            if ($mode -eq 'direct') {
                $result.DirectDetected = $true
                $result.Error = 'Mihomo 当前处于 DIRECT 模式，与锁定上游 IP（PinUpstreamIps）冲突：Rule/Direct 模式允许直连或按规则分流，无法被 GLOBAL 固定节点 IP 锁定覆盖。请先切回 GLOBAL 模式并选择固定代理节点。(Mihomo is in DIRECT mode, which conflicts with upstream IP pinning because Rule/Direct routing bypasses fixed proxy pinning; switch to GLOBAL mode with a fixed proxy first.)'
                $result.MaskedSummary = "Unavailable ($($result.Error))"
                return $result
            }
            if ($mode -ne 'global') {
                $modeLabel = if ([string]::IsNullOrEmpty($mode)) { '<empty>' } else { $mode }
                $result.Error = "Mihomo 当前处于 '$modeLabel' 模式而非 GLOBAL，与锁定上游 IP（PinUpstreamIps）冲突：Rule/Direct 模式会按规则或直连出站，不遵循 GLOBAL 固定节点解析且直连会被 WFP 拦截。请先切回 GLOBAL 模式并选择固定代理节点。(Current Mihomo mode '$modeLabel' is not 'global'; Rule/Direct mode conflicts with upstream IP pinning because rule/direct outbound bypasses fixed GLOBAL node resolution and direct connections will be blocked.)"
                $result.MaskedSummary = "Unavailable ($($result.Error))"
                return $result
            }

            $raw = Invoke-LocalMihomoGet $client '/proxies'
            $json = $raw | ConvertFrom-Json
            $proxyMap = @{}
            foreach ($prop in $json.proxies.PSObject.Properties) {
                $proxyMap[$prop.Name] = $prop.Value
            }

            $groupTypes = @('Selector', 'URLTest', 'Fallback', 'LoadBalance', 'Relay', 'Smart')
            $ignoredLeaves = @('DIRECT', 'REJECT', 'REJECT-DROP', 'PASS', 'COMPATIBLE')
            $visited = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
            $queue = [System.Collections.Generic.Queue[string]]::new()
            $queue.Enqueue('GLOBAL')

            while ($queue.Count -gt 0) {
                $name = $queue.Dequeue()
                if ([string]::IsNullOrWhiteSpace($name) -or !$visited.Add($name)) { continue }
                if ($ignoredLeaves -contains $name.ToUpperInvariant()) {
                    $result.DirectDetected = $true
                    continue
                }
                $node = $proxyMap[$name]
                if ($null -eq $node) {
                    throw "所选节点或策略组 '$name' 在控制器响应中缺失，无法确认固定上游链。(Selected proxy or group '$name' was missing from the controller response.)"
                }

                if (![string]::IsNullOrWhiteSpace($node.'dialer-proxy')) {
                    $queue.Enqueue($node.'dialer-proxy')
                }

                if ($groupTypes -contains $node.type) {
                    if ($node.type -ne 'Selector' -or [string]::IsNullOrWhiteSpace($node.now)) {
                        $groupTypeLabel = if ($node.type) { "$($node.type)".Trim() } else { '<unknown>' }
                        throw "上游策略组 '$name' 类型为 '$groupTypeLabel'（或未选定固定节点），开启上游 IP 锁定时仅支持纯固定 Selector 选择链，不支持 Fallback / URLTest / LoadBalance / Relay / Smart 等自动或复合组。(Group '$name' has type '$groupTypeLabel' or empty selection; upstream IP pinning requires a fixed Selector chain and rejects Fallback/URLTest/LoadBalance/Relay/Smart groups.)"
                    }
                    $queue.Enqueue($node.now)
                    continue
                }

                # Only direct-dialing nodes (no dialer-proxy) touch the physical NIC directly.
                if ([string]::IsNullOrWhiteSpace($node.'dialer-proxy')) {
                    [void]$leafNames.Add($name)
                }
            }
        } catch {
            $result.Error = "Controller query failed: $($_.Exception.Message)"
        }
    } else {
        $result.Error = 'Local Mihomo controller not found.'
    }
    if ($result.Error) {
        $result.MaskedSummary = "Unavailable ($($result.Error))"
        return $result
    }
    if ($result.DirectDetected) {
        $result.Error = '当前 GLOBAL 选择或代理链解析到 DIRECT/旁路，与锁定上游 IP（PinUpstreamIps）冲突：锁定模式下物理网卡仅放行固定代理上游 IP，Rule/Direct 直连会被拦截。请在 GLOBAL 中选择固定代理节点。(Active GLOBAL selection resolves to DIRECT/bypass, which conflicts with upstream IP pinning because direct outbound is blocked by WFP.)'
        $result.MaskedSummary = "Unavailable ($($result.Error))"
        return $result
    }
    if ($leafNames.Count -ne 1) {
        $result.Error = "当前 GLOBAL 未解析出唯一的固定直连上游节点（实际数量：$($leafNames.Count)），请确认 GLOBAL 为纯固定 Selector 链。(The active selection under GLOBAL must resolve to exactly one fixed proxy upstream; resolved count: $($leafNames.Count).)"
        $result.MaskedSummary = "Unavailable ($($result.Error))"
        return $result
    }

    $yamlFiles = [System.Collections.Generic.List[string]]::new()
    if ($appDir) {
        $mainFiles = if ($MihomoConfig) { @($client.Config) } else { @($client.Config, (Join-Path $appDir 'config.yaml')) }
        foreach ($p in $mainFiles) {
            if (Test-Path -LiteralPath $p) { $yamlFiles.Add($p) }
        }
        $providersDir = Join-Path $appDir 'proxy_providers'
        if (Test-Path -LiteralPath $providersDir) {
            Get-ChildItem -LiteralPath $providersDir -Recurse -File -ErrorAction SilentlyContinue |
                Where-Object { $_.Extension -in @('.yaml', '.yml') } |
                ForEach-Object { $yamlFiles.Add($_.FullName) }
        }
    }

    $hosts = Get-YamlProxyServers $yamlFiles.ToArray() @($leafNames)
    $ipSet = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)

    foreach ($h in $hosts) {
        $parsedIp = $null
        if ([Net.IPAddress]::TryParse($h, [ref]$parsedIp)) {
            [void]$ipSet.Add($parsedIp.IPAddressToString)
        } else {
            try {
                [Net.Dns]::GetHostAddresses($h) | ForEach-Object { [void]$ipSet.Add($_.IPAddressToString) }
            } catch {}
        }
    }
    foreach ($extra in @($ExtraIps)) {
        if (![string]::IsNullOrWhiteSpace($extra)) { [void]$ipSet.Add($extra.Trim()) }
    }

    $filteredIps = @($ipSet | Where-Object {
        if (!$ExcludeIpv6) { return $true }
        $base = ($_ -split '/')[0]
        $addr = $null
        if ([Net.IPAddress]::TryParse($base, [ref]$addr)) {
            return ($addr.AddressFamily -eq [Net.Sockets.AddressFamily]::InterNetwork)
        }
        return $true
    })

    $result.LeafNodes = @($leafNames)
    $result.Hosts = @($hosts)
    $result.Ips = @($filteredIps)
    $v4Count = @($filteredIps | Where-Object { $_ -notmatch ':' }).Count
    $v6Count = @($filteredIps | Where-Object { $_ -match ':' }).Count

    if ($filteredIps.Count -gt 0) {
        $result.Success = $true
        $result.IpFingerprint = Get-UpstreamIpFingerprint $filteredIps
        $result.MaskedSummary = "Locked $($hosts.Count) host(s) -> $v4Count IPv4 / $v6Count IPv6 (IPs not logged)"
    } else {
        if ([string]::IsNullOrEmpty($result.Error)) {
            $result.Error = if ($result.DirectDetected -and $leafNames.Count -eq 0) {
                'Active GLOBAL outbound resolves to DIRECT/pass instead of a proxy node.'
            } else {
                'No proxy upstream server IPs could be resolved from Clash config.'
            }
        }
        $result.MaskedSummary = "Unavailable ($($result.Error))"
    }
    return $result
}

function Test-MihomoControllerDrift([bool]$PinUpstreamIps, [string]$ExpectedIpFingerprint, [string[]]$ExtraIps, [bool]$ExcludeIpv6, [string]$RequiredTun, [bool]$UseChinese = $true) {
    function DriftText([string]$chinese, [string]$english) {
        if ($UseChinese) { $chinese } else { $english }
    }
    if ($PinUpstreamIps) {
        $res = Get-UpstreamResolution $ExtraIps $ExcludeIpv6 $RequiredTun
        if (!$res.Success) {
            $reason = if ($res.DirectDetected -or $res.Mode -eq 'direct') {
                (DriftText 'Clash 已切换至 DIRECT/直连模式，当前仍由 WFP 锁定阻断直连。请切回 GLOBAL 固定代理节点。' 'Clash is in DIRECT mode. WFP still blocks direct connections. Switch back to a fixed GLOBAL node.')
            } elseif ($res.Mode -and $res.Mode -ne 'global') {
                (DriftText "Clash 模式已变为 $($res.Mode)（非 GLOBAL），与锁定规则冲突。请切回 GLOBAL 或调整选项后应用。" "Clash switched to $($res.Mode), which conflicts with upstream pinning. Switch back to GLOBAL or apply updated settings.")
            } elseif ($res.Error -match 'Fallback|URLTest|LoadBalance|Relay|Smart|Selector') {
                (DriftText 'Clash 上游策略链包含自动/复合组（Fallback/URLTest/LoadBalance/Relay/Smart）或非单一固定节点，请切回纯固定 Selector 链。' 'The upstream chain uses an automatic or composite group, or has no single fixed node. Use a fixed Selector chain.')
            } else {
                (DriftText 'Clash 控制器或上游节点解析异常（核心可能重启或配置变更），请检查后点「应用 / 刷新节点」。' 'Could not resolve the Clash controller or upstream. Check the core, then click Apply or Refresh Node.')
            }
            return [pscustomobject]@{ Drifted = $true; Reason = $reason; ModeConflict = [bool]($res.Mode -and $res.Mode -ne 'global') }
        }
        if ($ExpectedIpFingerprint -and $res.IpFingerprint -ne $ExpectedIpFingerprint) {
            return [pscustomobject]@{
                Drifted = $true
                Reason  = (DriftText '当前固定节点出口 IP 已变化（可能已切换节点或域名解析变更），请点「应用 / 刷新节点」更新放行规则。' 'The fixed upstream IP changed. Click Apply or Refresh Node to update the allow rules.')
            }
        }
        return [pscustomobject]@{ Drifted = $false; Reason = '' }
    }

    try {
        $client = Get-MihomoClientContext
        if (!$client.Pipe -and !$client.Http) {
            return [pscustomobject]@{ Drifted = $true; Reason = (DriftText '未检测到本地 Clash 控制器（核心可能已退出或重启）。' 'Local Clash controller not found. The core may have stopped or restarted.') }
        }
        $cfgRaw = Invoke-LocalMihomoGet $client '/configs'
        if ([string]::IsNullOrWhiteSpace($cfgRaw)) {
            return [pscustomobject]@{ Drifted = $true; Reason = (DriftText 'Clash 控制器未返回当前配置状态。' 'The Clash controller returned no configuration status.') }
        }
        $cfgJson = $cfgRaw | ConvertFrom-Json
        if ($RequiredTun) { Assert-MihomoTun $cfgJson $RequiredTun }
        $mode = if ($null -ne $cfgJson.mode) { "$($cfgJson.mode)".Trim().ToLowerInvariant() } else { '' }
        if ($mode -eq 'direct') {
            return [pscustomobject]@{ Drifted = $true; Reason = (DriftText 'Clash 已切换至 DIRECT 直连模式，直连流量可能不受代理节点约束。' 'Clash switched to DIRECT mode. Direct traffic may bypass the proxy node.') }
        }
        return [pscustomobject]@{ Drifted = $false; Reason = '' }
    } catch {
        return [pscustomobject]@{ Drifted = $true; Reason = (DriftText '无法读取本地 Clash 控制器状态，请检查代理核心是否运行。' 'Could not read the local Clash controller. Check that the proxy core is running.') }
    }
}

function Assert-MihomoTun($Config, [string]$ExpectedAdapter) {
    if (!$Config.tun.enable -or $Config.tun.device -ine $ExpectedAdapter) {
        throw "The active Mihomo controller does not report an enabled TUN named '$ExpectedAdapter'."
    }
}

function Get-PhysicalDhcpServerIps([uint32]$TunIfIndex) {
    $ips = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    # Get-NetIPConfiguration also queries DNS, profiles and addresses for every
    # adapter. Read just its active IPv4 gateways on unambiguous interfaces.
    try {
        $adapters = @(Get-NetAdapter -IncludeHidden -ErrorAction Stop)
        $interfaces = @(Get-NetIPInterface -PolicyStore ActiveStore -ErrorAction Stop)
        $routes = @(Get-NetRoute -AddressFamily IPv4 -PolicyStore ActiveStore -ErrorAction Stop |
            Where-Object DestinationPrefix -eq '0.0.0.0/0')
        $gateways = @(foreach ($route in $routes) {
            $index = $route.InterfaceIndex
            if ($index -eq $TunIfIndex) { continue }
            $alias = $route.InterfaceAlias
            $nic = @($adapters | Where-Object InterfaceIndex -eq $index)
            $bound = @($interfaces | Where-Object InterfaceIndex -eq $index)
            if (!$index -or !$alias -or [Management.Automation.WildcardPattern]::Escape($alias) -cne $alias -or
                $nic.Count -ne 1 -or $nic[0].Hidden -isnot [bool] -or !$bound.Count -or
                @($bound | Where-Object InterfaceAlias -ne $alias).Count -or
                @($interfaces | Where-Object InterfaceAlias -eq $alias).Count -ne $bound.Count -or
                @($routes | Where-Object InterfaceIndex -eq $index).Count -ne 1) { throw 'Ambiguous gateway' }
            if (!$nic[0].Hidden -and $route.NextHop -and $route.NextHop -ne '0.0.0.0') { $route.NextHop }
        })
        foreach ($gw in $gateways) { [void]$ips.Add($gw) }
    } catch {
        # VPN, multiple gateways, alias changes, or query failure: discard all
        # partial results before using the original Windows query.
        $ips.Clear()
        foreach ($cfg in (Get-NetIPConfiguration -ErrorAction SilentlyContinue | Where-Object { $_.InterfaceIndex -ne $TunIfIndex })) {
            if ($cfg.IPv4DefaultGateway -and $cfg.IPv4DefaultGateway.NextHop) {
                $gw = $cfg.IPv4DefaultGateway.NextHop
                if ($gw -ne '0.0.0.0') { [void]$ips.Add($gw) }
            }
        }
    }
    foreach ($nic in (Get-CimInstance Win32_NetworkAdapterConfiguration -Filter 'IPEnabled = True' -ErrorAction SilentlyContinue)) {
        if ($nic.InterfaceIndex -eq $TunIfIndex) { continue }
        if ($nic.DHCPServer) { [void]$ips.Add($nic.DHCPServer) }
    }
    return @($ips)
}

function Get-DiscoveredProxyExecutables {
    $targets = [System.Collections.Generic.List[string]]::new()
    if ($script:ExplicitClashExe) {
        if (![string]::IsNullOrWhiteSpace($ClashExe)) { $targets.Add($ClashExe) }
    } else {
        $programFilesDir = if (![string]::IsNullOrWhiteSpace($ClashExe)) {
            Split-Path -Path $ClashExe -Parent
        } else {
            Join-Path $env:ProgramFiles 'Clash Verge'
        }
        $serviceDir = Join-Path $env:ProgramData 'clash-verge-service\cores'
        $detectedAppDir = Get-ClashAppDataDir
        $candidateList = if ($detectedAppDir -match 'mihomo-party') {
            @(
                (Join-Path $env:LOCALAPPDATA 'Programs\mihomo-party\resources\sidecar\mihomo.exe'),
                (Join-Path $env:LOCALAPPDATA 'Programs\mihomo-party\resources\sidecar\mihomo-alpha.exe'),
                (Join-Path $env:ProgramFiles 'Mihomo Party\resources\sidecar\mihomo.exe')
            )
        } else {
            @(
                $ClashExe,
                (Join-Path $programFilesDir 'verge-mihomo-alpha.exe'),
                (Join-Path $serviceDir 'verge-mihomo.exe'),
                (Join-Path $serviceDir 'verge-mihomo-alpha.exe')
            )
        }
        foreach ($candidate in $candidateList) {
            if (![string]::IsNullOrWhiteSpace($candidate) -and (Test-Path -LiteralPath $candidate)) {
                $targets.Add($candidate)
            }
        }
    }
    if ($script:ExplicitCageExe) {
        if (![string]::IsNullOrWhiteSpace($CageExe)) { $targets.Add($CageExe) }
    } elseif (!$MihomoConfig -and ![string]::IsNullOrWhiteSpace($CageExe) -and (Test-Path -LiteralPath $CageExe)) {
        $targets.Add($CageExe)
    }

    $executables = @($targets | ForEach-Object {
        $item = Get-Item -LiteralPath $_
        if ($item.PSIsContainer -or $item.Name -notmatch '^(?:verge-mihomo(?:-alpha)?|mihomo(?:-windows-[\w.-]+)?|clash-meta)\.exe$') {
            throw "Unexpected proxy executable: $_"
        }
        $item.FullName
    } | Select-Object -Unique)
    if (!$executables) { throw 'At least one proxy executable must be specified.' }
    return $executables
}

function Get-ValidatedTunAdapter([switch]$AllowDisconnected) {
    if ($AllowDisconnected) {
        # A successful inventory can prove absence. A failed query cannot.
        $adapter = Get-NetAdapter -ErrorAction Stop | Where-Object Name -Like $TunAlias
        if ($null -eq $adapter) { return $null }
    } else { $adapter = Get-NetAdapter -Name $TunAlias -ErrorAction Stop }
    if (@($adapter).Count -ne 1 -or $adapter.InterfaceDescription -notmatch '^(Meta|Mihomo|Clash|Wintun)') {
        throw 'Cannot identify a unique Clash TUN adapter.'
    }
    if ($adapter.Status -ne 'Up') {
        if ($AllowDisconnected -and $adapter.Status -eq 'Disconnected') { return $null }
        throw 'Start Clash TUN first and verify the TUN adapter name.'
    }
    $routes = @(Get-NetRoute -InterfaceIndex $adapter.ifIndex -ErrorAction Stop)
    $v4 = @($routes | Where-Object AddressFamily -eq 'IPv4' | ForEach-Object DestinationPrefix)
    $v6 = @($routes | Where-Object AddressFamily -eq 'IPv6' | ForEach-Object DestinationPrefix)
    if (!('0.0.0.0/0' -in $v4 -or ('0.0.0.0/1' -in $v4 -and '128.0.0.0/1' -in $v4) -or
        '::/0' -in $v6 -or ('::/1' -in $v6 -and '8000::/1' -in $v6))) {
        if ($AllowDisconnected) { return $null }
        throw 'The selected TUN does not have a default or split default route.'
    }
    return $adapter
}

function Test-TunReady([switch]$RequireReading) {
    if ($RequireReading) { return ($null -ne (Get-ValidatedTunAdapter -AllowDisconnected)) }
    try { return ($null -ne (Get-ValidatedTunAdapter)) } catch { return $false }
}

function New-KillSwitchOptionsFromSettings([hashtable]$Settings, [uint32]$TunIfIndex) {
    $opts = [KillSwitchOptions]::new()
    $opts.PinUpstreamIps = [bool]$Settings.PinUpstreamIps
    $opts.PacketLayerLock = ([bool]$Settings.PacketLayerLock -and [bool]$Settings.PinUpstreamIps)
    $opts.BlockPhysicalIpv6 = $true
    $opts.AllowLan = [bool]$Settings.AllowLan
    $opts.BlockLanDns53 = $true

    $upstreamSummary = 'Unpinned (all proxy core destinations allowed)'
    $upstreamFingerprint = ''
    if ($opts.PinUpstreamIps) {
        $requiredTun = $TunAlias
        $res = Get-UpstreamResolution $Settings.ExtraAllowedIps $opts.BlockPhysicalIpv6 $requiredTun
        if (!$res.Success) {
            throw "Cannot pin upstream node IPs: $($res.Error)"
        }
        $opts.UpstreamIps = [string[]]$res.Ips
        $upstreamSummary = $res.MaskedSummary
        $upstreamFingerprint = $res.IpFingerprint
    } elseif ($MihomoConfig) {
        $client = Get-MihomoClientContext
        $running = (Invoke-LocalMihomoGet $client '/configs') | ConvertFrom-Json
        Assert-MihomoTun $running $TunAlias
        if ($running.mode -eq 'direct') { throw 'Mihomo is currently in DIRECT mode.' }
    }
    $opts.DhcpServerIps = [string[]](Get-PhysicalDhcpServerIps $TunIfIndex)

    return [pscustomobject]@{
        Options             = $opts
        UpstreamSummary     = $upstreamSummary
        UpstreamFingerprint = $upstreamFingerprint
    }
}

function Get-SublayerAuditSummary([switch]$Chinese, $PendingAudit = $null) {
    try {
        $items = @(
            if ($null -ne $PendingAudit) { $PendingAudit.GetAwaiter().GetResult() }
            else { [ClashKillSwitch]::AuditHighWeightSublayers([ClashKillSwitch]::SwitchSublayerWeight) }
        )
        $conflicts = @($items | Where-Object { !$_.IsKnownGuard -and $_.HardPermitCount -gt 0 })
        $knownGuards = @($items | Where-Object { $_.IsKnownGuard })
        [pscustomobject]@{
            Ok             = ($conflicts.Count -eq 0)
            HighCount      = $items.Count
            ConflictCount  = $conflicts.Count
            KnownGuardSeen = ($knownGuards.Count -gt 0)
            Summary        = if ($conflicts.Count -eq 0) {
                if ($Chinese) {
                    if ($knownGuards.Count -gt 0) { '通过（存在更高优先级的已知防护，无冲突的强制放行规则）' }
                    else { '通过（无更高优先级的强制放行规则）' }
                } elseif ($knownGuards.Count -gt 0) { 'Clean (Claude Guard 0xF100 above; 0 conflicting hard permits)' }
                else { 'Clean (0 higher hard permits)' }
            } else {
                $names = ($conflicts | ForEach-Object { "$($_.Name)(0x$($_.Weight.ToString('X4')))" }) -join ', '
                if ($Chinese) { "警告：发现 $($conflicts.Count) 个优先级更高且含强制放行规则的子层：$names" }
                else { "Warning: $($conflicts.Count) higher hard-permit sublayer(s): $names" }
            }
        }
    } catch {
        [pscustomobject]@{ Ok = $false; HighCount = 0; ConflictCount = 0; KnownGuardSeen = $false; Summary = if ($Chinese) { "巡检失败：$($_.Exception.Message)" } else { "Audit failed: $($_.Exception.Message)" } }
    }
}

function Start-Protection([bool]$Validation, [hashtable]$Settings = $null, [int]$PreferredSlot = -1) {
    if ($null -eq $Settings) { $Settings = Resolve-EffectiveSettings }
    $adapter = Get-ValidatedTunAdapter
    $executables = Get-DiscoveredProxyExecutables
    $built = New-KillSwitchOptionsFromSettings $Settings ([uint32]$adapter.ifIndex)
    $session = [ClashKillSwitch]::Start(
        [uint32]$adapter.ifIndex,
        [string[]]$executables,
        (Join-Path $env:SystemRoot 'System32\svchost.exe'),
        $Validation,
        $built.Options,
        $PreferredSlot
    )
    return [pscustomobject]@{
        Session             = $session
        UpstreamSummary     = $built.UpstreamSummary
        UpstreamFingerprint = $built.UpstreamFingerprint
        Effective           = $Settings
        TunIfIndex          = [uint32]$adapter.ifIndex
    }
}

function Invoke-ProtectionProbe([hashtable]$Settings = $null, [switch]$Chinese) {
    $lock = Enter-NamedMutex 'Global\ClashManualKillSwitch' 'The kill switch is already running.'
    try {
        $trace = 'https://www.cloudflare.com/cdn-cgi/trace'
        function Test-TunHttps {
            & curl.exe -q -4 --noproxy '*' --connect-timeout 2 --max-time 3 --silent --fail $trace | Out-Null
            return $LASTEXITCODE
        }
        $baseline = Test-TunHttps
        if ($baseline -ne 0) {
            if ($Chinese) { throw "基线连接测试失败（退出码 $baseline），保护未开启。" }
            throw "Baseline failed ($baseline). Protection was not activated."
        }
        $started = Start-Protection $false $Settings -1
        try {
            $enabled = Test-TunHttps
        } finally { $started.Session.Dispose() }
        $restored = Test-TunHttps
        if ($Chinese) { "退出码：基线 $baseline，开启保护 $enabled，恢复后 $restored" }
        else { "Baseline=$baseline Enabled=$enabled Restored=$restored | $($started.UpstreamSummary)" }
    } finally {
        Exit-NamedMutex $lock
    }
}

if ($Diagnose) {
    $chinese = [Globalization.CultureInfo]::CurrentUICulture.Name -like 'zh*'
    $summary = Get-ProtectionDiagnosis -Chinese $chinese -ConsoleOnly $true
    if ($Json) { $summary | ConvertTo-Json } else { Format-LocalReport $summary $chinese }
    return
}

if ($Validate) {
    $effective = Resolve-EffectiveSettings
    $started = Start-Protection $true $effective -1
    $started.Session.Dispose()
    $audit = Get-SublayerAuditSummary
    Write-Host "VALIDATED: Windows accepted all configured WFP layers and rolled back. Upstream: $($started.UpstreamSummary). Audit: $($audit.Summary)"
    return
}

if ($Tray) {
    if ($CheckInstallation) {
        # Only build the staged controls. An existing tray must keep its mutex and protection.
        . (Join-Path $PSScriptRoot 'Tray.ps1') -CheckInstallation
        return
    }
    $trayMutex = Enter-NamedMutex 'Global\ClashManualKillSwitchTray' 'The kill switch tray is already running.'
    try {
        . (Join-Path $PSScriptRoot 'Tray.ps1') -AutoEnable:$AutoEnable
    } finally {
        Exit-NamedMutex $trayMutex
    }
    return
}

if ($Probe) {
    Invoke-ProtectionProbe (Resolve-EffectiveSettings)
    return
}

function Test-InteractiveProtectionConsole {
    # The long-running CLI owns a dynamic WFP session. Refuse unattended starts
    # before changing WFP. -Tray, -Probe, -Validate and read-only modes return above.
    if ($Host.Name -ne 'ConsoleHost' -or ![Environment]::UserInteractive -or
        [Console]::IsInputRedirected -or [Console]::IsOutputRedirected) { return $false }
    $argv = [Environment]::GetCommandLineArgs()
    for ($n = 1; $n -lt $argv.Length; $n++) {
        if ($argv[$n] -match '^[-/](f(ile)?|c(ommand)?|e(ncodedcommand)?)$') { break }
        if ($argv[$n] -match '^[-/]noni') { return $false }
        if ($argv[$n] -match '^[-/]w' -and
            $argv[$n+1] -eq 'Hidden') { return $false }
    }
    return $true
}

function Wait-ConsoleHoldRelease([string]$Reason) {
    Write-Host "Activation failed: $Reason" -ForegroundColor Red
    Write-Host 'External traffic is still temporarily blocked. Stop sensitive apps before restoring direct access.' -ForegroundColor Yellow
    Write-Host 'Closing this console or pressing Ctrl+C also ends this temporary block.'
    do {
        $answer = Read-Host 'Type RELEASE to remove the temporary block'
        if ($null -eq $answer) {
            Write-Host 'Console input ended. The temporary block will be removed.' -ForegroundColor Yellow
            return
        }
    } until ($answer.Trim() -ceq 'RELEASE')
}

$activeMutex = Enter-NamedMutex 'Global\ClashManualKillSwitch' 'The kill switch is already running.'
try {
    $effective = Resolve-EffectiveSettings
    $activation = $null
    $started = $null
    try {
        if ($effective.PinUpstreamIps -and $effective.PacketLayerLock) {
            if (!(Test-InteractiveProtectionConsole)) {
                throw 'Strong console protection requires an interactive PowerShell console with attached input and output. No temporary block was installed. Use -Tray for background operation.'
            }
            $activation = [ClashKillSwitch]::HoldForModeTransition($false)
        }
        try {
            $started = Start-Protection $false $effective -1
        } catch {
            if ($activation) { Wait-ConsoleHoldRelease $_.Exception.Message }
            throw
        }
        if ($activation) { $activation.Dispose(); $activation = $null }
        $audit = Get-SublayerAuditSummary
        Write-Host "ACTIVE: TUN $TunAlias (if=$($started.TunIfIndex)) | $($started.UpstreamSummary)"
        Write-Host "Audit: $($audit.Summary)"
        Write-Host 'Keep this window open. Press Enter or close the window to disable.'
        [void](Read-Host)
    } finally {
        try {
            if ($started) { $started.Session.Dispose() }
        } finally {
            if ($activation) { $activation.Dispose() }
        }
        if ($started) { Write-Host 'OFF: The temporary WFP session has ended.' }
    }
} finally {
    Exit-NamedMutex $activeMutex
}
