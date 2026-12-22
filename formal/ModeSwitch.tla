--------------------------- MODULE ModeSwitch ---------------------------
\* Contract of a protected hot handoff. The source session is already
\* established. An unprotected first click is intentionally outside this model.
CONSTANT Fault

Modes == {"rule", "global"}
Other(m) == IF m = "global" THEN "rule" ELSE "global"
\* Classes are flows at the selected application's boundary. A route
\* explicitly allowed by Rule is not an unauthorized direct fallback.
Policy(m) == IF m = "rule" THEN {"proxy", "rule-direct"} ELSE {"proxy"}

VARIABLES phase, target, runtime, boundary, outer, held, drained, ticket,
          tun, stopped, settled
vars == <<phase, target, runtime, boundary, outer, held, drained, ticket,
          tun, stopped, settled>>
Workers == {"tray", "service", "core"}
Init ==
    /\ runtime \in Modes
    /\ target = runtime /\ boundary = runtime
    /\ phase = "Ready" /\ outer = FALSE /\ held = FALSE /\ drained = TRUE
    /\ ticket = "none" /\ tun = TRUE /\ stopped = {} /\ settled = FALSE

\* One UI worker enters. Another worker cannot also enter this section.
Begin ==
    /\ phase = "Ready"
    /\ phase' = "Armed" /\ target' = Other(runtime) /\ outer' = TRUE
    /\ UNCHANGED <<runtime, boundary, held, drained, ticket, tun, stopped, settled>>

\* Stage rotates the generation. Only equality matters. A delayed reply
\* from a previous attempt can still arrive with exactly the requested mode.
Stage ==
    /\ phase = "Armed" /\ outer
    /\ held' = TRUE /\ phase' = "Staged"
    /\ ticket' = IF ticket = "none" THEN "none" ELSE "old"
    /\ UNCHANGED <<target, runtime, boundary, outer, drained, tun, stopped, settled>>

\* Collapse an obsolete policy during the mutation to the worst case:
\* no usable replacement. Retain both independent holds.
ChangeRoute ==
    /\ phase = "Staged" /\ held /\ outer
    /\ phase' = "Moved" /\ runtime' = target /\ drained' = FALSE
    /\ boundary' = "none"
    /\ UNCHANGED <<target, outer, held, ticket, tun, stopped, settled>>

Drain ==
    /\ phase = "Moved"
    /\ phase' = "Drained" /\ drained' = (Fault # "SKIP_DRAIN")
    /\ UNCHANGED <<target, runtime, boundary, outer, held, ticket, tun, stopped, settled>>

\* Sample mode/selection, core ownership and the TUN. An invalid sample
\* interrupts the operation. The actuator can lose policy after the sample.
Readback ==
    /\ phase = "Drained" /\ runtime = target /\ tun
    /\ phase' = "Checked" /\ boundary' = target
    /\ ticket' = IF ticket = "old" THEN "old" ELSE "current"
    /\ UNCHANGED <<target, runtime, outer, held, drained, tun, stopped, settled>>

\* Discard a delayed response, then obtain the confirmation for this stage.
FreshConfirmation ==
    /\ phase = "Checked" /\ ticket = "old"
    /\ ticket' = "current"
    /\ UNCHANGED <<phase, target, runtime, boundary, outer, held, drained, tun, stopped, settled>>

LoseReplacement ==
    /\ ~settled /\ phase = "Checked" /\ boundary = "global"
    /\ boundary' = "none"
    /\ UNCHANGED <<phase, target, runtime, outer, held, drained, ticket, tun, stopped, settled>>

\* An awaiting-Global response is not a Ready response. The outer guard
\* may hand off to a verified persistent block while the owner is rebuilt.
AwaitGlobal ==
    /\ phase = "Checked" /\ target = "global" /\ boundary = "none"
    /\ held /\ outer /\ ticket = "current"
    /\ phase' = "Retry" /\ outer' = FALSE /\ ticket' = "old"
    /\ UNCHANGED <<target, runtime, boundary, held, drained, tun, stopped, settled>>

\* Commit must validate the successor at the linearization point. An older
\* observation alone cannot authorize dropping the persistent WFP hold.
Confirm ==
    /\ phase = "Checked" /\ held
    /\ (ticket = "current" \/ (Fault = "STALE_ACK" /\ ticket = "old"))
    /\ (boundary = target \/ Fault = "EARLY_RELEASE")
    /\ phase' = "Released" /\ held' = FALSE
    /\ UNCHANGED <<target, runtime, boundary, outer, drained, ticket, tun, stopped, settled>>

LoseTun ==
    /\ ~settled /\ phase = "Released" /\ tun
    /\ tun' = FALSE
    /\ UNCHANGED <<phase, target, runtime, boundary, outer, held, drained, ticket, stopped, settled>>

\* "Ready" here represents publication from a fresh observation, not the
\* amount of time an old notification may remain visible on the screen.
Publish ==
    /\ phase = "Released" /\ boundary = target /\ ~held
    /\ (tun \/ Fault = "FALSE_READY")
    /\ outer' = FALSE /\ phase' = "Ready" /\ ticket' = "none"
    /\ UNCHANGED <<target, runtime, boundary, held, drained, tun, stopped, settled>>

\* A competing mutation conflicts with the old generation. Drift and failed
\* checks also retain or re-establish the persistent hold before retry.
Reject ==
    /\ ((~settled /\ phase \in {"Staged", "Moved", "Drained", "Checked", "Released"})
        \/ (phase = "Released" /\ ~tun)
        \/ (phase = "Checked" /\ boundary # target))
    /\ phase' = "Retry" /\ held' = TRUE
    /\ ticket' = IF ticket = "none" THEN "none" ELSE "old"
    /\ UNCHANGED <<target, runtime, boundary, outer, drained, tun, stopped, settled>>

\* Each crash can interleave with all stages, including recovery after a
\* different crash. A dynamic Global session dies with its owning tray.
\* Only resident mode covers that loss outside a persistent handoff.
Crash(w) ==
    /\ ~settled /\ w \in Workers \ stopped
    /\ stopped' = stopped \cup {w}
    /\ outer' = (outer /\ w # "tray")
    /\ boundary' = IF w = "tray" /\ boundary = "global" THEN "none" ELSE boundary
    /\ held' = (held /\ ~(w = "service" /\ Fault = "LOST_HOLD"
                         /\ phase \in {"Moved", "Drained"}))
    /\ tun' = (tun /\ w # "core")
    /\ phase' = IF phase = "SessionEnded" \/ (w = "tray" /\ boundary = "global" /\ ~held)
                THEN "SessionEnded" ELSE "Retry"
    /\ UNCHANGED <<target, runtime, drained, ticket, settled>>

\* Restart is not an assertion of immediate network availability. It
\* includes explicit re-entry by the operator and a new verified outer hold.
\* After an ended session, resume analysis only once a durable hold exists.
Retry ==
    /\ phase \in {"Retry", "SessionEnded"} /\ Fault # "NO_RETRY"
    /\ phase' = "Armed" /\ stopped' = {} /\ outer' = TRUE /\ tun' = TRUE
    /\ held' = (held \/ phase = "SessionEnded")
    /\ UNCHANGED <<target, runtime, boundary, drained, ticket, settled>>

Settle == ~settled /\ settled' = TRUE
          /\ UNCHANGED <<phase, target, runtime, boundary, outer, held, drained, ticket, tun, stopped>>
Advance == Stage \/ ChangeRoute \/ Drain \/ Readback \/ FreshConfirmation
           \/ Confirm \/ Publish \/ Retry
Waiting == phase \in {"Retry", "SessionEnded"} /\ UNCHANGED vars
Next == Begin \/ Advance \/ Reject \/ AwaitGlobal \/ LoseReplacement \/ LoseTun
        \/ (\E w \in Workers : Crash(w)) \/ Settle \/ Waiting

\* Stable health, eventual explicit retries and fair execution are liveness
\* assumptions only. Finite prefixes can contain arbitrarily many failures.
Spec == Init /\ [][Next]_vars /\ WF_vars(Settle) /\ WF_vars(Advance) /\ WF_vars(Reject)
Recovery == [](phase # "Ready" => <>(phase = "Ready"))

Allowed == IF outer \/ held THEN {}
           ELSE IF boundary = "none" THEN {"proxy", "rule-direct", "bypass"}
                ELSE Policy(boundary)
TypeOK ==
    /\ runtime \in Modes /\ target \in Modes /\ boundary \in Modes \cup {"none"}
    /\ phase \in {"Ready", "Armed", "Staged", "Moved", "Drained", "Checked",
                  "Released", "Retry", "SessionEnded"}
    /\ outer \in BOOLEAN /\ held \in BOOLEAN /\ drained \in BOOLEAN
    /\ ticket \in {"none", "old", "current"} /\ stopped \subseteq Workers
    /\ tun \in BOOLEAN /\ settled \in BOOLEAN

Covered == phase # "SessionEnded" => Allowed \subseteq Policy(runtime)
\* If there is no installed policy, the outer hold alone cannot cover a crash.
DurableHold == (phase # "SessionEnded" /\ boundary = "none") => held
CurrentGeneration == phase = "Released" => ticket = "current"
VerifiedTakeover == phase = "Released" => boundary = target /\ runtime = target
NoOldFlows == phase = "Released" => drained
ReadySound == phase = "Ready" => tun /\ ~held /\ ~outer /\ stopped = {}
                                  /\ runtime = target /\ boundary = target
=========================================================================
