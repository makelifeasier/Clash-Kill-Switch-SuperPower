#Requires -Version 5.1
# The verifier deliberately accepts no caller-supplied repository, workflow,
# expected digest, certificate, trust root or precomputed verification result.
[CmdletBinding()]
param([string]$ReleaseDirectory)

function Get-BuildSubjects($Pin) {
    foreach ($field in 'version','core','installerSha256','coreSourceSha256') {
        if ($Pin.$field -isnot [string]) { throw 'Invalid release pins.' }
    }
    if ($Pin.version -cnotmatch '^\d+\.\d+\.\d+$' -or $Pin.core -cnotmatch '^\d+\.\d+\.\d+$' -or
        $Pin.installerSha256 -cnotmatch '^[0-9A-F]{64}$' -or $Pin.coreSourceSha256 -cnotmatch '^[0-9A-F]{64}$') {
        throw 'Incomplete release pins.'
    }
    [ordered]@{
        "Clash-Kill-Switch-v$($Pin.version)-win-x64-Setup.exe" = $Pin.installerSha256
        "Mihomo-v$($Pin.core)-clashkill-corresponding-source.tar.gz" = $Pin.coreSourceSha256
    }
}

function Assert-BuildStatement($Statement, $Pin, [string]$Commit) {
    # This is an additional check on gh's cryptographically verified statement.
    # Never read an unverified DSSE payload in the release path.
    $url = 'https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower'
    $ref = 'refs/tags/v' + $Pin.version
    $definition = $Statement.predicate.buildDefinition
    $workflow = $definition.externalParameters.workflow
    $run = $Statement.predicate.runDetails.metadata.invocationId
    $runner = $definition.internalParameters.github
    if ($Statement._type -cne 'https://in-toto.io/Statement/v1' -or
        $runner.event_name -cne 'push' -or $runner.runner_environment -cne 'github-hosted' -or
        $runner.repository_id -cne '1475143748' -or $runner.repository_owner_id -cne '294737227' -or
        $Statement.predicate.runDetails.builder.id -cne "$url/.github/workflows/windows.yml@$ref" -or
        $Statement.predicateType -cne 'https://slsa.dev/provenance/v1' -or
        $definition.buildType -cne 'https://actions.github.io/buildtypes/workflow/v1' -or
        $workflow.repository -cne $url -or $workflow.path -cne '.github/workflows/windows.yml' -or
        $workflow.ref -cne $ref -or $Commit -cnotmatch '^[a-f0-9]{40}$' -or
        $run -isnot [string] -or $run -cnotmatch ('^' + [regex]::Escape($url) + '/actions/runs/[1-9]\d*/attempts/[1-9]\d*$')) {
        throw 'Unexpected build identity, workflow, ref or predicate.'
    }
    $source = @($definition.resolvedDependencies | Where-Object { $_.uri -ceq "git+$url@$ref" })
    if ($source.Count -ne 1 -or $source[0].digest.gitCommit -cne $Commit) { throw 'Unexpected build source.' }
    $expected = Get-BuildSubjects $Pin
    if (@($Statement.subject).Count -ne $expected.Count) { throw 'Incomplete build subjects.' }
    foreach ($name in $expected.Keys) {
        $subject = @($Statement.subject | Where-Object { $_.name -ceq $name })
        if ($subject.Count -ne 1 -or $subject[0].digest.sha256 -isnot [string] -or
            $subject[0].digest.sha256 -ine $expected[$name]) { throw "Unapproved build subject: $name" }
    }
    return $run
}

function Assert-LocalSubjects($Subjects, [string]$Directory) {
    foreach ($name in $Subjects.Keys) {
        $file = Get-Item -LiteralPath (Join-Path $Directory $name) -Force -ErrorAction Stop
        if ($file.PSIsContainer -or $file.Name -cne $name -or ($file.Attributes -band [IO.FileAttributes]::ReparsePoint) -or
            (Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256).Hash -cne $Subjects[$name]) {
            throw "Local build subject mismatch: $name"
        }
    }
}

function Test-BuildProvenance([string]$Directory) {
    $ErrorActionPreference = 'Stop'
    if (!$Directory) { throw 'Specify the release directory.' }
    $dir = (Resolve-Path -LiteralPath $Directory).Path
    $root = Split-Path -Parent $PSScriptRoot
    $pin = Get-Content -LiteralPath "$root\release\version.json" -Raw -Encoding UTF8 | ConvertFrom-Json
    $expected = Get-BuildSubjects $pin
    Assert-LocalSubjects $expected $dir
    $ref = "refs/tags/v$($pin.version)"
    $type = & git -C $root cat-file -t $ref
    if ($LASTEXITCODE -ne 0 -or $type -cne 'tag') { throw 'An annotated release tag is required.' }
    $commit = & git -C $root rev-parse --verify "$ref^{commit}"
    if ($LASTEXITCODE -ne 0 -or $commit -cnotmatch '^[a-f0-9]{40}$') { throw 'Cannot resolve release source.' }

    $tagSettings = & git -C $root show "$commit`:release/version.json"
    if ($LASTEXITCODE -ne 0 -or !$tagSettings) { throw 'Cannot read tagged pins.' }
    $tagPin = ($tagSettings -join [Environment]::NewLine) | ConvertFrom-Json
    foreach ($field in 'version','core','installerSha256','coreSourceSha256','coreSha256','productTreeSha256','authenticode') {
        if ($tagPin.$field -isnot [string] -or $tagPin.$field -cne $pin.$field) { throw 'Release and tag disagree.' }
    }
    $cli = (Get-Command gh.exe -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source
    $signature = Get-AuthenticodeSignature -LiteralPath $cli
    if ($signature.Status -ne 'Valid' -or $signature.SignerCertificate.Subject -notmatch '(^|, )O="GitHub, Inc\."(,|$)') {
        throw 'A trusted Windows GitHub CLI is required.'
    }
    $repo = 'makelifeasier/Clash-Kill-Switch-SuperPower'
    $common = @('--repo',$repo,'--hostname','github.com','--source-ref',$ref,'--source-digest',$commit,
        '--signer-workflow',"$repo/.github/workflows/windows.yml",'--signer-digest',$commit,
        '--deny-self-hosted-runners','--predicate-type','https://slsa.dev/provenance/v1','--format','json')
    # A re-run may legitimately produce identical bytes. Require a common verified run.
    $runs = $null
    foreach ($name in $expected.Keys) {
        $artifact = Join-Path $dir $name
        $json = & $cli attestation verify $artifact @common
        if ($LASTEXITCODE -ne 0 -or !$json) { throw "Missing or invalid build attestation for $name" }
        $verified = ($json -join [Environment]::NewLine) | ConvertFrom-Json
        $matchesForFile = @(foreach ($entry in $verified) {
            try { Assert-BuildStatement $entry.verificationResult.statement $pin $commit }
            catch { continue }
        })
        if (!$matchesForFile.Count) { throw "No matching signed statement for $name" }
        if ($null -eq $runs) { $runs = $matchesForFile }
        else { $runs = @($runs | Where-Object { $_ -cin $matchesForFile }) }
        if (!$runs.Count) { throw 'Release assets must be from one verified workflow run.' }
    }
    Assert-LocalSubjects $expected $dir
    [pscustomobject]@{
        result='PASS'; commit=$commit; sourceRef=$ref; workflowRun=$runs[0]
        installerSha256=$pin.installerSha256; coreSourceSha256=$pin.coreSourceSha256
    }
}

if ($MyInvocation.InvocationName -ne '.') { Test-BuildProvenance $ReleaseDirectory }
