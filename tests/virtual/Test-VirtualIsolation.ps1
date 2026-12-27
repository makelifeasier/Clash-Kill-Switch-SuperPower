#Requires -Version 5.1
# No provider queries, VM operations or policy writes. Default test loads only pure functions.
param([switch]$CheckBinding)
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$path = Join-Path $PSScriptRoot '..\..\virtual\VirtualIsolation.psm1'
$errors = $null
$ast = [Management.Automation.Language.Parser]::ParseFile($path, [ref]$null, [ref]$errors)
if ($errors) { throw $errors[0] }
$wanted = 'New-VirtualBlockSpec','Assert-VirtualBlock','Get-VirtualBlocks','Get-VirtualGap','Invoke-VirtualIsolation'
foreach ($def in $ast.EndBlock.Statements) {
    if ($def -is [Management.Automation.Language.FunctionDefinitionAst] -and $def.Name -in $wanted) {
        if ($def.Extent.Text -match 'NetSecurity|NetFirewall') { throw 'Unsafe fixture' }
        . ([scriptblock]::Create($def.Extent.Text))
    }
}

$count = 0
function Check([bool]$ok, [string]$label) {
    if (!$ok) { throw "Failed $label" }
    $script:count++
}
function ExpectFailure([scriptblock]$call, [string]$pattern) {
    $message = ''
    try { & $call | Out-Null } catch { $message = $_.Exception.Message }
    Check ($message -match $pattern) "expected $pattern, got '$message'"
}
function Reset-Fixture([string]$id = '{40E0AC32-46A5-438A-A0B2-2B479E8F2E90}') {
    $script:scopeMock = @{
        Creators = @(@{ VMCreatorId=$id })
        Ports = @(@{ VMCreatorId=$id; NetworkType='NAT'; Profile='Private' })
        Settings = @(@{ Name=$id; Enabled='True'; LoopbackEnabled='False' })
        Profiles = @(foreach ($p in 'Domain','Private','Public') {
            @{ Name=$id; Profile=$p; Enabled='True'; AllowLocalFirewallRules='True' }
        })
    }
    $script:policy = @{ Persistent=@(); Active=@() }
    $script:adds = 0
    $script:removes = 0
    $script:fault = ''
}
function Read-VirtualPolicies {
    if ($fault -eq 'ReadFail') { throw 'PolicyUnavailable' }
    return $policy
}
function Read-VirtualScope($Id) { return $scopeMock }
function Add-VirtualBlock($Spec) {
    $script:adds++
    if ($fault -eq 'AddFail') { throw 'WriteDenied' }
    $item = $Spec.Clone()
    $item.PolicyStoreSourceType = 'Local'
    $policy.Persistent += $item
    if ($fault -eq 'MissingActive') { return }
    $active = $item.Clone()
    $active.EnforcementStatus = 'OK'
    $policy.Active += $active
    if ($fault -eq 'Partial') { $active.EnforcementStatus = 'PartiallyEnforced' }
    if ($fault -eq 'Drift') { $scopeMock.Ports[0].NetworkType = 'FSE' }
    if ($fault -eq 'LateError') { throw 'ProviderTimeout' }
}
function Remove-VirtualBlock($Rule) {
    $script:removes++
    if (![object]::ReferenceEquals($Rule, $policy.Persistent[0])) { throw 'wrong removal input' }
    if ($fault -eq 'RemoveFail') { return }
    $policy.Persistent = @($policy.Persistent | Where-Object { $_.Name -ne $Rule.Name })
    $policy.Active = @($policy.Active | Where-Object { $_.Name -ne $Rule.Name })
}

$owner = [guid]::NewGuid()
$guest = [guid]::NewGuid()
$w = @{ Target='Wsl2All'; OwnerToken=$owner; Confirm=$false }
$h = @{ Target='HyperVCreator'; CreatorId=$guest; OwnerToken=$owner; Confirm=$false }
Reset-Fixture
Check ((Invoke-VirtualIsolation @w).RuleState -eq 'Absent') 'read only'
Check ((Invoke-VirtualIsolation @w -Action Isolate -WhatIf).Gap -eq 'Skipped') 'what if'
ExpectFailure { Invoke-VirtualIsolation @w -CreatorId $guest -Action Isolate } 'WslCreatorIsFixed'
ExpectFailure { Invoke-VirtualIsolation -Target HyperVCreator -OwnerToken $owner } 'ExplicitNonWslCreatorRequired'
ExpectFailure { Invoke-VirtualIsolation -Target HyperVCreator -OwnerToken $owner -CreatorId $scopeMock.Settings[0].Name } 'ExplicitNonWslCreatorRequired'
ExpectFailure { Invoke-VirtualIsolation -Target Wsl2All -OwnerToken ([guid]::Empty) } 'OwnerTokenRequired'
ExpectFailure { Invoke-VirtualIsolation -Target VMware -OwnerToken $owner } 'VMware'
Check (!$adds -and !$removes) 'invalid target never writes'
$s = Invoke-VirtualIsolation @w -Action Isolate
Check ($s.RuleState -eq 'Active' -and !$s.TrafficVerified -and !$s.ProxyVerified -and $s.Coverage -eq 'NatOutboundRuleOnly') 'policy only'
Check ($s.CreatorId -ceq $scopeMock.Settings[0].Name) 'fixed WSL creator'
$r = $policy.Persistent[0]
Check ($r.Action -eq 'Block' -and $r.Enabled -eq 'True' -and $r.Direction -eq 'Outbound' -and $r.RulePriority -eq 1) 'deny'
foreach ($key in 'Profiles','Protocol','LocalAddresses','RemoteAddresses','LocalPorts','RemotePorts') {
    Check ($r[$key] -ceq 'Any') "all $key"
}
Invoke-VirtualIsolation @w -Action Isolate | Out-Null
Check ($adds -eq 1) 'idempotent add'
ExpectFailure { Invoke-VirtualIsolation -Target Wsl2All -OwnerToken ([guid]::NewGuid()) -Action Release -Confirm:$false } 'RuleConflict'
Check (!$removes) 'wrong receipt'
$scopeMock.Ports = @()
$policy.Persistent += @{ Name='Unrelated' }
$policy.Active += @{ Name='Unrelated' }
foreach ($n in 1,2) { Check ((Invoke-VirtualIsolation @w -Action Release).RuleState -eq 'Absent') 'offline release' }
Check ($removes -eq 1 -and $policy.Persistent.Count -eq 1 -and $policy.Active[0].Name -eq 'Unrelated') 'only own rule'
Reset-Fixture ($guest.ToString('B').ToUpperInvariant())
$scopeMock.Settings[0].LoopbackEnabled = 'True'
$s = Invoke-VirtualIsolation @h -Action Isolate
Check ($s.Gap -eq 'HostLoopbackUnexcluded' -and $s.CreatorId -eq $guest.ToString('B')) 'host loopback caveat'
foreach ($store in 'Persistent','Active') {
    foreach ($key in @($policy[$store][0].Keys)) {
        if ($key -eq 'EnforcementStatus') { continue }
        $rule = $policy[$store][0]
        $old = $rule[$key]
        if ($key -eq 'Name') { $rule[$key] += '0' } else { $rule[$key] = 'tampered' }
        ExpectFailure { Invoke-VirtualIsolation @h -Action Release } 'RuleConflict|NonLocalRule'
        Check ((Invoke-VirtualIsolation @h).RuleState -eq 'Unknown') "$store $key conflict"
        $rule[$key] = $old
    }
}
$policy.Active[0].RemoteAddresses = @('Any','192.0.2.1')
ExpectFailure { Invoke-VirtualIsolation @h -Action Release } 'RuleConflict'
$policy.Active[0].RemoteAddresses = 'Any'
$policy.Active += $policy.Active[0]
ExpectFailure { Invoke-VirtualIsolation @h -Action Release } 'DuplicateRule'
Check (!$removes) 'no conflict removal'

foreach ($reason in 'CreatorUnavailable','NoActivePorts','UnsupportedNetwork','PortProfileUnknown','FirewallUnconfirmed','LocalPolicyUnconfirmed','CompetingPolicy','PolicyUnavailable') {
    Reset-Fixture
    switch ($reason) {
        CreatorUnavailable { $scopeMock.Creators = @() }
        NoActivePorts { $scopeMock.Ports = @() }
        UnsupportedNetwork { $scopeMock.Ports += @{ VMCreatorId=$scopeMock.Settings[0].Name; NetworkType='FSE' } }
        PortProfileUnknown { $scopeMock.Ports[0].Profile = 'NotApplicable' }
        FirewallUnconfirmed { $scopeMock.Settings[0].Enabled = 'False' }
        LocalPolicyUnconfirmed { $scopeMock.Profiles[2].AllowLocalFirewallRules = 'False' }
        CompetingPolicy { $policy.Active += @{ Name='other'; Enabled='True'; Direction='Outbound'; Action='Allow'; VMCreatorId='Any'; RulePriority=1 } }
        PolicyUnavailable { $fault = 'ReadFail' }
    }
    Check ((Invoke-VirtualIsolation @w).Gap -eq $reason) "$reason status"
    ExpectFailure { Invoke-VirtualIsolation @w -Action Isolate } $reason
    Check (!$adds -and !$removes) "$reason never writes"
}
foreach ($phase in 'MissingActive','Partial','Drift','AddFail','LateError') {
    Reset-Fixture
    $fault = $phase
    ExpectFailure { Invoke-VirtualIsolation @w -Action Isolate } 'IsolationUnconfirmed|ProviderTimeout|WriteDenied'
    Check (!$removes -and $adds -eq 1) "$phase no rollback"
    if ($phase -ne 'LateError') { Check ((Invoke-VirtualIsolation @w).Coverage -eq 'Unconfirmed') "$phase not covered" }
}
$fault = 'RemoveFail'
ExpectFailure { Invoke-VirtualIsolation @w -Action Release } 'RemovalUnconfirmed'
if ($CheckBinding) {
    # Bind to a parameter-only stub of each local cmdlet. No cmdlet body is copied.
    $calls = @{}
    foreach ($verbNoun in 'Get-NetFirewallHyperVRule','Get-NetFirewallHyperVVMCreator',
        'Get-NetFirewallHyperVPort','Get-NetFirewallHyperVVMSetting','Get-NetFirewallHyperVProfile',
        'New-NetFirewallHyperVRule','Remove-NetFirewallHyperVRule') {
        $command = Get-Command "NetSecurity\$verbNoun" -ErrorAction Stop
        $meta = [Management.Automation.CommandMetadata]::new($command)
        $binding = [Management.Automation.ProxyCommand]::GetCmdletBindingAttribute($meta)
        $params = [Management.Automation.ProxyCommand]::GetParamBlock($meta)
        $body = "function Stub-$verbNoun { $binding param($params) " +
            "`$script:calls['$verbNoun'] += @(`$PSBoundParameters) }"
        . ([scriptblock]::Create($body))
    }
    foreach ($def in $ast.EndBlock.Statements) {
        if ($def -is [Management.Automation.Language.FunctionDefinitionAst] -and $def.Name -in
            'Read-VirtualPolicies','Read-VirtualScope','Add-VirtualBlock','Remove-VirtualBlock') {
            $body = $def.Extent.Text.Replace('NetSecurity\', 'Stub-')
            if ($body -match 'NetSecurity|(?<!Stub-)(Get|New|Remove)-NetFirewall') { throw 'Unsafe adapter' }
            . ([scriptblock]::Create($body))
        }
    }
    $spec = New-VirtualBlockSpec $guest $owner
    $dummy = [Microsoft.Management.Infrastructure.CimInstance]::new('MSFT_NetFirewallHyperVRule')
    try {
        Read-VirtualPolicies | Out-Null
        Read-VirtualScope $spec.VMCreatorId | Out-Null
        Add-VirtualBlock $spec
        # Exercise NetSecurity's real PowerShell type adapters on an in-memory CIM object.
        $fields = @{
            InstanceID=$spec.Name; DisplayName=$spec.DisplayName; VMCreatorId=$spec.VMCreatorId
            Direction=[uint16]2; Action=[uint16]4; RulePriority=[uint16]1; Profiles=[uint16]0
            PolicyStoreSourceType=[uint16]1; EnforcementStatus=[uint16]1; Enabled=[uint16]1
        }
        foreach ($key in $fields.Keys) {
            $dummy.CimInstanceProperties.Add([Microsoft.Management.Infrastructure.CimProperty]::Create(
                $key, $fields[$key], [Microsoft.Management.Infrastructure.CimFlags]::None))
        }
        foreach ($key in 'Protocol','LocalAddresses','LocalPorts','RemoteAddresses','RemotePorts') {
            $kind = if ($key -eq 'Protocol') { 'String' } else { 'StringArray' }
            $dummy.CimInstanceProperties.Add([Microsoft.Management.Infrastructure.CimProperty]::Create(
                $key, $null, [Microsoft.Management.Infrastructure.CimType]$kind, [Microsoft.Management.Infrastructure.CimFlags]::None))
        }
        Assert-VirtualBlock $dummy $spec
        Check ([string]$dummy.EnforcementStatus -ceq 'OK') 'CIM local rule and enforcement enumeration'
        Remove-VirtualBlock $dummy
        Check ($calls.Count -eq 7) 'all adapters bound'
        $new = $calls['New-NetFirewallHyperVRule'][0]
        Check ($new.PolicyStore -eq 'PersistentStore' -and [string]$new.Action -eq 'Block' -and
            [string]$new.Direction -eq 'Outbound' -and $new.VMCreatorId -ceq $spec.VMCreatorId) 'bound creation'
        Check ($calls['Get-NetFirewallHyperVRule'].Count -eq 2) 'both stores queried'
        $remove = $calls['Remove-NetFirewallHyperVRule'][0]
        Check ($remove.InputObject.Count -eq 1 -and !$remove.ContainsKey('All')) 'bound single instance'
    } finally { $dummy.Dispose() }
}
"PASS virtual isolation $count checks (mock only)"
