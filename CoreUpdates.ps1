# The catalog is data only. No remote command, destination, host or public key is accepted.
function Get-CoreCatalogKey {
    return '1yU9GweT8TrNlMhpUx2w9Pjuar6YVQ1qbpiJRGFrulTrAAoaLA58PcZAwkCtlyhRXsBGT7IUEK6T4lGUJrggG/IxEOTwaig0XKj9BI82hvGvxSoNCCIEse9ZwLU49yZYttli2sp89QMlCAO8WsacAJoIrd5HTFCyTmISkhxtQwfVeMVXdGUMfMmPnA8zjPNYIRedElJoKVa2kw6ABToq28urM83lphF8GnzPJ/mXkkGy09T8bX+1+rPhTgkAzBEDwaElwD/HdYJ4uERhESrlXAdERsVrQ4ZvLYYDzQrssOtvMQC21Ab+8rVUmxNNcpcf99fFKwCNee7/vba/oTidzgWerTOdibHCDot1GtuuiaObLgjkPkr6BWbw6ydgDZPoL+0Zwjf3lkyaTGErq4D3ovARecc94pkpjH33+9A3iFs/z2M1xU6GMsBgJIYXU7QKi+fh0/AgCUzqGPKFpfsp4sX/jfqw0hZRbn286Vi28x6SZQZ2jK51WeZSLjCGMu1p'
}

# Only authenticate bytes here. Each caller accepts its own signed schema and lifetime.
function Read-VerifiedUpdateEnvelope([string]$envelope) {
    if (!$envelope -or $envelope.Length -gt 65536) { throw 'Invalid update metadata size.' }
    $outer = $envelope | ConvertFrom-Json -ErrorAction Stop
    if ($outer.payload -isnot [string] -or $outer.signature -isnot [string]) { throw 'Missing update signature.' }
    $payload = [Convert]::FromBase64String($outer.payload)
    $signature = [Convert]::FromBase64String($outer.signature)
    $rsa = [Security.Cryptography.RSACng]::new()
    try {
        $pk = [Security.Cryptography.RSAParameters]::new()
        $pk.Modulus = [Convert]::FromBase64String((Get-CoreCatalogKey))
        $pk.Exponent = [byte[]](1,0,1)
        $rsa.ImportParameters($pk)
        if ($rsa.KeySize -ne 3072 -or !$rsa.VerifyData($payload,$signature,[Security.Cryptography.HashAlgorithmName]::SHA256,[Security.Cryptography.RSASignaturePadding]::Pkcs1)) {
            throw 'Invalid update signature.'
        }
    } finally { $rsa.Dispose() }
    $doc = [Text.UTF8Encoding]::new($false,$true).GetString($payload) | ConvertFrom-Json -ErrorAction Stop
    if ($doc -isnot [pscustomobject] -or $doc.schema -isnot [string]) { throw 'Invalid update document.' }
    return $doc
}

function Read-CoreCatalog([string]$envelope, [long]$minimum = 1, [switch]$Historical) {
    $doc = Read-VerifiedUpdateEnvelope $envelope
    $now = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
    if ($doc.schema -cne 'clashkill-windows-x64-1' -or $doc.serial -isnot [int] -or $doc.serial -lt $minimum -or
        ($doc.issued -isnot [int] -and $doc.issued -isnot [long]) -or ($doc.expires -isnot [int] -and $doc.expires -isnot [long]) -or
        $doc.issued -gt ($now+300) -or $doc.expires -le $doc.issued -or $doc.expires -gt ($doc.issued+15552000) -or
        (!$Historical -and $doc.expires -le $now) -or $doc.entries -isnot [array] -or $doc.entries.Count -gt 64) {
        throw 'Expired, unsupported or superseded core catalog.'
    }
    $seen = @{}
    foreach ($entry in $doc.entries) {
        foreach ($field in 'Verge','Mihomo','Release') {
            if ($entry.$field -isnot [string] -or $entry.$field -cnotmatch '\A(?:0|[1-9][0-9]{0,4})\.(?:0|[1-9][0-9]{0,4})\.(?:0|[1-9][0-9]{0,4})\z') { throw 'Bad core catalog version.' }
        }
        foreach ($field in 'Original','Managed','Archive') {
            if ($entry.$field -isnot [string] -or $entry.$field -cnotmatch '\A[A-F0-9]{64}\z') { throw 'Bad core catalog digest.' }
        }
        if ($entry.Bytes -isnot [int] -or $entry.Bytes -le 0 -or $entry.Bytes -gt 128MB -or
            $entry.Managed -ceq $entry.Original -or $seen.ContainsKey($entry.Verge)) { throw 'Ambiguous core catalog.' }
        $seen[$entry.Verge] = $true
    }
    return $doc
}

function Receive-CoreFile([uri]$uri, [IO.Stream]$output, [int]$limit, [hashtable]$transfer) {
    $clock = [Diagnostics.Stopwatch]::StartNew()
    # A user-initiated installer transfer can take longer than the smaller core archives.
    # Keep the connect/read timeouts, byte limit and cancellation independent of the overall cap.
    $deadlineSeconds = if ($transfer) { 1800 } else { 420 }
    $allowed = @('makelifeasier.github.io','github.com','release-assets.githubusercontent.com','objects.githubusercontent.com')
    for ($i=0; $i -lt 4; $i++) {
        if (!$uri.IsAbsoluteUri -or $uri.Scheme -cne 'https' -or $uri.Port -ne 443 -or $uri.UserInfo -or $uri.Host -notin $allowed) { throw 'Unapproved core download host.' }
        if ($transfer -and $transfer.Cancel) { throw 'Transfer cancelled.' }
        $req = [Net.HttpWebRequest]::Create($uri)
        $req.AllowAutoRedirect = $false
        $req.Timeout = 15000
        $req.ReadWriteTimeout = 20000
        $req.UserAgent = if ($transfer) { 'ClashKill-AppUpdater/1' } else { 'ClashKill-CoreUpdater/1' }
        $req.AutomaticDecompression = [Net.DecompressionMethods]::None
        $response = $req.GetResponse()
        try {
            if ([int]$response.StatusCode -in 301,302,303,307,308) {
                $uri = [uri]::new($uri,[string]$response.Headers['Location'])
                continue
            }
            if ([int]$response.StatusCode -ne 200 -or $response.ContentLength -gt $limit) { throw 'Unexpected core response.' }
            $stream = $response.GetResponseStream()
            $buf = [byte[]]::new(65536)
            while (($n = $stream.Read($buf,0,$buf.Length)) -gt 0) {
                if (($output.Length+$n) -gt $limit -or $clock.Elapsed.TotalSeconds -gt $deadlineSeconds) { throw 'Update exceeded its limit.' }
                if ($transfer -and $transfer.Cancel) { throw 'Transfer cancelled.' }
                $output.Write($buf,0,$n)
                if ($transfer) { $transfer.Percent = [int][Math]::Floor(100.0*$output.Length/$limit) }
            }
            $output.Flush()
            return
        } finally { $response.Dispose() }
    }
    throw 'Too many core redirects.'
}

function Write-CoreApprovalFile([string]$path,[string]$text) {
    $parent = Split-Path -Parent $path
    New-ManagedCoreBackupDirectory $parent
    $temp = Join-Path $parent ([guid]::NewGuid().ToString('N') + '.tmp')
    try {
        [IO.File]::WriteAllText($temp,$text,[Text.UTF8Encoding]::new($false))
        Set-ManagedCoreBackupOwner $temp
        if (Test-Path -LiteralPath $path) {
            if (!(Test-ProtectedExecutablePath $path -RequireTrustedAncestors)) { throw 'Untrusted update metadata.' }
            [IO.File]::Replace($temp,$path,($temp+'.previous'))
            [IO.File]::Delete($temp+'.previous')
        } else { [IO.File]::Move($temp,$path) }
    } finally { if ([IO.File]::Exists($temp)) { [IO.File]::Delete($temp) } }
}

function Get-ApprovedCoreEntry($paths,[string]$version,[string]$vendor,[switch]$CacheOnly) {
    $cache = Join-Path $paths.Store 'catalog-v1.json'
    $old = $null
    $serial = 1
    if (Test-Path -LiteralPath $cache) {
        if (!(Test-ProtectedExecutablePath $cache -RequireTrustedAncestors) -or (Get-Item -LiteralPath $cache).Length -gt 65536) { throw 'Invalid local catalog.' }
        $previousText = [IO.File]::ReadAllText($cache)
        $old = Read-CoreCatalog $previousText -Historical
        $serial = $old.serial
    }
    if ($CacheOnly) {
        if (!$old) { throw 'No cached approval. Check for a compatible core first.' }
        $catalog = Read-CoreCatalog $previousText $serial
    } else {
        $buffer = [IO.MemoryStream]::new()
        try {
            Receive-CoreFile 'https://makelifeasier.github.io/mihomo-kill-switch-windows/core-v1.json' $buffer 65536
            $raw = [Text.UTF8Encoding]::new($false,$true).GetString($buffer.ToArray())
        } finally { $buffer.Dispose() }
        $catalog = Read-CoreCatalog $raw $serial
        if ($old -and $catalog.serial -eq $serial -and ($previousText | ConvertFrom-Json).payload -cne ($raw | ConvertFrom-Json).payload) {
            throw 'Conflicting catalog sequence.'
        }
        if (!$old -or $serial -lt $catalog.serial) { Write-CoreApprovalFile $cache $raw }
    }
    $entry = @($catalog.entries | Where-Object { $_.Verge -ceq $version -and $_.Original -ceq $vendor })
    if ($entry.Count -ne 1) { throw (T '此版本暂无已验证的配套核心。保留当前核心，等待兼容更新。' 'No approved package for this build. The existing core was kept.') }
    return $entry[0]
}

function Expand-ApprovedCore([IO.Stream]$archive,[IO.Stream]$output,$entry) {
    if ($archive.Length -ne $entry.Bytes -or (Get-FileHash -InputStream $archive).Hash -cne $entry.Archive) { throw 'Core download failed verification.' }
    $archive.Position = 0
    $zip = [IO.Compression.GZipStream]::new($archive,[IO.Compression.CompressionMode]::Decompress,$true)
    try {
        $buf = [byte[]]::new(65536)
        while (($n=$zip.Read($buf,0,$buf.Length)) -gt 0) {
            if ($output.Length+$n -gt 192MB) { throw 'Managed core is too large.' }
            $output.Write($buf,0,$n)
        }
    } finally { $zip.Dispose() }
    $output.Flush()
    $output.Position = 0
    if ((Get-FileHash -InputStream $output).Hash -cne $entry.Managed) { throw 'Decompressed core failed verification.' }
}

function Get-CorePackageFile($paths,$entry,[switch]$CacheOnly) {
    New-ManagedCoreBackupDirectory $paths.Store
    $dir = Join-Path $paths.Store ('core-'+$entry.Managed)
    New-ManagedCoreBackupDirectory $dir
    $dest = Join-Path $dir 'verge-mihomo.exe'
    if (!(Test-Path -LiteralPath $dest)) {
        if ($CacheOnly) { throw 'Core not staged. Check for a compatible core first.' }
        $temp = Join-Path $dir ([guid]::NewGuid().ToString('N')+'.tmp')
        $url = 'https://github.com/makelifeasier/mihomo-kill-switch-windows/releases/download/v{0}/ClashKill-Mihomo-v{1}-win-x64.exe.gz' -f $entry.Release,$entry.Mihomo
        $buffer = [IO.MemoryStream]::new()
        try {
            Receive-CoreFile $url $buffer $entry.Bytes
            $buffer.Position = 0
            $file = [IO.File]::Open($temp,'CreateNew','ReadWrite','None')
            try { Expand-ApprovedCore $buffer $file $entry } finally { $file.Dispose() }
            Set-ManagedCoreBackupOwner $temp
            [IO.File]::Move($temp,$dest)
        } finally {
            $buffer.Dispose()
            if ([IO.File]::Exists($temp)) { [IO.File]::Delete($temp) }
        }
    }
    if (!(Test-ProtectedExecutablePath $dest -RequireTrustedAncestors) -or (Get-FileHash -LiteralPath $dest).Hash -cne $entry.Managed) { throw 'Invalid cached core.' }
    return $dest
}

# Same Verge version, different bundled interlock. Do not grant general same-version swaps.
function Test-InterlockUpgradeSource([string]$version,[string]$vendor,[string]$previous) {
    return ($version -ceq '2.6.0' -and
        $vendor -ceq 'AB30F18DBE4DAA7923CE119287E6493C190A63EB18CA12ECBC00AB2549AE7A89' -and
        $previous -ceq '3FA902B62FDBADB5EC07E117EA5CC3831FAAE945A023D67024A602886B82790D')
}

function Test-InterlockUpgradePair([string]$version,[string]$vendor,[string]$previous,[string]$target) {
    return ((Test-InterlockUpgradeSource $version $vendor $previous) -and
        $target -ieq 'B8F0BEB054AD9871D500DD065DE346F129D0EBE792546EDF9896A28894F54536')
}

function Test-BundledCoreMigration($prior,[string]$version,[string]$vendor,[string]$target) {
    return ($prior -and $prior.Phase -ceq 'Enabled' -and $prior.Verge -ceq $version -and
        $prior.Original -ceq $vendor -and (Test-InterlockUpgradePair $version $vendor $prior.Managed $target))
}

# A valid cached selection for the predecessor must not mask the new bundle.
# Keep the active controller bound to its real image until the verified handoff.
function Get-ManagedCoreUpdateTarget($prior) {
    $selected = Get-InstalledModeProtectionCore
    if ($prior -and $prior.Phase -ceq 'Enabled' -and $prior.Managed -ieq $selected.Hash -and
        (Test-InterlockUpgradeSource $prior.Verge $prior.Original $prior.Managed)) {
        $bundle = Get-InstalledModeProtectionCore -Bundled
        if (Test-BundledCoreMigration $prior $prior.Verge $prior.Original $bundle.Hash) { return $bundle }
    }
    return $selected
}

function Test-CoreMaintenanceGrant($prior,[string]$version,[string]$vendor,[string]$hash,$prefs) {
    if (!$prior -or $prior.Phase -cne 'Enabled' -or $prefs.AutoMaintainCore -isnot [bool] -or !$prefs.AutoMaintainCore) { return $false }
    if ($prior.Verge -ceq $version -and $prior.Original -ceq $vendor -and $prior.Managed -ieq $hash) { return $true }
    if ($prefs.AllowCoreUpdates -isnot [bool] -or !$prefs.AllowCoreUpdates) { return $false }
    return ([version]$version -gt [version]$prior.Verge -or (Test-BundledCoreMigration $prior $version $vendor $hash))
}

function Resolve-ManagedCorePackage($paths,$base,[string]$vendor,[switch]$CacheOnly) {
    # Shipped support remains available during a network outage. New builds
    # require both an exact vendor match and a signature by the update key.
    $version = $base.Version
    if ($version -ceq '2.6.0' -and $vendor -ceq 'AB30F18DBE4DAA7923CE119287E6493C190A63EB18CA12ECBC00AB2549AE7A89') {
        $approved = Get-InstalledModeProtectionCore -Bundled
        $approved.Mihomo = '1.19.35'
        $approved.Bundled = $true
    } else {
        $entry = Get-ApprovedCoreEntry $paths $version $vendor -CacheOnly:$CacheOnly
        $approved = @{ Path=(Get-CorePackageFile $paths $entry -CacheOnly:$CacheOnly); Hash=$entry.Managed; Mihomo=$entry.Mihomo; Bundled=$false }
    }
    if ([version]$approved.Mihomo -lt [version]'1.19.35' -and $version -ne '2.5.10') { throw 'Refusing a downgrade.' }
    $text = & $paths.Original -v
    if ($LASTEXITCODE -ne 0 -or ($text -join ' ') -notmatch ('\bv'+[regex]::Escape($approved.Mihomo)+'(?=\s|$)')) { throw 'The original core version did not match the approved build.' }
    return $approved
}

function Reset-ManagedCoreApproval($paths) {
    $selected = Join-Path $paths.Store 'approved.sha256'
    if (Test-Path -LiteralPath $selected) {
        if (!(Test-ProtectedExecutablePath $selected -RequireTrustedAncestors)) { throw 'Untrusted core selection.' }
        [IO.File]::Delete($selected)
    }
}

function Select-ManagedCoreApproval($paths,$approved) {
    if ((Get-FileHash -LiteralPath $approved.Path).Hash -ine $approved.Hash) { throw 'Managed core changed before selection.' }
    $selected = Join-Path $paths.Store 'approved.sha256'
    if ($approved.Bundled) {
        Reset-ManagedCoreApproval $paths
    } else {
        Write-CoreApprovalFile $selected $approved.Hash
    }
    if ((Get-InstalledModeProtectionCore).Hash -ine $approved.Hash) { throw 'Core selection failed.' }
}
