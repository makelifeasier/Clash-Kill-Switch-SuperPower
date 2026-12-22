---------------------------- MODULE CoreUpdate ---------------------------
\* One update request. Repeat by choosing any initial state. Only qualified
\* candidates and protected backups are in scope, represented by booleans.
\* The owner stays alive. Keep the handle ("unknown") on unconfirmed
\* readback. Do not infer packet coverage until a fresh hold is verified.
CONSTANT Fault
VARIABLES phase, source, idle, authorized, approved, inner, outer, image,
          checked, settled
vars == <<phase, source, idle, authorized, approved, inner, outer, image,
          checked, settled>>
Terminal == {"Skipped", "Updated", "Restored", "HandedOff", "Blocked"}
Init ==
    /\ phase = "Review" /\ source \in {"rule", "maintenance"}
    /\ idle \in BOOLEAN /\ authorized \in BOOLEAN /\ approved \in BOOLEAN
    /\ inner = "none" /\ outer = (source = "rule") /\ image = "original"
    /\ checked = TRUE /\ settled = FALSE

\* The user or another worker can change the authorisation or claim the
\* protected mode while the candidate is being fetched, before publication.
Race ==
    /\ ~settled /\ phase \in {"Review", "Locked"}
    /\ \/ (idle /\ idle' = FALSE /\ UNCHANGED authorized)
       \/ (authorized /\ authorized' = FALSE /\ UNCHANGED idle)
    /\ UNCHANGED <<phase, source, approved, inner, outer, image, checked, settled>>

Eligible == idle /\ authorized /\ approved
Lock ==
    /\ phase = "Review" /\ Eligible
    /\ inner' = "held" /\ phase' = "Locked"
    /\ UNCHANGED <<source, idle, authorized, approved, outer, image, checked, settled>>
Skip ==
    /\ phase \in {"Review", "Locked"} /\ ~Eligible
    /\ phase' = IF outer THEN "Blocked" ELSE "Skipped"
    /\ inner' = "none"
    /\ UNCHANGED <<source, idle, authorized, approved, outer, image, checked, settled>>

\* Re-check eligibility and the live image under the mutex before publishing.
Publish ==
    /\ phase = "Locked" /\ Eligible /\ inner = "held"
    /\ phase' = "Inspect" /\ image' = "candidate" /\ checked' = FALSE
    /\ UNCHANGED <<source, idle, authorized, approved, inner, outer, settled>>
Verify ==
    /\ phase = "Inspect" /\ image = "candidate" /\ inner = "held"
    /\ phase' = "Updated" /\ checked' = TRUE /\ inner' = "none"
    /\ UNCHANGED <<source, idle, authorized, approved, outer, image, settled>>
Fail ==
    /\ ~settled /\ phase = "Inspect"
    /\ phase' = "Rollback"
    /\ UNCHANGED <<source, idle, authorized, approved, inner, outer, image, checked, settled>>
FailedRollback ==
    /\ ~settled /\ phase = "Rollback" /\ image = "candidate"
    /\ phase' = "Pending" /\ image' = "unknown"
    /\ inner' = IF Fault = "UPDATE_ROLLBACK" THEN "none" ELSE "held"
    /\ UNCHANGED <<source, idle, authorized, approved, outer, checked, settled>>

\* A lost barrier before stop, publication, start or final readback is
\* a failed operation. Renew only on the recovery path. While renewal is
\* unavailable the original handle is retained without claiming readiness.
LostBarrier ==
    /\ ~settled /\ phase \in {"Locked", "Inspect", "Rollback", "Pending"}
    /\ phase' = "AwaitRenewal" /\ inner' = "unknown" /\ checked' = FALSE
    /\ UNCHANGED <<source, idle, authorized, approved, outer, image, settled>>
WaitForRepair ==
    /\ phase = "AwaitRenewal" /\ ~settled /\ UNCHANGED vars
Renew ==
    /\ phase = "AwaitRenewal" /\ settled
    /\ phase' = IF image = "unknown" THEN "Pending" ELSE "Rollback"
    /\ inner' = "held"
    /\ UNCHANGED <<source, idle, authorized, approved, outer, image, checked, settled>>

\* A missing backup or a changed executable must not lead to blind overwrite.
\* The operator resolves identity/backup issues before recovery may proceed.
Repair ==
    /\ settled /\ phase = "Pending"
    /\ phase' = "Rollback" /\ image' = "candidate"
    /\ UNCHANGED <<source, idle, authorized, approved, inner, outer, checked, settled>>
Restore ==
    /\ phase = "Rollback" /\ inner = "held" /\ image \in {"original", "candidate"}
    /\ phase' = "Restored" /\ image' = "original" /\ checked' = TRUE /\ inner' = "none"
    /\ UNCHANGED <<source, idle, authorized, approved, outer, settled>>
Delegate ==
    /\ phase = "Updated" /\ outer
    /\ phase' = "HandedOff"
    /\ UNCHANGED <<source, idle, authorized, approved, inner, outer, image, checked, settled>>
Settle ==
    /\ ~settled /\ settled' = TRUE
    /\ UNCHANGED <<phase, source, idle, authorized, approved, inner, outer, image, checked>>
Advance == Lock \/ Skip \/ Publish \/ Verify \/ Repair \/ Restore \/ Delegate \/ Renew
Next == Advance \/ Race \/ Fail \/ FailedRollback \/ Settle
        \/ LostBarrier \/ WaitForRepair
        \/ (phase \in Terminal /\ UNCHANGED vars)
Spec == Init /\ [][Next]_vars /\ WF_vars(Settle) /\ WF_vars(Advance)

TypeOK ==
    /\ phase \in Terminal \cup {"Review", "Locked", "Inspect", "Pending", "Rollback", "AwaitRenewal"}
    /\ source \in {"rule", "maintenance"} /\ image \in {"original", "candidate", "unknown"}
    /\ idle \in BOOLEAN /\ authorized \in BOOLEAN /\ approved \in BOOLEAN
    /\ inner \in {"none", "held", "unknown"} /\ outer \in BOOLEAN /\ checked \in BOOLEAN /\ settled \in BOOLEAN
AuthorizedOnly == image = "candidate" => Eligible
RetainOnFailure == ~checked => inner # "none"
NoUnverifiedWrite == inner = "unknown" => phase = "AwaitRenewal" /\ ~checked
RuleEntryGuarded == source = "rule" => outer
VerifiedOutcome == /\ (phase = "Restored" => image = "original" /\ checked)
                   /\ (phase \in {"Updated", "HandedOff"} => image = "candidate" /\ checked)
Completes == <>(phase \in Terminal /\ ~(phase = "Updated" /\ outer))
=========================================================================
