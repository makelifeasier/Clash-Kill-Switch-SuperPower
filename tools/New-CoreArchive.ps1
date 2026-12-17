#Requires -Version 5.1
# Produce a single gzip member. Publish or sign only after independent review.
[CmdletBinding()]
param(
    [string]$CorePath,
    [ValidatePattern('\A(?:0|[1-9][0-9]{0,4})(?:\.(?:0|[1-9][0-9]{0,4})){2}\z')][string]$Mihomo,
    [string]$OutputDirectory
)

$ErrorActionPreference = 'Stop'
function Write-CoreGzip([IO.Stream]$Source, [IO.Stream]$Target) {
    if ($Source.Length -le 0 -or $Source.Length -gt 192MB -or $Source.Position -or $Target.Length) {
        throw 'Unexpected input size or non-empty output stream.'
    }
    $managed = (Get-FileHash -InputStream $Source -Algorithm SHA256).Hash
    $Source.Position = 0
    $gzip = [IO.Compression.GZipStream]::new($Target, [IO.Compression.CompressionLevel]::Optimal, $true)
    try { $Source.CopyTo($gzip) } finally { $gzip.Dispose() }
    $Target.Flush()
    if ($Target.Length -gt 128MB) { throw 'Core archive exceeds the updater limit.' }
    $Target.Position = 0
    [pscustomobject]@{
        Managed = $managed
        Archive = (Get-FileHash -InputStream $Target -Algorithm SHA256).Hash
        Bytes = [int]$Target.Length
    }
}

if ($MyInvocation.InvocationName -eq '.') { return }
if (!$CorePath -or !$Mihomo -or !$OutputDirectory) { throw 'Pass -CorePath, -Mihomo and -OutputDirectory.' }
$core = Get-Item -LiteralPath $CorePath
if ($core.PSIsContainer -or $core.Attributes -band [IO.FileAttributes]::ReparsePoint) {
    throw 'Expected a regular managed core file.'
}
$out = (New-Item -ItemType Directory -Path $OutputDirectory -Force).FullName
$destination = Join-Path $out "ClashKill-Mihomo-v$Mihomo-win-x64.exe.gz"
$inputFile = [IO.File]::OpenRead($core.FullName)
try {
    $outputFile = [IO.File]::Open($destination, 'CreateNew', 'ReadWrite', 'None')
    try { $result = Write-CoreGzip $inputFile $outputFile } finally { $outputFile.Dispose() }
} finally { $inputFile.Dispose() }
[pscustomobject]@{
    Mihomo = $Mihomo
    Path = $destination
    Managed = $result.Managed
    Archive = $result.Archive
    Bytes = $result.Bytes
}
