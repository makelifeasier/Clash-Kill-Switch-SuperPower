#Requires -Version 5.1
#Requires -PSEdition Desktop
# Offline rehearsal. Only an in-memory test key and simulated network responses.
$ErrorActionPreference = 'Stop'
. (Join-Path (Split-Path -Parent $PSScriptRoot) 'tools\Test-UpdateExpiry.ps1')
$checks = 0
function Assert-ExpiryCase($condition, $label) {
    if (!$condition) { throw "Failed: $label" }
    $script:checks++
}
function Assert-ExpiryRejected([scriptblock]$action, $reason) {
    $failure = ''
    try { $null = & $action } catch { $failure = $_.Exception.Message }
    Assert-ExpiryCase ($failure -like "*$reason*") "expected rejection of $reason"
}
function New-ExpiryFixture($document) {
    $data = [Text.Encoding]::UTF8.GetBytes(($document | ConvertTo-Json -Depth 5 -Compress))
    $signature = $testKey.SignData($data,[Security.Cryptography.HashAlgorithmName]::SHA256,[Security.Cryptography.RSASignaturePadding]::Pkcs1)
    return (@{payload=[Convert]::ToBase64String($data);signature=[Convert]::ToBase64String($signature)} | ConvertTo-Json -Compress)
}
function Get-LatestAppRelease { return $asset }
function Receive-CoreFile([uri]$uri, [IO.Stream]$output, [int]$limit) {
    $name = $uri.Segments[-1]
    if ($uri.AbsolutePath -like '/mihomo-kill-switch-windows/*' -and $feeds.Legacy) { $name = 'Legacy' }
    $bytes = [Text.Encoding]::UTF8.GetBytes($feeds[$name])
    if ($bytes.Length -gt $limit) { throw 'Oversize response.' }
    $output.Write($bytes,0,$bytes.Length)
}
$now = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
$asset = @{Version='1.9.0'; Size=123; Hash=('A'*64)}
$core = @{schema='clashkill-windows-x64-1'; serial=3; issued=($now-86400); expires=($now+3600)
    entries=@(@{Verge='2.6.0'; Mihomo='1.19.35'; Release='1.5.0'; Original=('1'*64); Managed=('2'*64); Archive=('3'*64); Bytes=88})}
$app = @{schema='clashkill-app-windows-x64-1'; version=$asset.Version; issued=$core.issued
    expires=$core.expires; size=$asset.Size; sha256=$asset.Hash}
$testKey = [Security.Cryptography.RSACng]::new(3072)
try {
    $feeds = @{'app-v1.json'=(New-ExpiryFixture $app); 'core-v1.json'=(New-ExpiryFixture $core)}
    Assert-ExpiryRejected { Test-UpdateExpiry -Online } 'core-v1.json*app-v1.json'
    Assert-ExpiryRejected { Test-UpdateExpiry } 'supply both'
    Assert-ExpiryRejected { Test-UpdateExpiry -Online -SiteDirectory '.' } 'supply both'
    function Get-CoreCatalogKey { [Convert]::ToBase64String($testKey.ExportParameters($false).Modulus) }

    # Test boundaries down to the second without changing the machine clock.
    foreach ($pair in @(@(30,0),@(14,30),@(7,14))) {
        $expires = $now+86400*$pair[0]
        Assert-ExpiryCase ((Get-RenewalWindow ($expires+1) $now) -eq $pair[1]) "before $($pair[0]) days"
        Assert-ExpiryCase ((Get-RenewalWindow $expires $now) -eq $pair[0]) "at $($pair[0]) days"
        Assert-ExpiryCase ((Get-RenewalWindow ($expires-1) $now) -eq $pair[0]) "inside $($pair[0]) days"
        foreach ($name in 'core-v1.json','app-v1.json') {
            $meta = if ($name -eq 'core-v1.json') { $core.Clone() } else { $app.Clone() }
            $meta.expires = $expires
            $feeds[$name] = New-ExpiryFixture $meta
        }
        $reports = @(Test-UpdateExpiry -Online)
        Assert-ExpiryCase ($reports.Count -eq 2 -and $reports[0].WarningDays -eq $pair[0] -and
            $reports[1].WarningDays -eq $pair[0]) "both signed documents at $($pair[0]) days"
        "PASS signed renewal alerts at $($pair[0]) days"
    }
    Assert-ExpiryRejected { Get-RenewalWindow $now $now } 'expired'
    $previous = $feeds['core-v1.json']
    $core.serial++
    foreach ($doc in $core,$app) {
        $doc.issued = $now
        $doc.expires = $now+120*86400
    }
    $feeds['core-v1.json'] = New-ExpiryFixture $core
    $feeds['app-v1.json'] = New-ExpiryFixture $app
    $renewed = @(Test-UpdateExpiry -Online)
    Assert-ExpiryCase ($renewed.Count -eq 2 -and $renewed[0].Revision -ceq 'serial 4' -and
        $renewed[1].Revision -ceq 'v1.9.0' -and !($renewed.WarningDays -ne 0)) 'renewed documents'
    Assert-ExpiryRejected { Read-CoreCatalog $previous $core.serial } 'superseded'
    $feeds.Legacy = $previous
    Assert-ExpiryRejected { Test-UpdateExpiry -Online } 'client address or content mismatch'
    $feeds.Remove('Legacy')

    foreach ($name in 'core-v1.json','app-v1.json') {
        $valid = $feeds[$name]
        $doc = if ($name -eq 'core-v1.json') { $core } else { $app }
        $feeds[$name] = if ($name -eq 'core-v1.json') { 'x'*65537 } else { 'x'*8193 }
        Assert-ExpiryRejected { Test-UpdateExpiry -Online } "$name (load metadata)"
        $feeds[$name] = if ($name -eq 'core-v1.json') { $feeds['app-v1.json'] } else { $feeds['core-v1.json'] }
        Assert-ExpiryRejected { Test-UpdateExpiry -Online } $name
        $damaged = $valid | ConvertFrom-Json
        $damaged.signature = [Convert]::ToBase64String([byte[]]::new(384))
        $feeds[$name] = $damaged | ConvertTo-Json -Compress
        Assert-ExpiryRejected { Test-UpdateExpiry -Online } $name
        $past = $doc.Clone()
        $past.issued = $now-86400
        $past.expires = $now-1
        $feeds[$name] = New-ExpiryFixture $past
        Assert-ExpiryRejected { Test-UpdateExpiry -Online } $name
        $feeds[$name] = $valid
    }
    foreach ($field in 'version','size','sha256') {
        $bad = $app.Clone()
        $bad[$field] = @{version='1.9.1';size=124;sha256=('B'*64)}[$field]
        $feeds['app-v1.json'] = New-ExpiryFixture $bad
        Assert-ExpiryRejected { Test-UpdateExpiry -Online } 'app-v1.json'
    }
    $feeds['app-v1.json'] = New-ExpiryFixture $app
    Assert-ExpiryCase (@(Test-UpdateExpiry -Online).Count -eq 2) 'clean retry after failed checks'
    "PASS update renewal and rejection ($checks checks)"
} finally { $testKey.Dispose() }
