# Public readback only. The main checkout contains the post-build decision.
[CmdletBinding()]
param([Parameter(Mandatory)]$pin,[Parameter(Mandatory)]$accepted)
$ErrorActionPreference='Stop'
$tag="v$($pin.version)"
# This exact package has a one-time publication decision. This audit does
# not make it eligible for the standard update signing process.
$exception = $tag -ceq 'v2.0.1' -and
    $accepted.results.verdict -ceq 'MAINTAINER_EXCEPTION' -and
    $accepted.results.standardGitHubGatePassed -is [bool] -and !$accepted.results.standardGitHubGatePassed -and
    $accepted.commit -ceq '83cb80dd4864d266bc44eb91b22d8648f5bcf5d7' -and
    $accepted.installerSha256 -ceq 'B16AE89C13C6784F6FDF0BAA6E09F421BC3542E95335B90C89D148740BEB5619' -and
    (Get-FileHash "docs/acceptance/v2.0.1.json").Hash -ceq '6B5579FDD27EBD0E6545921C9D1573487E994AEA036153FA7598CC2869E90548'
if ($accepted.version -cne $pin.version -or $accepted.installerSha256 -cne $pin.installerSha256 -or
    ($accepted.results.verdict -cne 'PASS' -and !$exception)) { throw 'Acceptance mismatch' }
if ($exception) {
    Write-Output '::warning::v2.0.1 maintainer exception. Public matrix and full RC acceptance remain incomplete.'
}
