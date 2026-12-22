#Requires -Version 5.1
# Unit tests for statement and local-file policy. No synthetic statement enters
# the CLI verification path. Only the GitHub verifier can issue the receipt.
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\..\tools\Test-BuildProvenance.ps1"
$pin = [pscustomobject]@{
    version='9.8.7'; core='1.2.3'; installerSha256=('A'*64); coreSourceSha256=('B'*64)
}
$url = 'https://github.com/makelifeasier/Clash-Kill-Switch-SuperPower'
$ref = 'refs/tags/v9.8.7'
$workflow = '.github/workflows/windows.yml'
$commit = 'c'*40
$run = "$url/actions/runs/1234/attempts/1"
$expected = Get-BuildSubjects $pin
$sample = @{
    _type='https://in-toto.io/Statement/v1'
    predicateType='https://slsa.dev/provenance/v1'
    subject=@(foreach ($name in $expected.Keys) { @{name=$name; digest=@{sha256=$expected[$name].ToLowerInvariant()}} })
    predicate=@{
        buildDefinition=@{
            buildType='https://actions.github.io/buildtypes/workflow/v1'
            externalParameters=@{workflow=@{repository=$url; path=$workflow; ref=$ref}}
            internalParameters=@{github=@{event_name='push'; repository_id='1475143748'; repository_owner_id='294737227'; runner_environment='github-hosted'}}
            resolvedDependencies=@(@{uri="git+$url@$ref"; digest=@{gitCommit=$commit}})
        }
        runDetails=@{builder=@{id="$url/$workflow@$ref"}; metadata=@{invocationId=$run}}
    }
} | ConvertTo-Json -Depth 12 -Compress
if ((Assert-BuildStatement ($sample | ConvertFrom-Json) $pin $commit) -cne $run) { throw 'Policy rejected a matching statement.' }
$cases = [ordered]@{
    repo = { $def.externalParameters.workflow.repository = $url + '-other' }
    owner = { $def.internalParameters.github.repository_owner_id = '1234' }
    repoID = { $def.internalParameters.github.repository_id = '1234' }
    runner = { $def.internalParameters.github.runner_environment = 'self-hosted' }
    builder = { $obj.predicate.runDetails.builder.id += '.other' }
    event = { $def.internalParameters.github.event_name = 'workflow_dispatch' }
    workflow = { $def.externalParameters.workflow.path = '.github/workflows/other.yml' }
    predicate = { $obj.predicateType = 'unknown' }
    type = { $obj._type = 'unknown' }
    main = { $def.externalParameters.workflow.ref = 'refs/heads/main' }
    version = { $def.externalParameters.workflow.ref = 'refs/tags/v9.8.6' }
    commit = { $def.resolvedDependencies[0].digest.gitCommit = 'b'*40 }
    source = { $def.resolvedDependencies[0].uri = "git+$url@refs/heads/main" }
    attempt = { $obj.predicate.runDetails.metadata.invocationId = "$url/actions/runs/1234" }
    setup = { $obj.subject[0].digest.sha256 = 'c'*64 }
    archive = { $obj.subject[1].digest.sha256 = 'd'*64 }
    name = { $obj.subject[0].name = 'other.exe' }
    missing = { $obj.subject = @($obj.subject[0]) }
    duplicate = { $obj.subject[1] = $obj.subject[0] }
    extra = { $obj.subject += @($obj.subject[1]) }
    versionPin = { $testPin.version = '../1.0.0' }
    hashPin = { $testPin.coreSourceSha256 = 'invalid' }
}
foreach ($item in $cases.GetEnumerator()) {
    $obj = $sample | ConvertFrom-Json
    $def = $obj.predicate.buildDefinition
    $testPin = $pin.PSObject.Copy()
    & $item.Value
    try { [void](Assert-BuildStatement $obj $testPin $commit) }
    catch { continue }
    throw "Wrong statement accepted: $($item.Key)"
}
$dir = Join-Path ([IO.Path]::GetTempPath()) ('build-policy-' + [Guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($dir)
try {
    $files = [ordered]@{}
    foreach ($name in $expected.Keys) {
        [IO.File]::WriteAllText("$dir\$name", $name)
        $files[$name] = (Get-FileHash -LiteralPath "$dir\$name").Hash
    }
    Assert-LocalSubjects $files $dir
    foreach ($name in $files.Keys) {
        [IO.File]::WriteAllText("$dir\$name", 'other')
        try { Assert-LocalSubjects $files $dir }
        catch { [IO.File]::WriteAllText("$dir\$name", $name); continue }
        throw "Wrong local bytes accepted: $name"
    }
} finally {
    foreach ($name in $expected.Keys) { [IO.File]::Delete("$dir\$name") }
    [IO.Directory]::Delete($dir)
}
"PASS provenance policy ($($cases.Count) statement mutations, 2 changed files, 2 controls)."
