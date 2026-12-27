#Requires -Version 5.1
# Read-only input checks. Does not create a child process, job, account or WFP session.
[CmdletBinding()]
param([Parameter(Mandatory)][string]$ServiceAssembly)
$ErrorActionPreference = 'Stop'
$assembly = [Reflection.Assembly]::Load([IO.File]::ReadAllBytes((Resolve-Path -LiteralPath $ServiceAssembly).Path))
$type = $assembly.GetType('MihomoAppGuard.IsolatedLaunch', $true)
$flags = [Reflection.BindingFlags]'NonPublic, Static'
$validate = $type.GetMethod('ValidateInput', $flags)
$verify = $type.GetMethod('VerifyImage', $flags)
$caller = $type.GetMethod('VerifyCaller', $flags)
[string]$path = Join-Path ([Environment]::SystemDirectory) 'whoami.exe'
[string]$hash = (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash
$script:checks = 0
function Assert-LaunchDenied([Reflection.MethodInfo]$Method, [object[]]$Inputs, [type]$ErrorType) {
    try { $Method.Invoke($null, $Inputs) }
    catch {
        if (!$ErrorType.IsInstanceOfType($_.Exception.GetBaseException())) { throw }
        $script:checks++
        return
    }
    throw "Unexpected acceptance by $($Method.Name)"
}
$validate.Invoke($null, @($path, $hash))
foreach ($bad in @('relative.exe', 'C:relative.exe', '\\server\share\test.exe', '\\?\C:\test.exe',
    'C:\a\..\b.exe', 'C:/a.exe', 'C:\test.exe:stream.exe', 'C:\test.cmd', 'C:\test.exe --other')) {
    Assert-LaunchDenied $validate @($bad, $hash) ([ArgumentException])
}
foreach ($bad in @('', ('A' * 63), ('a' * 65), ('g' * 64))) {
    Assert-LaunchDenied $validate @($path, $bad) ([ArgumentException])
}
Assert-LaunchDenied $caller @('S-1-0-0') ([UnauthorizedAccessException])
$file = [IO.File]::OpenRead($path)
try {
    $verify.Invoke($null, @($file, $path, $hash))
    Assert-LaunchDenied $verify @($file, $path, ('0' * 64)) ([UnauthorizedAccessException])
    Assert-LaunchDenied $verify @($file, ([IO.Path]::Combine([Environment]::SystemDirectory, 'cmd.exe')), $hash) ([UnauthorizedAccessException])
}
finally { $file.Dispose() }
"LAUNCH_INPUTS=2 accepted, $script:checks denied"
