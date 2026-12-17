#Requires -Version 5.1
# Maintainer-only step after manual review and VM acceptance. Never run from CI.
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Entries,
    [Parameter(Mandatory)][string]$OutputFile,
    [Parameter(Mandatory)][ValidateRange(1,2147483647)][int]$Serial,
    [string]$PreviousCatalog,
    [ValidateRange(1,180)][int]$LifetimeDays=120
)
$ErrorActionPreference='Stop'
. (Join-Path (Split-Path -Parent $PSScriptRoot) 'CoreUpdates.ps1')
if ($Serial -gt 1 -and !$PreviousCatalog) { throw 'Supply the previous published catalog.' }
if ($PreviousCatalog) {
    $last=Read-CoreCatalog ([IO.File]::ReadAllText((Resolve-Path -LiteralPath $PreviousCatalog).Path)) -Historical
    if ($Serial -le $last.serial) { throw 'Increment the catalog serial.' }
}
$parsed=Get-Content -Raw -LiteralPath $Entries -Encoding UTF8 | ConvertFrom-Json
$list=@($parsed)
if (!$list.Count) { throw 'Empty manifest.' }
$now=[DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
$doc=[ordered]@{schema='clashkill-windows-x64-1';serial=$Serial;issued=$now;expires=$now+86400*$LifetimeDays;entries=$list}
$data=[Text.Encoding]::UTF8.GetBytes(($doc|ConvertTo-Json -Depth 4 -Compress))
$key=[Security.Cryptography.CngKey]::Open('ClashKill.CoreUpdates.v1')
$rsa=[Security.Cryptography.RSACng]::new($key)
try {
    if ([Convert]::ToBase64String($rsa.ExportParameters($false).Modulus) -cne (Get-CoreCatalogKey)) { throw 'Unexpected signer.' }
    $sig=$rsa.SignData($data,[Security.Cryptography.HashAlgorithmName]::SHA256,[Security.Cryptography.RSASignaturePadding]::Pkcs1)
} finally { $rsa.Dispose(); $key.Dispose() }
$envelope=[ordered]@{payload=[Convert]::ToBase64String($data);signature=[Convert]::ToBase64String($sig)}|ConvertTo-Json -Compress
$null=Read-CoreCatalog $envelope $Serial
$dest=$ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutputFile)
if ([IO.File]::Exists($dest)) { throw 'Refusing to replace an existing catalog.' }
[IO.File]::WriteAllText($dest,$envelope,[Text.Encoding]::ASCII)
Get-FileHash -LiteralPath $dest