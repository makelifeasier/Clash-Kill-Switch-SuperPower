#Requires -Version 5.1
# Rebuild the Windows binaries independently from identical source and optional
# prebuilt core inputs. Does not run Setup, install services or touch networking.
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$OutputDirectory,
    [string]$ManagedCoreDirectory,
    [string]$ReferenceDirectory
)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$desktop = Join-Path ([Environment]::GetFolderPath('System')) 'WindowsPowerShell\v1.0\powershell.exe'
$OutputDirectory = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutputDirectory)
if (Test-Path -LiteralPath $OutputDirectory) { throw 'Use a fresh output directory.' }
if ($ManagedCoreDirectory) { $ManagedCoreDirectory = (Resolve-Path -LiteralPath $ManagedCoreDirectory).Path }
if ($ReferenceDirectory) { $ReferenceDirectory = (Resolve-Path -LiteralPath $ReferenceDirectory).Path }
Add-Type -AssemblyName System.IO.Compression.FileSystem

# Copy only the declared sources needed by the three managed projects.
$sources = Get-Content -LiteralPath "$root\release\source-files.txt" -Encoding UTF8 | Where-Object {
    $_ -match '^(?:[\w.-]+\.ps1|(?:service|privacy|installer)/[\w.-]+\.(?:ps1|manifest|html|cs))$' -or
    $_ -in 'KillSwitch.cs','MihomoGuard.ico','LICENSE','README.md','README.zh-CN.md','PRIVACY.md',
           'core/MIHOMO-LICENSE.txt','core/MIHOMO-NOTICE.md','release/version.json','tools/Test-ReleaseDocuments.ps1'
}
function Copy-BuildInput([string]$file,[string]$target,[datetime]$stamp) {
    [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($target))
    [IO.File]::Copy($file, $target)
    [IO.File]::SetLastWriteTimeUtc($target, $stamp)
}

function Build-Sample([string]$name, [datetime]$stamp) {
    $dir = Join-Path $OutputDirectory $name
    $src = Join-Path $dir 'src'
    $out = Join-Path $dir 'out'
    foreach ($relative in $sources) {
        Copy-BuildInput (Join-Path $root $relative) (Join-Path $src $relative) $stamp
    }
    $package = @('-OutputDirectory', $out)
    if ($ManagedCoreDirectory) {
        foreach ($item in 'verge-mihomo.exe','managed-core.sha256') {
            Copy-BuildInput "$ManagedCoreDirectory\$item" "$dir\core\$item" $stamp
        }
        $package += @('-ManagedCoreDirectory', "$dir\core")
    }
    Push-Location -LiteralPath $dir
    try {
        & $desktop -NoProfile -NonInteractive -File "$src\service\Build-Service.ps1" -OutputDirectory $out
        if ($LASTEXITCODE) { throw "Service build failed in $name." }
        & $desktop -NoProfile -NonInteractive -File "$src\installer\Build-Package.ps1" @package
        if ($LASTEXITCODE) { throw "Installer build failed in $name." }
    } finally { Pop-Location }
}

function Read-PackageHashes([string]$dir) {
    $result = [ordered]@{}
    foreach ($name in 'MihomoAppGuard.exe','MihomoPrivacy.exe','payload-check.zip','setup-check.exe') {
        $result[$name] = (Get-FileHash -LiteralPath "$dir\$name" -Algorithm SHA256).Hash
    }
    $zip = [IO.Compression.ZipFile]::OpenRead("$dir\payload-check.zip")
    try {
        foreach ($member in $zip.Entries) {
            if ($member.Name -cne $member.FullName -or $member.Name -notmatch '^[\w.-]+$') {
                throw 'Expected a flat payload archive.'
            }
            if ($member.LastWriteTime.DateTime -ne [DateTime]::new(2000,1,1)) { throw "Unexpected timestamp on $($member.Name)." }
            $stream = $member.Open()
            try { $hash = (Get-FileHash -InputStream $stream -Algorithm SHA256).Hash }
            finally { $stream.Dispose() }
            $result.Add("payload/$($member.Name)", $hash)
        }
    } finally { $zip.Dispose() }
    foreach ($exe in 'MihomoAppGuard.exe','MihomoPrivacy.exe') {
        if ($result[$exe] -cne $result["payload/$exe"]) { throw "Different embedded $exe." }
    }
    return $result
}

# A runner-local SDK with invalid input must fail without falling back to another compiler.
function Test-CompilerRejection {
    $actions = $env:GITHUB_ACTIONS
    $envRoot = $env:DOTNET_ROOT
    $sdk = if ($actions -ceq 'true' -and $envRoot) { $envRoot } else { Join-Path ([Environment]::GetFolderPath('ProgramFiles')) 'dotnet' }
    $bad = Join-Path $OutputDirectory 'bad-sdk'
    try {
        $env:GITHUB_ACTIONS = 'true'
        $env:DOTNET_ROOT = $bad
        foreach ($file in 'dotnet.exe','shared\Microsoft.NETCore.App\10.0.9\coreclr.dll','shared\Microsoft.NETCore.App\10.0.9\hostpolicy.dll') {
            $target = Join-Path $bad $file
            [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($target))
            [IO.File]::Copy((Join-Path $sdk $file), $target)
        }
        $dir = Join-Path $bad 'sdk\10.0.301\Roslyn\bincore'
        [void][IO.Directory]::CreateDirectory($dir)
        foreach ($file in 'csc.dll','csc.runtimeconfig.json','csc.deps.json','Microsoft.CodeAnalysis.CSharp.dll','Microsoft.CodeAnalysis.dll') {
            [IO.File]::WriteAllText((Join-Path $dir $file), 'invalid')
        }
        try {
            & "$root\installer\Invoke-ReleaseCompiler.ps1" -FrameworkReferences 'System.Xml' -CompilerArguments '/version'
            throw 'Unexpected compiler fallback.'
        } catch {
            if ($_.Exception.Message -notlike 'Missing or unexpected compiler input.*') { throw }
        }
    } finally {
        $env:GITHUB_ACTIONS = $actions
        $env:DOTNET_ROOT = $envRoot
    }
}

Test-CompilerRejection
$second = 'second, path= ' + [char]0x6D4B + [char]0x8BD5
Build-Sample 'first' ([datetime]::new(2007,1,2,3,4,5))
Build-Sample $second ([datetime]::new(2022,6,7,8,9,10))
$runs = [ordered]@{
    first = Read-PackageHashes "$OutputDirectory\first\out"
    second = Read-PackageHashes "$OutputDirectory\$second\out"
}
if ($ReferenceDirectory) { $runs['reference'] = Read-PackageHashes $ReferenceDirectory }
$runs | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath "$OutputDirectory\hashes.json" -Encoding UTF8
foreach ($name in $runs.Keys) {
    $trial = $runs[$name]
    if ($trial.Count -ne $runs.first.Count) { throw "Unexpected member count for $name." }
    foreach ($file in $runs.first.Keys) {
        if ($trial[$file] -cne $runs.first[$file]) { throw "Different $file for $name. See hashes.json." }
    }
}
"PASS $($runs.Count) Windows package builds matched ($($runs.first.Count - 4) payload entries each). Incorrect compiler rejected."
