# Windows PowerShell 5.1. Only the exported entry point is a user interface.
Set-StrictMode -Version 3.0

function Read-VirtualPolicies {
    # Enumerate to distinguish an empty result from a provider/query failure.
    [pscustomobject]@{
        Persistent = @(NetSecurity\Get-NetFirewallHyperVRule -PolicyStore PersistentStore -All -ErrorAction Stop)
        Active = @(NetSecurity\Get-NetFirewallHyperVRule -PolicyStore ActiveStore -All -ErrorAction Stop)
    }
}

function Read-VirtualScope([string]$Id) {
    [pscustomobject]@{
        Creators = @(NetSecurity\Get-NetFirewallHyperVVMCreator -All -ErrorAction Stop)
        Ports = @(NetSecurity\Get-NetFirewallHyperVPort -All -ErrorAction Stop)
        Settings = @(NetSecurity\Get-NetFirewallHyperVVMSetting -PolicyStore ActiveStore -Name $Id -ErrorAction Stop)
        Profiles = @(NetSecurity\Get-NetFirewallHyperVProfile -PolicyStore ActiveStore -Name $Id -ErrorAction Stop)
    }
}

function Add-VirtualBlock($Spec) {
    # Omitted address/port/protocol selectors default to Any. Validate all on readback.
    $create = $Spec.Clone()
    foreach ($key in 'LocalAddresses','RemoteAddresses','LocalPorts','RemotePorts','Protocol') { $create.Remove($key) }
    NetSecurity\New-NetFirewallHyperVRule @create -PolicyStore PersistentStore -Confirm:$false -ErrorAction Stop | Out-Null
}

function Remove-VirtualBlock($Rule) {
    # The CIM instance came from PersistentStore. Never submit a bulk or wildcard query.
    NetSecurity\Remove-NetFirewallHyperVRule -InputObject $Rule -Confirm:$false -ErrorAction Stop | Out-Null
}

function New-VirtualBlockSpec([guid]$Id, [guid]$Token) {
    $sha = [Security.Cryptography.SHA256]::Create()
    try {
        $digest = $sha.ComputeHash([Text.Encoding]::ASCII.GetBytes("ClashKill/v2/$Id/$Token"))
        $marker = [BitConverter]::ToString($digest).Replace('-', '')
    } finally { $sha.Dispose() }
    @{
        Name = "ClashKill.Virtual.v2.$Id.$marker"
        DisplayName = "Clash Kill Switch outbound quarantine $Id"
        VMCreatorId = $Id.ToString('B').ToUpperInvariant()
        Action = 'Block'
        Enabled = 'True'
        Direction = 'Outbound'
        RulePriority = 1
        Profiles = 'Any'
        Protocol = 'Any'
        LocalAddresses = 'Any'
        LocalPorts = 'Any'
        RemoteAddresses = 'Any'
        RemotePorts = 'Any'
    }
}

function Assert-VirtualBlock($Rule, $Spec) {
    if ([string]$Rule.PolicyStoreSourceType -cne 'Local') { throw 'NonLocalRule' }
    foreach ($key in $Spec.Keys) {
        $values = @($Rule.$key)
        if ($key -eq 'VMCreatorId' -and $values.Count -eq 1 -and
            [string]::Equals([string]$values[0], $Spec[$key], [StringComparison]::OrdinalIgnoreCase)) { continue }
        if ($values.Count -ne 1 -or ![string]::Equals([string]$values[0], [string]$Spec[$key], [StringComparison]::Ordinal)) {
            throw "RuleConflict ($key)"
        }
    }
}

function Get-VirtualBlocks($Spec) {
    $rules = Read-VirtualPolicies
    $prefix = "ClashKill.Virtual.v2.$([guid]$Spec.VMCreatorId).*"
    $local = @($rules.Persistent | Where-Object { $_.Name -like $prefix })
    $effective = @($rules.Active | Where-Object { $_.Name -like $prefix })
    if ($local.Count -gt 1 -or $effective.Count -gt 1) { throw 'DuplicateRule' }
    foreach ($rule in ($local + $effective)) { Assert-VirtualBlock $rule $Spec }
    if (!$local.Count -and $effective.Count) { throw 'ActiveWithoutLocal' }
    [pscustomobject]@{ Local = $local; Effective = $effective; Active = $rules.Active }
}

function Get-VirtualGap($Spec, $Blocks) {
    $id = $Spec.VMCreatorId
    $scope = Read-VirtualScope $id
    $creators = @($scope.Creators | Where-Object { $_.VMCreatorId -eq $id })
    if ($creators.Count -ne 1) { return 'CreatorUnavailable' }
    $ports = @($scope.Ports | Where-Object { $_.VMCreatorId -eq $id })
    if (!$ports.Count) { return 'NoActivePorts' }
    foreach ($port in $ports) {
        if ([string]$port.NetworkType -cne 'NAT') { return 'UnsupportedNetwork' }
        if ([string]$port.Profile -notin @('Domain','Private','Public')) { return 'PortProfileUnknown' }
    }
    if ($scope.Settings.Count -ne 1 -or $scope.Settings[0].Name -ne $id -or
        [string]$scope.Settings[0].Enabled -cne 'True') { return 'FirewallUnconfirmed' }
    foreach ($kind in 'Domain','Private','Public') {
        $profile = @($scope.Profiles | Where-Object { $_.Name -eq $id -and [string]$_.Profile -eq $kind })
        if ($profile.Count -ne 1 -or [string]$profile[0].Enabled -cne 'True' -or
            [string]$profile[0].AllowLocalFirewallRules -cne 'True') { return 'LocalPolicyUnconfirmed' }
    }
    foreach ($other in $Blocks.Active) {
        if ([string]$other.Enabled -eq 'False' -or [string]$other.Direction -eq 'Inbound' -or
            [string]$other.Action -eq 'Block') { continue }
        if ([string]$other.VMCreatorId -notin @('Any','') -and [guid]$other.VMCreatorId -ne [guid]$id) { continue }
        if ($null -eq $other.RulePriority -or [uint16]$other.RulePriority -le $Spec.RulePriority) {
            return 'CompetingPolicy'
        }
    }
    # Report loopback separately. This module never changes the VM settings.
    if ([string]$scope.Settings[0].LoopbackEnabled -cne 'False') { return 'HostLoopbackUnexcluded' }
    return ''
}

function Invoke-VirtualIsolation {
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact='High')]
    param(
        [Parameter(Mandatory)][ValidateSet('Wsl2All','HyperVCreator')][string]$Target,
        [guid]$CreatorId,
        [Parameter(Mandatory)][guid]$OwnerToken,
        [ValidateSet('Status','Isolate','Release')][string]$Action = 'Status'
    )
    $ErrorActionPreference = 'Stop'
    $wsl = [guid]'40E0AC32-46A5-438A-A0B2-2B479E8F2E90'
    if ($OwnerToken -eq [guid]::Empty) { throw 'OwnerTokenRequired' }
    if ($Target -eq 'Wsl2All') {
        if ($PSBoundParameters.ContainsKey('CreatorId')) { throw 'WslCreatorIsFixed' }
        $CreatorId = $wsl
    } elseif (!$PSBoundParameters.ContainsKey('CreatorId') -or $CreatorId -in @([guid]::Empty,$wsl)) {
        throw 'ExplicitNonWslCreatorRequired'
    }
    $spec = New-VirtualBlockSpec $CreatorId $OwnerToken
    $result = [pscustomobject]@{
        Target = $Target
        CreatorId = $spec.VMCreatorId
        RuleName = $spec.Name
        RuleState = 'Unknown'
        Coverage = 'Unconfirmed'
        Gap = 'Unverified'
        TrafficVerified = $false
        ProxyVerified = $false
    }
    try {
        $subject = "$Target - ALL guests and ports of creator $CreatorId"
        if ($Action -ne 'Status' -and !$PSCmdlet.ShouldProcess($subject, "$Action outbound quarantine")) {
            $result.Gap = 'Skipped'
            return $result
        }
        $blocks = Get-VirtualBlocks $spec
        if ($Action -eq 'Release') {
            # Removal must still work after guest shutdown or loss of NAT support.
            if ($blocks.Local.Count) {
                Remove-VirtualBlock $blocks.Local[0]
                $blocks = Get-VirtualBlocks $spec
                if ($blocks.Local.Count) { throw 'RemovalUnconfirmed' }
            }
            $result.RuleState = 'Absent'
            $result.Gap = 'NoOwnedRule'
            return $result
        }
        $gap = Get-VirtualGap $spec $blocks
        if ($Action -eq 'Isolate') {
            if ($gap -and $gap -ne 'HostLoopbackUnexcluded') { throw $gap }
            if (!$blocks.Local.Count) {
                Add-VirtualBlock $spec
                $blocks = Get-VirtualBlocks $spec
                $gap = Get-VirtualGap $spec $blocks
            }
        }
        $result.Gap = $gap
        if (!$blocks.Local.Count) {
            $result.RuleState = 'Absent'
            if (!$gap) { $result.Gap = 'NoOwnedRule' }
        } elseif ($blocks.Effective.Count -eq 1 -and [string]$blocks.Effective[0].EnforcementStatus -ceq 'OK') {
            $result.RuleState = 'Active'
            if (!$gap) { $result.Gap = 'TrafficUntested' }
            if (!$gap -or $gap -eq 'HostLoopbackUnexcluded') { $result.Coverage = 'NatOutboundRuleOnly' }
        } else {
            $result.RuleState = 'EnforcementUnconfirmed'
            if (!$gap) { $result.Gap = 'CheckActiveStore' }
        }
        if ($Action -eq 'Isolate' -and ($result.RuleState -ne 'Active' -or
            $result.Gap -notin @('TrafficUntested','HostLoopbackUnexcluded'))) {
            throw "IsolationUnconfirmed ($($result.RuleState), $($result.Gap))"
        }
        return $result
    } catch {
        # A provider can fail after committing. Never roll back by deleting a block.
        if ($Action -ne 'Status') { throw }
        $result.Gap = $_.Exception.Message
        return $result
    }
}

Export-ModuleMember -Function Invoke-VirtualIsolation
