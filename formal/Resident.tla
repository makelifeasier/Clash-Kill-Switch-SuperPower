----------------------------- MODULE Resident ----------------------------
\* An opt-in survives both kinds of owner loss. A mode change initiated
\* outside the tray is a reservation only, never permission to send.
CONSTANT Fault
VARIABLES intent, persistent, boot, mode, lease, workers, command,
          hold, verified, settled, pending
vars == <<intent, persistent, boot, mode, lease, workers, command,
          hold, verified, settled, pending>>
Actors == {"service", "tray", "core"}
Modes == {"rule", "global"}
Commands == {"enable", "disable", "rule", "global", "standby"}
Owner(m) == IF m = "rule" THEN "service" ELSE "tray"
Init ==
    /\ intent = FALSE /\ persistent = FALSE /\ boot = FALSE
    /\ mode = "off" /\ lease = "none" /\ workers = Actors
    /\ command = "none" /\ pending = FALSE /\ hold = FALSE /\ verified = TRUE /\ settled = FALSE

Request ==
    /\ command = "none" /\ workers = Actors /\ verified
    /\ command' \in Commands /\ hold' = TRUE
    /\ UNCHANGED <<intent, persistent, boot, mode, lease, workers, verified, settled, pending>>

Follow ==
    /\ command = "none" /\ workers = Actors /\ verified /\ ~pending
    /\ persistent /\ ~hold /\ mode \in Modes /\ lease = mode
    /\ command' = IF mode = "global" THEN "rule" ELSE "global"
    /\ hold' = (Fault # "OPEN_FOLLOW") /\ pending' = TRUE
    /\ UNCHANGED <<intent, persistent, boot, mode, lease, workers, verified, settled>>

Commit ==
    /\ command # "none" /\ workers = Actors /\ verified /\ hold
    /\ LET want == IF command = "enable" THEN TRUE ELSE IF command = "disable" THEN FALSE ELSE intent
           route == CASE command \in Modes -> command
                      [] command = "standby" -> "off"
                      [] OTHER -> mode
       IN /\ intent' = want /\ persistent' = want /\ boot' = want
          /\ mode' = route /\ lease' = IF route \in Modes /\ want THEN route ELSE "none"
    /\ hold' = FALSE /\ command' = "none" /\ pending' = FALSE
    /\ UNCHANGED <<workers, verified, settled>>

Stop(gone) ==
    /\ ~settled /\ gone \subseteq workers /\ gone # {}
    /\ workers' = workers \ gone
    /\ mode' = IF "tray" \in gone /\ mode = "global" THEN "off" ELSE mode
    /\ lease' = IF Owner(lease) \in gone /\ ~(Fault = "STALE_RULE" /\ lease = "rule") THEN "none" ELSE lease
    /\ persistent' = (persistent /\ ~(Fault = "RESIDENT_OFF" /\ "tray" \in gone))
    /\ verified' = FALSE /\ command' = "none"
    /\ UNCHANGED <<intent, boot, hold, pending, settled>>

Uncertain ==
    /\ ~settled /\ verified
    /\ verified' = FALSE /\ hold' = TRUE
    /\ UNCHANGED <<intent, persistent, boot, mode, lease, workers, command, settled, pending>>

Inspect ==
    /\ ~verified \/ workers # Actors
    /\ verified' = TRUE /\ workers' = Actors
    /\ hold' = (command # "none" \/ pending \/ hold)
    /\ UNCHANGED <<intent, persistent, boot, mode, lease, command, pending, settled>>

Settle == ~settled /\ settled' = TRUE
          /\ UNCHANGED <<intent, persistent, boot, mode, lease, workers, command, hold, verified, pending>>
Advance == Commit \/ Inspect
Next == Request \/ Follow \/ Advance \/ Uncertain \/ (\E gone \in SUBSET Actors : Stop(gone)) \/ Settle
Spec == Init /\ [][Next]_vars /\ WF_vars(Settle) /\ WF_vars(Advance)

TypeOK ==
    /\ intent \in BOOLEAN /\ persistent \in BOOLEAN /\ boot \in BOOLEAN
    /\ mode \in Modes \cup {"off"} /\ lease \in Modes \cup {"none"}
    /\ workers \subseteq Actors /\ command \in Commands \cup {"none"}
    /\ hold \in BOOLEAN /\ verified \in BOOLEAN /\ settled \in BOOLEAN /\ pending \in BOOLEAN
OptInOnly == (persistent = intent) /\ (boot = intent)
MutualExclusion == lease # "none" => lease = mode /\ persistent
StandbyClosed == lease # "none" => Owner(lease) \in workers
FollowHeld == pending => hold
Responds == [](command # "none" => <>(command = "none"))
Recovers == [](~verified => <>verified)
=========================================================================
