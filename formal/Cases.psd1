@{
    JarSha256 = 'b6cd3c359d6b9f5ee8af6699fb8e0e87606cbbff644954fbe79fd8f4b68da6f7'
    Models = @('ModeSwitch','Resident','CoreUpdate','AppProtection')
    # status 12 = invariant violation. status 13 = temporal property violation.
    # "tests" names the companion Verify-Offline groups. A control must also
    # have a nonempty TLC trace containing the specified action.
    Controls = @(
        @{
            model='ModeSwitch'; id='EARLY_RELEASE'; obligation='VerifiedTakeover'; status=12
            action='LoseReplacement'
            tests=@('AppGuard offline tests','Activation barrier handoff')
            coverage='ModeReleaseBoundary, Test-ActivationHold.ps1'
        }
        @{
            model='ModeSwitch'; id='STALE_ACK'; obligation='CurrentGeneration'; status=12
            action='Confirm'
            tests=@('AppGuard offline tests','Activation barrier handoff')
            coverage='ModeReceiptIsolation, ModeRestartReceipt, Test-ActivationHold.ps1'
        }
        @{
            model='ModeSwitch'; id='LOST_HOLD'; obligation='DurableHold'; status=12
            action='Crash'
            tests=@('AppGuard offline tests','Hot mode handoff')
            coverage='ModeRestartReceipt, Test-HotHandoff.ps1'
        }
        @{
            model='ModeSwitch'; id='SKIP_DRAIN'; obligation='NoOldFlows'; status=12
            action='Drain'
            tests=@('Hot switch selection and connection cleanup','Hot mode handoff')
            coverage='Test-HotConnections.ps1, Test-HotHandoff.ps1'
        }
        @{
            model='ModeSwitch'; id='FALSE_READY'; obligation='ReadySound'; status=12
            action='LoseTun'
            tests=@('Tray status and mode readback','Hot mode handoff')
            coverage='Test-ModeReadback.ps1, Test-HotHandoff.ps1'
        }
        @{
            model='ModeSwitch'; id='NO_RETRY'; obligation='Recovery'; status=13
            action='Settle'
            tests=@('AppGuard offline tests','Legacy Global Protection entry point')
            coverage='ModeReceiptIsolation, Test-LegacyEntry.ps1'
        }
        @{
            model='Resident'; id='RESIDENT_OFF'; obligation='OptInOnly'; status=12
            action='Stop'
            tests=@('AppGuard offline tests','Resident tray decisions','Resident installer safety')
            coverage='ResidentLifecycle, ResidentAuthorization, Test-ResidentTray.ps1, Test-ResidentInstaller.ps1'
        }
        @{
            model='Resident'; id='STALE_RULE'; obligation='StandbyClosed'; status=12
            action='Stop'
            tests=@('AppGuard offline tests','Resident tray decisions')
            coverage='ResidentModeProtection, Test-ResidentTray.ps1'
        }
        @{
            model='Resident'; id='OPEN_FOLLOW'; obligation='FollowHeld'; status=12
            action='Follow'
            tests=@('AppGuard offline tests','Resident tray decisions')
            coverage='ResidentModeProtection, Test-ResidentTray.ps1'
        }
        @{
            model='CoreUpdate'; id='UPDATE_ROLLBACK'; obligation='RetainOnFailure'; status=12
            action='FailedRollback'
            tests=@('Rule core setup and maintenance','Managed core compatibility','Signed core updates')
            coverage='Test-RuleCore.ps1, Test-ManagedCore.ps1, Test-CoreUpdates.ps1'
        }
        @{
            model='AppProtection'; id='STALE_LEASE'; obligation='CurrentLease'; status=12
            action='Deliver'
            tests=@('AppGuard offline tests')
            coverage='StrictRestart, StrictLifecycle, StrictFailures'
        }
    )
}
