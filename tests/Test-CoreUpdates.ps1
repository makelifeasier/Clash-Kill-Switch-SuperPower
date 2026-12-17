#Requires -Version 5.1
# Exercise the real verifier with an ephemeral test key. No network or admin rights.
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
. (Join-Path $root 'CoreUpdates.ps1')
. (Join-Path $root 'tools\New-CoreArchive.ps1')
function T($zh,$en){$en}
$script:count=0
function Check($ok,$label){if(!$ok){throw "Failed: $label"}; $script:count++}
function Deny([scriptblock]$body,$label){$denied=$false;try{$null=& $body}catch{$denied=$true};Check $denied $label}
$testKey=[Security.Cryptography.RSACng]::new(3072)
$time=[DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
$archive=[IO.MemoryStream]::new()
$inputStream=[IO.MemoryStream]::new([Text.Encoding]::UTF8.GetBytes('fixture core'))
$expanded=[IO.MemoryStream]::new()
$fixture=Join-Path ([IO.Path]::GetTempPath()) ('ck-core-'+[guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($fixture)
function Make-Catalog($meta){
    $bytes=[Text.Encoding]::UTF8.GetBytes(($meta|ConvertTo-Json -Compress -Depth 4))
    $sig=$testKey.SignData($bytes,[Security.Cryptography.HashAlgorithmName]::SHA256,[Security.Cryptography.RSASignaturePadding]::Pkcs1)
    @{payload=[Convert]::ToBase64String($bytes);signature=[Convert]::ToBase64String($sig)}|ConvertTo-Json -Compress
}
try{
    $a=Write-CoreGzip $inputStream $archive
    $vendor='1'*64
    $entry=@{Verge='2.6.1';Mihomo='1.19.36';Release='1.5.1';Original=$vendor;Managed=$a.Managed;Archive=$a.Archive;Bytes=$a.Bytes}
    $meta=@{schema='clashkill-windows-x64-1';serial=9;issued=$time;expires=($time+7200);entries=@($entry)}
    $catalog=Make-Catalog $meta
    Deny {Read-CoreCatalog $catalog} 'untrusted signer'
    function Get-CoreCatalogKey { [Convert]::ToBase64String($testKey.ExportParameters($false).Modulus) }
    $signed=Read-CoreCatalog $catalog 9
    Check ($signed.entries.Count -eq 1 -and $signed.entries[0].Managed -ceq $entry.Managed) 'valid signature'
    Deny {Read-CoreCatalog $catalog 10} 'replayed sequence'
    $changed=$catalog|ConvertFrom-Json
    $changed.payload=[Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes('{}'))
    Deny {Read-CoreCatalog ($changed|ConvertTo-Json)} 'tampered content'
    Deny {Read-CoreCatalog ('a'*65537)} 'envelope size'
    foreach($value in @(-60,15552001)){
        $bad=$meta.Clone();$bad.expires=$time+$value
        Deny {Read-CoreCatalog (Make-Catalog $bad)} 'stale or excessive validity'
    }
    $bad=$meta.Clone();$bad.entries=@($entry,$entry)
    Deny {Read-CoreCatalog (Make-Catalog $bad)} 'ambiguous version'
    foreach($field in 'Verge','Mihomo','Release','Managed','Original','Archive','Bytes'){
        $b=$entry.Clone();$b[$field]='../../x'
        $bad=$meta.Clone();$bad.entries=@($b)
        Deny {Read-CoreCatalog (Make-Catalog $bad)} "invalid $field"
    }
    Deny {Receive-CoreFile 'http://github.com' $expanded 100} 'insecure scheme'
    Deny {Receive-CoreFile 'https://example.org' $expanded 100} 'foreign host'
    Deny {Receive-CoreFile 'https://github.com:444' $expanded 100} 'wrong port'
    $archive.Position=0
    Expand-ApprovedCore $archive $expanded $entry
    Check ($expanded.Length -eq $inputStream.Length) 'verified gzip payload'
    foreach($field in 'Archive','Managed','Bytes'){
        $corrupt=$entry.Clone(); $corrupt[$field]=0
        $archive.Position=0;$expanded.SetLength(0)
        Deny {Expand-ApprovedCore $archive $expanded $corrupt} "tampered $field"
    }
    $prior=@{Phase='Enabled';Verge='2.5.10';Original='old';Managed='prior'}
    $prefs=@{AutoMaintainCore=$true;AllowCoreUpdates=$false}
    Check (Test-CoreMaintenanceGrant $prior '2.5.10' 'old' 'prior' $prefs) 'legacy grant'
    Check (!(Test-CoreMaintenanceGrant $prior '2.6.0' 'new' 'new' $prefs)) 'no implicit upgrade grant'
    $prefs.AllowCoreUpdates='true'
    Check (!(Test-CoreMaintenanceGrant $prior '2.6.0' 'new' 'new' $prefs)) 'reject malformed grant'
    $prefs.AllowCoreUpdates=$true
    Check (Test-CoreMaintenanceGrant $prior '2.6.0' 'new' 'new' $prefs) 'explicit upgrade grant'
    Check (!(Test-CoreMaintenanceGrant $prior '2.5.9' 'new' 'new' $prefs)) 'older client'
    Check (!(Test-CoreMaintenanceGrant $prior '2.5.10' 'other' 'new' $prefs)) 'same-version vendor change'
    foreach($phase in 'Pending','Restored'){$prior.Phase=$phase;Check (!(Test-CoreMaintenanceGrant $prior '2.6.0' 'new' 'new' $prefs)) "skip $phase"}
    # Local fixture substitutes only the download and production ACL boundary.
    function Test-ProtectedExecutablePath($path,[switch]$RequireTrustedAncestors) { [IO.File]::Exists($path) }
    function Set-ManagedCoreBackupOwner($path){}
    function New-ManagedCoreBackupDirectory($path){[void][IO.Directory]::CreateDirectory($path)}
    $script:catalogText=$catalog
    function Receive-CoreFile($uri,$output,$limit) {
        if($uri -eq 'https://makelifeasier.github.io/mihomo-kill-switch-windows/core-v1.json'){
            $bytes=[Text.Encoding]::UTF8.GetBytes($script:catalogText)
        } elseif($uri -eq 'https://github.com/makelifeasier/mihomo-kill-switch-windows/releases/download/v1.5.1/ClashKill-Mihomo-v1.19.36-win-x64.exe.gz'){
            $bytes=$archive.ToArray()
        }else{throw 'wrong URL'}
        $output.Write($bytes,0,$bytes.Length)
    }
    $paths=@{Store=$fixture}
    $approved=Get-ApprovedCoreEntry $paths '2.6.1' $vendor
    $file=Get-CorePackageFile $paths $approved
    Check ((Get-FileHash -LiteralPath $file).Hash -ceq $entry.Managed) 'signed core cache'
    Deny {Get-ApprovedCoreEntry $paths '2.6.2' $vendor} 'unknown client'
    Deny {Get-ApprovedCoreEntry $paths '2.6.1' ('2'*64)} 'different vendor'
    $meta.serial=10;$script:catalogText=Make-Catalog $meta
    $null=Get-ApprovedCoreEntry $paths '2.6.1' $vendor
    $script:catalogText=$catalog
    Deny {Get-ApprovedCoreEntry $paths '2.6.1' $vendor} 'older signed feed'
    $cached=Get-ApprovedCoreEntry $paths '2.6.1' $vendor -CacheOnly
    Check ((Get-CorePackageFile $paths $cached -CacheOnly) -eq $file) 'staged offline handoff'
    [IO.File]::WriteAllText($file,'bad')
    Deny {Get-CorePackageFile $paths $cached -CacheOnly} 'tampered local binary'
}finally{
    $testKey.Dispose();$archive.Dispose();$expanded.Dispose();$inputStream.Dispose()
    if($file -and $file.StartsWith($fixture+'\')){[IO.File]::Delete($file);[IO.Directory]::Delete((Split-Path -Parent $file))}
    [IO.File]::Delete((Join-Path $fixture 'catalog-v1.json'))
    [IO.Directory]::Delete($fixture)
}
"PASS $script:count signed core update checks"