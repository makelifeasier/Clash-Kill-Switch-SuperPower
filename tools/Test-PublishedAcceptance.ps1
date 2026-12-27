# Public readback only. The main checkout contains the post-build decision.
[CmdletBinding()]
param([Parameter(Mandatory)]$pin,[Parameter(Mandatory)]$accepted)
$ErrorActionPreference='Stop'
$tag="v$($pin.version)"
# This readback job also audits the exact, published v2.0.0 exception.
# Keep its standard technical verdict distinct from a full acceptance pass.
$exception = $tag -ceq 'v2.0.0' -and
    $accepted.results.verdict -ceq 'MAINTAINER_EXCEPTION' -and
    $accepted.commit -ceq 'dcdcbe357430dc1ce6d25b4b88b345a9b08a2cb9' -and
    $accepted.installerSha256 -ceq 'B436EED27CA30809E09469CC8CD1A5C44969F3F3B37144D9748F6AE1C38FD90E' -and
    (Get-FileHash "docs/acceptance/v2.0.0.json").Hash -ceq '2B8E063813B7A5E0CA25AA57A5A5AEF5394D8290FBF5AF9E0CDB3F042F7BB338'
if ($accepted.version -cne $pin.version -or $accepted.installerSha256 -cne $pin.installerSha256 -or
    ($accepted.results.verdict -cne 'PASS' -and !$exception)) { throw 'Acceptance mismatch' }
if ($exception) {
    Write-Output '::warning::v2.0.0 maintainer exception. Public matrix and full RC acceptance remain incomplete.'
}
