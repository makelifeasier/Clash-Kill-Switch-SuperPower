#Requires -Version 5.1
# Loaded with CoreUpdates.ps1 only on request. Metadata cannot supply a URL, key, path or command.
function Assert-AppVersion([string]$version) {
    if ($version -cnotmatch '\A(?:0|[1-9][0-9]{0,4})(?:\.(?:0|[1-9][0-9]{0,4})){2}\z' -or
        ([version]$version).Major -gt 65534 -or ([version]$version).Minor -gt 65534 -or
        ([version]$version).Build -gt 65534) { throw 'Invalid stable version.' }
}

function Get-LatestAppRelease {
    $uri = 'https://api.github.com/repos/makelifeasier/Clash-Kill-Switch-SuperPower/releases/latest'
    $release = Invoke-RestMethod -Uri $uri -UseBasicParsing -MaximumRedirection 0 -TimeoutSec 12 -ErrorAction Stop -Headers @{
        'User-Agent' = 'Clash-Kill-Switch-Updater/1'; Accept = 'application/vnd.github+json'
    }
    if ($release.tag_name -isnot [string] -or !$release.tag_name.StartsWith('v') -or
        $release.draft -isnot [bool] -or $release.draft -or $release.prerelease -isnot [bool] -or $release.prerelease) {
        throw 'Invalid stable release.'
    }
    $version = $release.tag_name.Substring(1)
    Assert-AppVersion $version
    $name = "Clash-Kill-Switch-v$version-win-x64-Setup.exe"
    $url = "https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/releases/download/v$version/$name"
    $assets = @($release.assets | Where-Object { $_.name -ceq $name })
    if ($assets.Count -ne 1 -or $assets[0].state -cne 'uploaded' -or $assets[0].browser_download_url -cne $url -or
        $assets[0].digest -isnot [string] -or $assets[0].digest -notmatch '\Asha256:[a-f0-9]{64}\z') {
        throw 'Missing or ambiguous Windows release.'
    }
    [pscustomobject]@{Version=$version; Url=$url; Hash=$assets[0].digest.Substring(7); Size=$assets[0].size}
}

function Read-AppUpdate([string]$envelope, [string]$version) {
    Assert-AppVersion $version
    $doc = Read-VerifiedUpdateEnvelope $envelope
    $now = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
    if ($doc.schema -cne 'clashkill-app-windows-x64-1' -or $doc.version -isnot [string] -or $doc.version -cne $version -or
        ($doc.issued -isnot [int] -and $doc.issued -isnot [long]) -or ($doc.expires -isnot [int] -and $doc.expires -isnot [long]) -or
        $doc.issued -gt ($now+300) -or $doc.expires -le $now -or $doc.expires -le $doc.issued -or $doc.expires -gt ($doc.issued+15552000) -or
        ($doc.size -isnot [int] -and $doc.size -isnot [long]) -or $doc.size -lt 1 -or $doc.size -gt 128MB -or
        $doc.sha256 -isnot [string] -or $doc.sha256 -cnotmatch '\A[0-9A-F]{64}\z') { throw 'Invalid or expired application update.' }
    return $doc
}

function Confirm-AppImage([IO.Stream]$stream, $doc) {
    $stream.Position = 0
    if ($stream.Length -ne $doc.size -or (Get-FileHash -InputStream $stream -Algorithm SHA256).Hash -cne $doc.sha256) {
        throw 'Wrong application image.'
    }
}

function Receive-AppUpdate([string]$current, [string]$version, [hashtable]$transfer) {
    Assert-AppVersion $version
    if ([version]$version -le [version]$current) { throw 'Not an upgrade.' }
    if ($transfer -and $transfer.Cancel) { throw 'Transfer cancelled.' }
    $latest = Get-LatestAppRelease
    if ($latest.Version -cne $version) { throw 'Release changed. Check again.' }
    $meta = [IO.MemoryStream]::new()
    try {
        Receive-CoreFile 'https://makelifeasier.github.io/Clash-Kill-Switch-SuperPower/app-v1.json' $meta 8192
        $signed = [Text.UTF8Encoding]::new($false,$true).GetString($meta.ToArray())
    } finally { $meta.Dispose() }
    $doc = Read-AppUpdate $signed $version
    if ($doc.sha256 -ine $latest.Hash -or $doc.size -ne $latest.Size) { throw 'Unapproved release asset.' }
    $stream = [IO.MemoryStream]::new([int]$doc.size)
    try {
        if ($transfer -and $transfer.Cancel) { throw 'Transfer cancelled.' }
        Receive-CoreFile $latest.Url $stream $doc.size $transfer
        Confirm-AppImage $stream $doc
        # Never leave an installer on disk while waiting for a safe time to apply.
        [pscustomobject]@{Version=$version; Envelope=$signed; Image=$stream.GetBuffer(); Received=[Diagnostics.Stopwatch]::StartNew()}
    } finally { $stream.Dispose() }
}

function Get-AppUpdateDirectory {
    return [Environment]::GetFolderPath([Environment+SpecialFolder]::ProgramFiles)
}

function Invoke-AppSetup([string]$file, [string]$baseDir) {
    $info = [Diagnostics.ProcessStartInfo]::new($file,'--apply-update')
    $info.UseShellExecute = $false
    $info.WorkingDirectory = $baseDir
    $process = [Diagnostics.Process]::Start($info)
    if (!$process) { throw 'Setup did not start.' }
    return $process
}

function Start-VerifiedAppUpdate($package, [string]$current, [string]$root) {
    $doc = Read-AppUpdate $package.Envelope $package.Version
    if ([version]$doc.version -le [version]$current -or $package.Received.Elapsed.TotalMinutes -ge 30) { throw 'Recheck the release.' }
    $installed = Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\MihomoKillSwitch' -ErrorAction Stop
    if (!$root -or $installed.InstallLocation -ine $root -or $installed.DisplayVersion -cne $current -or
        !(Test-ProtectedExecutablePath "$root\Uninstall.exe" -RequireTrustedAncestors)) { throw 'Invalid installed copy.' }
    $baseDir = Get-AppUpdateDirectory
    $dir = Join-Path $baseDir ('ClashKill.Maintenance-' + [guid]::NewGuid().ToString('N'))
    $file = Join-Path $dir 'maintenance.exe'
    if (Test-Path -LiteralPath $dir) { throw 'Unexpected worker directory.' }
    [void][IO.Directory]::CreateDirectory($dir)
    $created = $false
    $process = $null
    try {
        if (!(Test-ProtectedExecutablePath $dir -RequireTrustedAncestors)) { throw 'Untrusted staging folder.' }
        $outFile = [IO.File]::Open($file,'CreateNew','Write','None')
        $created = $true
        try { $outFile.Write($package.Image,0,$package.Image.Length) } finally { $outFile.Dispose() }
        # Deny writes and replacement from the final hash through process creation.
        $lock = [IO.File]::Open($file,'Open','Read','Read')
        try {
            if (!(Test-ProtectedExecutablePath $file -RequireTrustedAncestors)) { throw 'Untrusted setup file.' }
            Confirm-AppImage $lock $doc
            if ([Diagnostics.FileVersionInfo]::GetVersionInfo($file).ProductVersion -cne $doc.version -or
                [Reflection.AssemblyName]::GetAssemblyName($file).Version -ne [version]($doc.version + '.0')) {
                throw 'Unexpected Setup version.'
            }
            $process = Invoke-AppSetup $file $baseDir
            return $process
        } finally { $lock.Dispose() }
    } finally {
        # On success the existing maintenance worker owns its own cleanup.
        if (!$process) {
            if ($created) { [IO.File]::Delete($file) }
            [IO.Directory]::Delete($dir,$false)
        }
    }
}
