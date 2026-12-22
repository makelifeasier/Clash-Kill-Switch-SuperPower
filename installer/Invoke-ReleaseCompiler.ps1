#Requires -Version 5.1
# Use Roslyn only at build time. All released programs still target .NET Framework.
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string[]]$CompilerArguments,
    [Parameter(Mandatory)][string[]]$FrameworkReferences
)

$ErrorActionPreference = 'Stop'
if (![Environment]::Is64BitProcess) { throw 'Build in a 64-bit PowerShell process.' }
$dotnet = Join-Path ([Environment]::GetFolderPath('ProgramFiles')) 'dotnet'
$runtime = '10.0.9'
if ($env:GITHUB_ACTIONS -ceq 'true' -and $env:DOTNET_ROOT) {
    # setup-dotnet may use a clean runner-local installation outside Program Files.
    if ($env:DOTNET_ROOT -notmatch '^[a-z]:\\') { throw 'Expected an absolute local DOTNET_ROOT.' }
    $dotnet = [IO.Path]::GetFullPath($env:DOTNET_ROOT)
}
$hostExe = Join-Path $dotnet 'dotnet.exe'
$shared = Join-Path $dotnet "shared\Microsoft.NETCore.App\$runtime"
$roslyn = Join-Path $dotnet 'sdk\10.0.301\Roslyn\bincore'
foreach ($binary in $hostExe, "$shared\coreclr.dll", "$shared\hostpolicy.dll") {
    $signature = Get-AuthenticodeSignature -LiteralPath $binary
    if ($signature.Status -ne 'Valid' -or $signature.SignerCertificate.Subject -notmatch '(^|, )O=Microsoft Corporation(,|$)') {
        throw "Untrusted .NET build component: $binary"
    }
}
# Lock the compiler, its dependency graph and both C# compiler libraries together.
$pins = @{
    'csc.dll' = 'DB6584E0D66AF6B5C7BBC7CC7C1D75EB47F9B50C8D629C6E537B710BADC172D4'
    'csc.runtimeconfig.json' = 'D431C1B207120DD4B6D1604927AF512F1066EC71D6B184409D975A35386BE535'
    'csc.deps.json' = 'AB5BB6540E4A797535BE72FF52D90975C07FFD804C380A48D6BCE6505A836B7F'
    'Microsoft.CodeAnalysis.dll' = 'A7CFC9F7E4FBA046E2A7C7B08E51193EA7DD3526889EBA8A809323D474CBB51D'
    'Microsoft.CodeAnalysis.CSharp.dll' = '810750A066E378719C1FAD060E2AB9B89E41CFE62FEF5707D78E6E0B2A737616'
}
foreach ($name in $pins.Keys) {
    $file = Join-Path $roslyn $name
    if (!(Test-Path -LiteralPath $file -PathType Leaf) -or
        (Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash -cne $pins[$name]) {
        throw "Missing or unexpected compiler input. Install the Windows x64 .NET SDK 10.0.301 in Program Files. Check $file"
    }
}

$framework = Join-Path ([Environment]::GetFolderPath('Windows')) 'Microsoft.NET\Framework64\v4.0.30319'
$source = (Split-Path -Parent $PSScriptRoot).Replace(',',',,').Replace('=','==')
$fixed = @(
    '/noconfig', '/nostdlib+', '/nologo', '/codepage:65001', '/langversion:5',
    '/deterministic+', '/debug-', '/optimize+', "/pathmap:$source=/_/src"
)
# Resolve every reference explicitly; never pick up a DLL from the current directory.
foreach ($name in @('mscorlib','System','System.Core') + $FrameworkReferences) {
    $fixed += "/r:$framework\$name.dll"
}
& $hostExe exec --roll-forward Disable --fx-version $runtime (Join-Path $roslyn 'csc.dll') @fixed @CompilerArguments
if ($LASTEXITCODE -ne 0) { throw "Release compilation failed with code $LASTEXITCODE." }
