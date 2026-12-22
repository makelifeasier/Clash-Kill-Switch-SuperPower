-------------------------- MODULE AppProtection --------------------------
EXTENDS Naturals
\* Optional strict application leases, independent of the machine's mode.
\* Time is abstracted at a watchdog or probe observation, not at wire speed.
\* Evidence counts successful results for this identity since its last reset.
CONSTANT Fault
VARIABLES proxy, probe, matches, evidence, permits, settled
vars == <<proxy, probe, matches, evidence, permits, settled>>
Init ==
    /\ proxy = "up" /\ probe = "none" /\ matches = 0 /\ evidence = 0
    /\ permits = "closed" /\ settled = FALSE
Inc(n) == IF n < 2 THEN n + 1 ELSE 2

StartProbe ==
    /\ proxy = "up" /\ probe = "none"
    /\ probe' = "pending"
    /\ UNCHANGED <<proxy, matches, evidence, permits, settled>>

\* A successful observation pairs the supervised listener, first hop,
\* process/restart, identity, DNS (if configured), deadline and exit checks.
\* The negative control credits a result from an older epoch to this one.
Deliver ==
    /\ probe \in {"pending", "old"} /\ proxy = "up"
    /\ LET good == probe = "pending"
           accept == good \/ Fault = "STALE_LEASE"
           count == IF accept THEN Inc(matches) ELSE matches
       IN /\ matches' = count
          /\ permits' = IF count = 2 THEN "granted" ELSE "closed"
          /\ evidence' = IF good THEN Inc(evidence) ELSE evidence
    /\ probe' = "none" /\ UNCHANGED <<proxy, settled>>

\* A new plan, a proxy restart, or a watchdog detecting expiration resets
\* all prior evidence. A result may still arrive from a sleeping worker.
Isolate(consumed) ==
    /\ ~settled /\ proxy = "up"
    /\ proxy' = "stopped"
    /\ permits' \in (IF permits = "granted" THEN {"closed", "unknown"} ELSE {"closed"})
    /\ probe' = IF consumed \/ probe = "none" THEN "none" ELSE "old"
    /\ matches' = 0 /\ evidence' = 0 /\ UNCHANGED settled

\* A mismatched first hop, exit mismatch, slow response or failed readback.
RejectProbe ==
    /\ probe = "pending"
    /\ Isolate(TRUE)

\* The service owns the dynamic permits. Its process is gone, so there is
\* no outstanding callback. The permanent application deny rules remain.
ServiceDies ==
    /\ ~settled /\ proxy # "offline"
    /\ proxy' = "offline" /\ permits' = "closed" /\ probe' = "none"
    /\ matches' = 0 /\ evidence' = 0 /\ UNCHANGED settled

\* Unconfirmed revocation: the proxy stays stopped. Never report the
\* old lease as valid or re-open before successful cleanup.
RetryRevoke ==
    /\ permits = "unknown" /\ permits' = "closed"
    /\ UNCHANGED <<proxy, probe, matches, evidence, settled>>
Recover ==
    /\ proxy # "up" /\ permits = "closed"
    /\ proxy' = "up"
    /\ UNCHANGED <<probe, matches, evidence, permits, settled>>
Settle == ~settled /\ settled' = TRUE
          /\ UNCHANGED <<proxy, probe, matches, evidence, permits>>
Advance == Recover \/ RetryRevoke \/ Deliver \/ StartProbe
Next == Advance \/ Isolate(FALSE) \/ RejectProbe \/ ServiceDies \/ Settle
Spec == Init /\ [][Next]_vars /\ WF_vars(Settle) /\ WF_vars(Advance)

TypeOK ==
    /\ proxy \in {"up", "stopped", "offline"} /\ probe \in {"none", "old", "pending"}
    /\ matches \in 0..2 /\ evidence \in 0..2
    /\ permits \in {"closed", "granted", "unknown"} /\ settled \in BOOLEAN
CurrentLease == permits = "granted" => proxy = "up" /\ matches = 2 /\ evidence = 2
Quarantine == permits = "unknown" => proxy = "stopped" /\ matches = 0
Revalidated == <>[](permits = "granted")
==========================================================================
