#Requires -Version 5.1
<#
.SYNOPSIS
Build disposable Windows media files and the Linux witness. Does not start,
install, configure or contact a VM. Output includes a short-lived private
test key for the witness. Use a new private directory outside the checkout.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory=$true)][string]$OfflineDirectory,
    [Parameter(Mandatory=$true)][string]$OutputDirectory,
    [string]$GoExe='go.exe'
)
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$build=(Get-Item -LiteralPath $OfflineDirectory).FullName
$out=$ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutputDirectory)
$root=(Get-Item "$PSScriptRoot\..\..").FullName
if ((Test-Path -LiteralPath $out) -or $out.StartsWith($root+'\',[StringComparison]::OrdinalIgnoreCase)) {
    throw 'Provide a new, private lab directory outside the repository.'
}
$setup=Get-Item -LiteralPath "$build\setup-check.exe"
$files=@(Get-ChildItem -LiteralPath "$build\payload" -File)
$checks=@(Get-Content -LiteralPath "$build\verify-offline.json" -Raw -Encoding UTF8 | ConvertFrom-Json | ForEach-Object {$_})
$plan=Get-Content -LiteralPath "$root\tests\Verify-Offline.ps1" -Raw -Encoding UTF8
$names=@([regex]::Matches($plan,"(?m)^Step '([^']+)' \{") | ForEach-Object { $_.Groups[1].Value })
if ($files.Count -ne 20 -or $files.Name -cnotcontains 'AppUpdates.ps1' -or $setup.VersionInfo.ProductVersion -cne '1.10.0' -or
    !$names.Count -or $checks.Count -ne $names.Count -or @($checks|Where-Object Result -cne 'PASS').Count) {
    throw 'Expected the complete 1.10.0 offline build.'
}
foreach ($name in $names) {
    if (@($checks|Where-Object Step -ceq $name).Count -ne 1) {throw "Missing offline check $name"}
}
$go=(Get-Command $GoExe -CommandType Application -ErrorAction Stop).Source
$csc="$env:SystemRoot\Microsoft.NET\Framework64\v4.0.30319\csc.exe"
$trial=[guid]::NewGuid().ToString('N').Substring(0,16)
$media=[IO.Directory]::CreateDirectory("$out\media").FullName
$witness=[IO.Directory]::CreateDirectory("$out\witness").FullName
$ld="-s -w -X main.runID=$trial"
$before=@{GOOS=$env:GOOS; GOARCH=$env:GOARCH; CGO_ENABLED=$env:CGO_ENABLED; GOWORK=$env:GOWORK}
Push-Location -LiteralPath "$PSScriptRoot\transport"
try {
    $env:GOWORK='off'
    $env:GOARCH='amd64'
    $env:CGO_ENABLED='0'
    $env:GOOS='windows'
    & $go build -mod=readonly -trimpath -ldflags $ld -o "$media\PROBE.EXE" fixture.go probe_windows.go
    if($LASTEXITCODE){throw 'Building the Windows test client failed.'}
    $env:GOOS='linux'
    & $go build -mod=readonly -trimpath -ldflags $ld -o "$witness\cklab" fixture.go gateway_linux.go observer_linux.go
    if($LASTEXITCODE){throw 'Building the Linux observer failed.'}
} finally {
    Pop-Location
    foreach($key in $before.Keys){[Environment]::SetEnvironmentVariable($key,$before[$key],'Process')}
}
& $csc /nologo /target:library "/out:$media\PUBLIC.DLL" "$PSScriptRoot\public.cs"
if($LASTEXITCODE){throw 'Building the Windows network tests failed.'}
Push-Location -LiteralPath $witness
try {
    & "$media\PROBE.EXE" make-pin
    if($LASTEXITCODE){throw 'Test endpoint certificate failed.'}
} finally {Pop-Location}
Copy-Item -LiteralPath "$witness\test.der" -Destination "$media\TEST.DER"
& $csc /nologo /target:exe "/out:$media\APPPROBE.EXE" "$PSScriptRoot\AppProbe.cs"
if($LASTEXITCODE){throw 'Building the application probe failed.'}
Copy-Item -LiteralPath "$PSScriptRoot\RUN.PS1","$PSScriptRoot\PAGE.HTM","$PSScriptRoot\EARLY.PS1","$PSScriptRoot\Apps.ps1" -Destination $media
Copy-Item -LiteralPath "$PSScriptRoot\transport\relay.py" -Destination $out
[IO.File]::WriteAllText("$witness\start.sh",([IO.File]::ReadAllText("$PSScriptRoot\transport\start.sh")).Replace([string][char]13,''),[Text.UTF8Encoding]::new($false))
Copy-Item -LiteralPath $setup.FullName -Destination "$media\SETUP.EXE"
$hash=(Get-FileHash -LiteralPath $setup.FullName).Hash
if ((Get-FileHash "$media\SETUP.EXE").Hash -cne $hash) {throw 'Setup copy mismatch.'}
$hash | Set-Content "$media\SETUP.SHA" -Encoding ascii
$files | ForEach-Object { (Get-FileHash -LiteralPath $_.FullName).Hash+' '+$_.Name } | Set-Content "$media\HASH.TXT" -Encoding ascii
$trial | Set-Content "$media\RUN.TXT" -Encoding ascii
[pscustomobject]@{ Trial=$trial; InstallerSha256=$hash; WindowsFiles=$media; LinuxFiles=$witness; VolumeLabel='CKSPUBLIC' }
