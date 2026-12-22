#Requires -Version 5.1
# Ephemeral keys, a local stub executable and an isolated worker directory. No real Setup, registry or network.
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
. "$root\CoreUpdates.ps1"
. "$root\AppUpdates.ps1"
$checks = 0
function Check($ok,[string]$case) {
    if (!$ok) { throw "Failed: $case" }
    $script:checks++
}
function Reject([scriptblock]$action,[string]$case) {
    $rejected = $false
    try { $null = & $action } catch { $rejected = $true }
    Check $rejected $case
}
$dir = Join-Path ([IO.Path]::GetTempPath()) ('ClashKill-UpdateTest-' + [guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($dir)
$stub = Join-Path $dir 'stub.exe'
$key = [Security.Cryptography.RSACng]::new(3072)
function Sign-Fixture($data) {
    $bytes = [Text.Encoding]::UTF8.GetBytes(($data | ConvertTo-Json -Compress))
    $sig = $key.SignData($bytes,[Security.Cryptography.HashAlgorithmName]::SHA256,[Security.Cryptography.RSASignaturePadding]::Pkcs1)
    return (@{payload=[Convert]::ToBase64String($bytes); signature=[Convert]::ToBase64String($sig)} | ConvertTo-Json -Compress)
}
try {
    $code = @'
using System;
using System.Reflection;
[assembly: AssemblyVersion("3.1.2.0")]
[assembly: AssemblyInformationalVersion("3.1.2")]
public static class Fixture {
    public static int Main(string[] args) {
        return args.Length == 1 && args[0] == "--apply-update" ? 42 : 3;
    }
}
'@
    Add-Type -TypeDefinition $code -OutputAssembly $stub -OutputType WindowsApplication
    $image = [IO.File]::ReadAllBytes($stub)
    $now = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
    $hash = (Get-FileHash -LiteralPath $stub).Hash
    $doc = @{schema='clashkill-app-windows-x64-1'; version='3.1.2'; issued=$now; expires=$now+3600; sha256=$hash; size=$image.Length}
    $signed = Sign-Fixture $doc
    Reject { Read-AppUpdate $signed '3.1.2' } 'untrusted signer'
    function Get-CoreCatalogKey { [Convert]::ToBase64String($key.ExportParameters($false).Modulus) }
    Check ((Read-AppUpdate $signed '3.1.2').sha256 -ceq $hash) 'pinned key'
    Reject { Read-CoreCatalog $signed } 'app signature cannot authorize core'
    Reject { Read-AppUpdate $signed '3.1.3' } 'wrong version'
    $changed = $signed | ConvertFrom-Json
    $changed.payload = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes('changed'))
    Reject { Read-AppUpdate ($changed | ConvertTo-Json -Compress) '3.1.2' } 'changed signed metadata'
    foreach ($pair in @(@('expires',($now-1)),@('issued',($now+1200)),@('expires',($now+20000000)),
                        @('schema','clashkill-windows-x64-1'),@('size',0),@('size','128'),@('size',129MB),
                        @('sha256','abc'),@('issued','0'))) {
        $bad = $doc.Clone()
        $bad[$pair[0]] = $pair[1]
        Reject { Read-AppUpdate (Sign-Fixture $bad) '3.1.2' } "invalid $($pair[0])"
    }
    foreach ($version in @('1.2','v1.2.3','99999.1.2','01.1.2','1.2.3-rc','1.2.3/../exe','1.2.3.0')) {
        Reject { Assert-AppVersion $version } "invalid version $version"
    }
    $name = 'Clash-Kill-Switch-v3.1.2-win-x64-Setup.exe'
    $url = "https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower/releases/download/v3.1.2/$name"
    $asset = @{name=$name;state='uploaded';browser_download_url=$url;digest="sha256:$hash";size=$image.Length}
    $rel = @{tag_name='v3.1.2';draft=$false;prerelease=$false;assets=@($asset)}
    function Invoke-RestMethod { $rel }
    foreach ($flag in 'prerelease','draft') {
        $rel[$flag] = $true
        Reject { Get-LatestAppRelease } $flag
        $rel[$flag] = $false
    }
    $rel.assets = @($asset,$asset)
    Reject { Get-LatestAppRelease } 'ambiguous release'
    $rel.assets = @($asset)
    $asset.browser_download_url = 'https://example.invalid/setup.exe'
    Reject { Get-LatestAppRelease } 'foreign URL'
    $asset.browser_download_url = $url
    $net = @{assetRequests=0; content=$image}
    function Receive-CoreFile([uri]$uri, [IO.Stream]$output, [int]$limit) {
        if ($uri.AbsoluteUri -ceq 'https://makelifeasier.github.io/Clash-Kill-Switch-SuperPower/app-v1.json') {
            $bytes = [Text.Encoding]::UTF8.GetBytes($signed)
        } elseif ($uri.AbsoluteUri -ceq $url) {
            $net.assetRequests++
            $bytes = $net.content
        } else { throw 'Unknown URI' }
        if ($bytes.Length -gt $limit) { throw 'Oversize response' }
        $output.Write($bytes,0,$bytes.Length)
    }
    Reject { Receive-AppUpdate '3.1.0' '3.1.2' @{Cancel=$true} } 'cancel before download'
    Reject { Receive-AppUpdate '3.1.2' '3.1.2' } 'same version'
    Reject { Receive-AppUpdate '3.1.3' '3.1.2' } 'downgrade'
    Reject { Receive-AppUpdate '3.1.0' '3.1.1' } 'release replaced after consent'
    $asset.digest = 'sha256:'+('A'*64)
    Reject { Receive-AppUpdate '3.1.0' '3.1.2' } 'wrong GitHub digest'
    $asset.digest = "sha256:$hash"
    Check ($net.assetRequests -eq 0) 'reject before download'
    $net.content = [byte[]](1,2)
    Reject { Receive-AppUpdate '3.1.0' '3.1.2' } 'truncated'
    $net.content = $image.Clone()
    $net.content[1] = $net.content[1] -bxor 1
    Reject { Receive-AppUpdate '3.1.0' '3.1.2' } 'corruption in transit'
    $net.content = $image
    $valid = Receive-AppUpdate '3.1.0' '3.1.2'
    Check ($valid.Image.Length -eq $image.Length) 'verified image'
    $receipt = @{InstallLocation=$dir;DisplayVersion='3.1.0'}
    $safe = $true
    $badWorker = $false
    function Get-ItemProperty { $receipt }
    function Get-AppUpdateDirectory { $script:dir }
    function Test-ProtectedExecutablePath($path,[switch]$RequireTrustedAncestors) {
        if ($badWorker -and $path.EndsWith('maintenance.exe')) { return $false }
        return $safe -and $RequireTrustedAncestors -and $path.StartsWith($script:dir+'\')
    }
    Reject { Start-VerifiedAppUpdate $valid '3.1.0' 'changed' } 'wrong receipt'
    $safe = $false
    Reject { Start-VerifiedAppUpdate $valid '3.1.0' $dir } 'untrusted path'
    $safe = $true
    $badWorker = $true
    Reject { Start-VerifiedAppUpdate $valid '3.1.0' $dir } 'untrusted worker file'
    $badWorker = $false
    $elapsed = $valid.Received
    $valid.Received = @{Elapsed=[TimeSpan]::FromMinutes(31)}
    Reject { Start-VerifiedAppUpdate $valid '3.1.0' $dir } 'expired held download'
    $valid.Received = $elapsed
    $valid.Image[0] = $valid.Image[0] -bxor 1
    Reject { Start-VerifiedAppUpdate $valid '3.1.0' $dir } 'staged file changed'
    Check ([IO.Directory]::GetDirectories($dir).Length -eq 0) 'failed worker cleaned'
    $valid.Image[0] = $valid.Image[0] -bxor 1
    $bad = $doc.Clone()
    $bad.version = '3.1.3'
    $wrong = [pscustomobject]@{Image=$valid.Image; Version=$bad.version; Envelope=(Sign-Fixture $bad); Received=$valid.Received}
    Reject { Start-VerifiedAppUpdate $wrong '3.1.0' $dir } 'executable metadata mismatch'
    $p = Start-VerifiedAppUpdate $valid '3.1.0' $dir
    try { Check ($p.WaitForExit(5000) -and $p.ExitCode -eq 42) 'only expected stub and argument executed' }
    finally { $p.Dispose() }
} finally {
    $key.Dispose()
    foreach ($child in [IO.Directory]::GetDirectories($dir)) {
        if ([IO.Path]::GetFileName($child) -cnotmatch '^ClashKill\.Maintenance-[a-f0-9]{32}$') { throw 'Unexpected test directory' }
        [IO.File]::Delete((Join-Path $child 'maintenance.exe'))
        [IO.Directory]::Delete($child,$false)
    }
    [IO.File]::Delete($stub)
    [IO.Directory]::Delete($dir,$false)
}
"PASS $checks signed application update checks"
