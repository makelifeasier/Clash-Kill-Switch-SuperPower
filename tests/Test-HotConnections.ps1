#Requires -Version 5.1
# Offline controller fixtures. Do not open a real named pipe or change protection.
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
$source=Join-Path $root 'Clash-Kill-Switch.ps1'
$impl=[Management.Automation.Language.Parser]::ParseFile($source,[ref]$null,[ref]$null)
foreach ($fn in $impl.EndBlock.Statements) {
    if ($fn -isnot [Management.Automation.Language.FunctionDefinitionAst]) { continue }
    if ($fn.Name -in 'Get-HotSwitchSelection','Get-HotSwitchConnectionIds','Close-HotSwitchConnections') {
        . ([scriptblock]::Create($fn.Extent.Text))
    } elseif ($fn.Name -eq 'Invoke-MihomoPipeRequest') {
        # Test the production allowlist before construction of the pipe.
        $text=$fn.Extent.Text
        $stop=$text.IndexOf('$pipe = [System.IO.Pipes.NamedPipeClientStream]::new(')
        if ($stop -lt 0) { throw 'Expected pipe boundary not found' }
        . ([scriptblock]::Create($text.Substring(0,$stop).Replace('Invoke-MihomoPipeRequest','Test-PipeGuard')+'return $true }'))
    }
}
$script:count=0
function Check($ok,$case) { if (!$ok) { throw "Failed $case" }; $script:count++ }
function Reject([scriptblock]$action,$case) {
    $rejected=$false
    try { $null=& $action } catch {
        if ($_.Exception.Message -match 'private-marker') { throw 'Leaked fixture data' }
        $rejected=$true
    }
    Check $rejected $case
}
$c=@{Pipe='verge-mihomo-production-test';Hash='AB'*32}
foreach ($m in 'GET','DELETE') {
    Check (Test-PipeGuard $c.Pipe '/connections' -Method $m -ExpectedCoreHash $c.Hash) "authorized $m"
    Reject { Test-PipeGuard $c.Pipe '/connections' -Method $m } "missing hash $m"
    Reject { Test-PipeGuard $c.Pipe '/connections' -Method $m -ExpectedCoreHash ('a'*63) } "short hash $m"
    Reject { Test-PipeGuard $c.Pipe '/connections' -Method $m -Body '{}' -ExpectedCoreHash $c.Hash } "body $m"
    Reject { Test-PipeGuard 'not/a/pipe' '/connections' -Method $m -ExpectedCoreHash $c.Hash } "not a pipe $m"
}
foreach ($api in '/configs','/proxies','/connections/1','/connections?x','/CONNECTIONS','/rules','/clashkill-interlock') {
    Reject { Test-PipeGuard $c.Pipe $api -Method DELETE -ExpectedCoreHash $c.Hash } "DELETE $api"
}
foreach ($m in 'POST','PATCH','PUT') {
    Reject { Test-PipeGuard $c.Pipe '/connections' -Method $m -ExpectedCoreHash $c.Hash } "mutation $m"
}
$fixture=@{}
function Invoke-MihomoPipeRequest($PipeName,$ApiPath,$Method='GET',$Body,$ExpectedCoreHash) {
    if ($PipeName -cne $c.Pipe -or $ExpectedCoreHash -cne $c.Hash -or $Body) { throw 'invalid controller' }
    if ($ApiPath -ceq '/proxies' -and $Method -ceq 'GET') { return $fixture.selection }
    if ($ApiPath -cne '/connections') { throw 'unexpected API' }
    $fixture.calls+=$Method
    if ($fixture.fail -eq $fixture.calls.Count) { throw 'pipe error' }
    if ($Method -ceq 'DELETE') { return '' }
    if ($fixture.calls.Count -eq 1) { return $fixture.before }
    return $fixture.after
}
$base='{"proxies":{"GLOBAL":{"type":"Selector","now":"Fixed"},"Fixed":{"type":"Selector","now":"Node:A"},"Node:A":{"type":"Http","id":"a"},"Other":{"type":"Selector","now":"Node:A"}}}'
$fixture.selection=$base
$first=Get-HotSwitchSelection $c
$selectors=Get-HotSwitchSelection $c -AcrossRestart
$fixture.selection=$base.Replace('"id":"a"','"id":"b"')
Check ((Get-HotSwitchSelection $c -AcrossRestart) -ceq $selectors) 'restart changes process-local UUID'
$fixture.selection=$base.Replace('Node:A','Node:B')
Check ((Get-HotSwitchSelection $c -AcrossRestart) -cne $selectors) 'restart must preserve selection'
$fixture.selection=$base
Check ($first -cmatch '^[A-F0-9]{64}$') 'opaque selection fingerprint'
$fixture.selection='{"proxies":{"Other":{"type":"Selector","now":"Node:A"},"Node:A":{"type":"Http","id":"a","alive":true},"Fixed":{"now":"Node:A","type":"Selector"},"GLOBAL":{"type":"Selector","now":"Fixed"}}}'
Check ((Get-HotSwitchSelection $c) -ceq $first) 'unchanged selection with reordered metadata'
foreach($other in $base.Replace('Node:A','Node:a'),$base.Replace('"id":"a"','"id":"b"'),$base.Replace('"Other"','"Other2"'),$base.Replace('Node:A"}}}','Node:B"}}}')) {
    $fixture.selection=$other
    Check ((Get-HotSwitchSelection $c) -cne $first) 'case, identity or other selection changed'
}
foreach ($invalid in '{}','{private-marker',$base.Replace('GLOBAL','global'),$base.Replace('"now":"Fixed"','"now":"GLOBAL"'),
    $base.Replace('"now":"Fixed"','"now":"REJECT"'),$base.Replace('"now":"Fixed"','"now":"DIRECT"'),
    $base.Replace(',"id":"a"',''),$base.Replace('"id":"a"','"id":null'),$base.Replace('"id":"a"','"id":"  "'),
    $base.Replace('"Http"','"Direct"'),$base.Replace('"Http"','"Fallback"'),$base.Replace('"Http"','"Selector"'),
    $base.Replace('"now":"Fixed"','"now":"missing"'),$base.Replace('"now":"Fixed"','"now":null')) {
    $fixture.selection=$invalid
    Reject { Get-HotSwitchSelection $c } 'invalid or non-fixed GLOBAL'
}
$empty='{"connections":null}'
$old='{"connections":[{"id":"aaaaaaaa-2222-3333-4444-555555555555"},{"id":"bbbbaaaa-2222-3333-4444-555555555555"}]}'
$new='{"connections":[{"id":"ccccaaaa-2222-3333-4444-555555555555"}]}'
$fixture.fail=0
foreach ($before in $empty,'{"connections":[]}', $old, $old.Replace('{"id":','{"metadata":"' + ('x'*1100000) + '","id":')) {
    $fixture.before=$before
    $fixture.after=$new
    $fixture.calls=@()
    $null=Close-HotSwitchConnections $c
    Check (($fixture.calls -join ',') -ceq 'GET,DELETE,GET') 'fresh snapshots flank authenticated disconnect'
}
$fixture.before=$old
$fixture.after=$empty
foreach ($fail in 1,2,3) {
    $fixture.fail=$fail
    $fixture.calls=@()
    Reject { Close-HotSwitchConnections $c } 'failure at each stage'
    Check ($fixture.calls.Count -eq $fail) 'stop on pipe errors'
}
$fixture.fail=0
foreach ($after in $old,$new.Replace('ccccaaaa','BBBBAAAA'),'{}','{"connections":{}}','{"connections":[null]}','{private-marker',
    $old.Replace('bbbbaaaa','aaaaaaaa'),'{"connections":[{"id":1}]}','{"connections":[{"id":"bad-private-marker"}]}') {
    $fixture.after=$after
    $fixture.calls=@()
    Reject { Close-HotSwitchConnections $c } 'reject surviving IDs and bad verification'
}
$fixture.before='{}'
$fixture.calls=@()
Reject { Close-HotSwitchConnections $c } 'fail before mutation on invalid first snapshot'
Check (($fixture.calls -join ',') -ceq 'GET') 'no blind DELETE'
"PASS $count hot switch selector and connection checks"
