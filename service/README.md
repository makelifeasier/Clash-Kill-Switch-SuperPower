# Application Protection (MihomoAppGuard)

Application Protection restricts **selected programs** so that they can reach the network only through a
dedicated, pinned protected proxy. It is an explicit opt-in next to the existing **Global Protection**
(`Clash-Kill-Switch.ps1`/`Tray.ps1`), which keeps its defaults and behavior. Unselected programs keep
ordinary internet, domestic and LAN access.

See the release notes for tested scope and `tests/guest/README.md` for the guest matrix.

On first apply with no existing filters, AppGuard commits selected-identity block rules before
proxy file trust checks, DNS port checks and proxy initialization. A second transaction replaces
the temporary rules with the full plan. Reconfiguration, restart and handover preserve existing
coverage. If setup fails, the previous state is restored. A failed cleanup reports inconsistent
or unexpected rules. The initial block does not cover the time before its commit, the later
system DNS fence or package tags that have yet to be deployed.

## Components

| Path | Role |
| --- | --- |
| `service/AppGuard.Policy.cs` | Machine policy schema (v1), strict JSON, validation, schema 0 (prototype) migration |
| `service/AppGuard.Plan.cs` | Pure rule plan, product keys, invariants, arbitration simulator |
| `service/AppGuard.Wfp.cs` | WFP executor: provider, sublayer, transactions, ownership-scoped cleanup, layer/field self-check |
| `service/AppGuard.Net.cs` | Owner-PID socket tables; listener ownership, first-hop and selected-socket classifiers |
| `service/AppGuard.Verify.cs` | Protected proxy supervisor, config lint, file trust, egress observer, drift tracker |
| `service/AppGuard.Strict.cs` | Strict exit checks, expiry, temporary permits and isolation |
| `service/AppGuard.Ownership.cs` | Reserved targets, migration and desktop relay conflicts |
| `service/AppGuard.Ipc.cs` | Named pipe protocol, ACL, authorization, client with server-image check |
| `service/AppGuard.Engine.cs` | Single writer: apply/disable/reconcile/self-heal, status |
| `service/AppGuard.Service.cs` | `MihomoAppGuard.exe`: service, session host, CLI |
| `TrayView.ps1` | Windows Forms controls and status rendering. The tray verifies its path before loading. |
| `AppProtection.ps1` | Tray page (dot-sourced by `Tray.ps1`) |

## Rule ownership

* One writer. The `MihomoAppGuard` service (LocalSystem) owns persistent application rules. When service
  hosting is turned off, a tray-bound session host (`MihomoAppGuard.exe --session --parent <trayPid>`) owns
  dynamic rules instead. The tray and CLI only send requests.
* Product objects: persistent provider `e9a95a75-8a7f-4e77-8292-ab2e24cf0346` and sublayer
  `0eab61bb-6874-4726-a348-8c3f7db5b8a7` (weight `0xF002`); session provider `981d1355-…` and sublayer
  `c51d616a-…`. Filter keys are deterministic in namespace `a69cea08-…` (byte 12: 1 persistent, 2 session;
  byte 13: identity kind; bytes 14–15: slot and rule).
* Cleanup removes only objects that are in a product sublayer, reference a product provider, or carry a
  product key (`WfpRuleExecutor.Classify`). Global Protection slots (`f0b8df84-…ca/cb`) and
  Native-Claude-Guard (`65f4797f-…`) are never touched.
* The provider deliberately names no service: BFE can load a provider's filters disabled at boot when its
  named service is not auto-start. Filters that BFE reports as disabled are counted as missing and re-added.
* Machine state lives in `%ProgramData%\MihomoKillSwitch`, which the service locks at start (owner
  Administrators, protected DACL for SYSTEM and Administrators only, including `pending\` and `protected\`).
  A policy file that is not admin-only is not loaded, the tray refuses to stage changes into an unlocked folder,
  and Global Protection ignores an untrusted policy file.
* The dedicated proxy runs in a kill-on-close job, so it never outlives its host (stop, crash, or a session host
  killed by the tray).
* Replacement is one WFP transaction: ensure provider/sublayer, delete owned filters, add the new plan,
  commit. Any failure aborts; the previous rules stay. If saving the policy fails after commit, the previous
  plan is re-applied. If that also fails, status reports `Inconsistent`.
* Global and application modes operate independently. Global Protection retains its original allow list
  and can block the dedicated proxy while both modes are enabled. Application policy does not add global
  exceptions.
* Service-to-session handover requires the complete requested session plan and matching application IDs.
  Each filter carries a policy fingerprint and rule-format marker to detect a stale plan with the same keys.

## Rules for one selected identity

| Layer | Action | Conditions |
| --- | --- | --- |
| ALE connect v4 | permit (w15) | app ID, loopback flag, `127.0.0.1`, TCP, protected port |
| ALE connect v4 / v6 | block (w1) | app ID |
| ALE recv-accept v4 / v6 | permit (w15) | app ID, loopback flag |
| ALE recv-accept v4 / v6 | block (w1) | app ID |

Protected proxy image: connect permits to each configured first hop (address, port, protocol), everything
else blocked; inbound only from loopback. **Listener ownership:** `ALE_AUTH_LISTEN` v4/v6 permit for the proxy
image on the protected port, block for every other image on that port. The TCP receive/accept layer also
blocks new flows to foreign listeners that bound the port before install. Existing flows require guest tests.

Selected programs default to **no** direct domestic or LAN exceptions. No exception mechanism is implemented.

## Listener trust boundary

A loopback address and port authorize a socket but do not identify the listener. The protected path is
therefore a **dedicated Mihomo copy** under `<install>\protected\`, started by the host with an
admin-only config, and:

1. WFP limits egress to configured first-hop address, port and protocol tuples. Configure the chain without
   DIRECT fallback. Tuple matching cannot distinguish a direct request to an allowed tuple from a chain hop;
2. WFP reserves the protected port at listen and receive/accept. Restrict the dedicated executable to
   admin/SYSTEM write and execute rights before opt-in. The default Program Files executable ACL is
   insufficient if it allows standard users to start the dedicated copy;
3. the host checks the listener owner PID → image at start and in status, refuses to start when the port is
   occupied or another instance of the image runs outside the host, and restarts it with backoff on exit;
4. the egress checker confirms the accepted TCP tuple belongs to the supervised PID before sending CONNECT;
5. config drift (hash change since start) is reported; the running process keeps its start-time config.

A shared Mihomo instance (for example Clash Verge's core) is never accepted as the protected proxy.

## Identities

* Exact normalized Win32 path of the image that opens the socket (`FwpmGetAppIdFromFileName0`). Paths must be
  absolute drive-letter paths on fixed drives; UNC, device, stream, relative, 8.3 and non-canonical forms are
  rejected. Duplicates are rejected by path and by resolved app ID (hard links, aliases).
* Helpers (for example `msedgewebview2.exe`) need an explicit Helper role and acknowledgement: every program
  that delegates to them is restricted, and requests they do not carry are not covered. `svchost.exe`,
  shells and desktop hosts are refused.
* Select the current ChatGPT package (`OpenAI.Codex_2p2nqsd0c76g0`) from **Add app**.
  In schema 1 JSON, use an application entry with
  `PackageFamily` as its identity, in place of `Path`. AppGuard uses the package SID for
  sockets classified under that SID and an AppId tag policy keyed to the package family for
  full-trust package processes. The tag covers native processes across updates within the
  same family. Once the tag policy is installed, AppGuard restarts any registered supported
  packaged helper service that needs the tag and checks the live package identities. Helpers
  outside the selected package family require their own selection. The live socket audit
  measures Win32 paths only.
  For manual launch, close the app, configure an HTTPS observer and expected exit IPs,
  then click **Verify now**. Run the command below as an ordinary desktop user within
  60 seconds and while any strict authorization is valid. The helper rechecks
  package membership, process state, active rules, listener, first hop, expected exit and any
  configured system DNS protection before requesting activation with a per-launch HTTP proxy.
  A running package, stale evidence, unobservable UDP-only first hop or missing observer blocks launch.

  ```powershell
  .\MihomoAppGuard.exe --launch-protected-package OpenAI.Codex_2p2nqsd0c76g0
  ```

  Add `--session` if session hosting is active. The WFP rules block direct application TCP
  and UDP. `NativeIceAddressPrivacy = APP_CONTROLLED` scopes this guarantee to sockets.
  ICE candidate addresses and SDP are controlled by the client and can be sent inside
  allowed encrypted connections. In a guest test, the current ChatGPT renderer generated
  literal local IPv4 and IPv6 candidates with the WFP rules active. Chromium command-line
  switches did not suppress those candidates. Candidate privacy requires support from the
  client or its runtime.
* Browsers: selecting `chrome.exe`/`msedge.exe` covers every profile and tab of that installation, because
  their network service runs in the same image. A single profile cannot be selected.
* A missing executable keeps its rules (they match the path if the file returns); status reports it. If startup
  cannot re-validate the stored policy, the service retains installed restrictions, reports `Inconsistent`,
  and keeps the protected proxy stopped until a valid policy is applied.

## Status

`RulesActive`, `IdentityVerified` and `ProxyListenerVerified` describe local state. `ProxyPathVerified`
requires a trusted listener and matching last checks for the current proxy process and policy. `LaunchPathVerified` also requires a first-hop match sampled while the same observer tunnel was open.
First-hop and egress checks are also reported separately, with verdicts `Match`, `Mismatch`, `MissingExpectation`, `NoActiveUpstream`,
`NotObservable`, `ProxyUnavailable`, `ProxyRefused`, `Timeout`, `TlsFailure`, `HttpError`, `Malformed`,
and `DRIFT`/`RECOVERED` events. An exit-IP match is an address match only; it does not establish route
attribution or address type. Observed addresses are never logged; a per-run keyed tag is shown instead.
Verification.PeriodicExit defaults to false, including for existing ordinary policies with a saved URL.
Without opt-in, only explicit verification (including safe launch) contacts a configured observer.
Local listener and first-hop monitoring continue. Set the boolean to true with an HTTPS observer to
schedule advisory checks after 20 seconds and then at IntervalSeconds (default 300, range 60–3600).
An advisory failure does not revoke rules. Strict mode always monitors on its own timer regardless
of this flag. Status reports effective PeriodicExit and ObserverConfigured separately from
the last EgressCheck result. Older services reject the new field. Clear it before downgrading.

In the default mode, verification is advisory. Windows DNS Client is reported `NOT_PROTECTED` by default.

## Optional strict exit protection

Set `Verification.StrictExit` to `true` in a schema 1 policy. Supply `ServiceHosting=true`,
an HTTPS `ObserverUrl`, at least one trusted `ExpectedExitIps` address and an observable TCP first hop.
Missing or false `StrictExit` preserves ordinary behavior and the ordinary policy fingerprint.
An administrator must explicitly disable an active strict policy before selecting ordinary or session hosting.

The service installs persistent blocks for selected applications and their tagged package processes.
Before release the dedicated proxy can reach its pinned first hops so that AppGuard can verify a fresh
HTTPS CONNECT tunnel. Two consecutive matches on the same supervised process and policy grant temporary
WFP loopback permissions. Every accepted observer address must belong to the configured set. A healthy
proxy by itself cannot authorize selected traffic. A service process exit closes the dynamic session.
A new service instance always starts with zero successful checks.

| Setting | Strict behavior |
| --- | --- |
| Schedule | Target a new round 1 second after the previous start while authorized, 2 seconds while isolated. Each configured host gets its own request per round. A one-shot timer wakes the service at the next deadline. Probes never overlap. A slow successful check can leave the next one due immediately. The ordinary `IntervalSeconds` applies only outside strict mode. |
| Validity | An active lease lasts 3 seconds from the start of the last accepted round, using both elapsed time and UTC. The first match while isolated is retained for at most 6 seconds and grants no access. A separate one-second watchdog checks the lease while the observer request is running. |
| Timeout | The entire round has a 3-second budget at most. The watchdog can revoke and stop the proxy while the call is still blocked. A late return cannot authorize or count toward recovery. |
| Confirmed failure | An exit mismatch, changed proxy process, first-hop mismatch, incomplete rules or invalid verification result triggers isolation. |
| Recovery | Recheck the rules, identity, listener, live upstream and exit on two separate fresh probes matching the same expected exit. A failed probe resets the recovery count. |

Set `Verification.CrossCheckUrl` to a trusted HTTPS source-IP echo on the actual business host.
Set `Verification.BusinessHost` to that URL's DNS hostname (ASCII, no trailing dot). It must differ
from the primary host. The tray derives it from the business URL you enter. An ordinary web page
cannot satisfy the check. This endpoint also sees your exit address and request times. The primary is checked first.
The second tunnel must pass its own proxy, first-hop and TLS checks within the same deadline.
The two addresses must match the same entry in `ExpectedExitIps`, even if the list allows multiple
addresses. Two agreeing requests count as one round. Removing the second endpoint from an active
policy requires explicit disable first. Legacy policies without a declared business host retain
their persistent blocks and report `BusinessCheckRequired`. Enter the business URL to resume.
Even two matching echoes cannot establish the route of another request to the same host.

If the proxy's live upstream differs from the configured first hop, the service requests isolation
before sending the observer GET. For HTTPS replies with a unique valid `Content-Length`, it reads the
specified byte count and can evaluate the reply while the connection is still open. The 16 KiB bound
covers headers and body together. Responses without a length require EOF. Transfer encoding, duplicate
lengths, invalid lengths and truncated bodies are rejected.

Isolation revokes the temporary permissions and shuts down the dedicated proxy to break established
streams. If session close fails, after attempting proxy shutdown the service also tries to remove
each temporary permit by the runtime ID returned by WFP, within the same dynamic session.
This does not confirm isolation. Close must succeed on retry and the filters must be read back
before the proxy can restart. A new supervised process may probe again. A changed proxy configuration requires reapplication.
With system DNS enabled the Windows DNS Client exception is also temporary. During isolation, ordinary
Windows DNS Client lookups for the entire machine can therefore fail. The observer's hostname travels in
the CONNECT request to the protected proxy. Configure that proxy with a usable independent resolution path.

Read `Status.StrictExit`, `StrictState` (`Off`, `Isolated`, `Checking`, `Ready`, `Pending` or
`IsolationFailed`), `StrictReason`, `StrictIsolated`, `StrictValidUntilUtc` and `StrictSuccesses`.
`StrictIntervalSeconds` and `StrictValiditySeconds` describe an active lease. See `StrictRecoveryIntervalSeconds`, `StrictFirstMatchValiditySeconds`, `StrictRecoveryMatches` and `StrictObserverCount` for the other limits.
`RulesActive` can be true during isolation. `StrictIsolated` requires verified blocking rules and no
active dynamic lease. `IsolationFailed` means the service could not confirm the expected restrictions.
Treat any state other than `Ready` as unavailable for strict safe launch.
If a probe finishes while the service is reading status, the captured launch proof can still
be absent. The service then reports `Pending` with `VerificationRequired` and clears both
path proofs for that response. A fresh status read must independently confirm readiness.
Reading status does not extend the lease or grant permission.

Before the observer GET, the strict check rejects a stale generation, a changed proxy, an
expired deadline or an unconfirmed live first hop. An HTTP error header ends observation
without waiting for a delayed error body. A matched observer can still miss split routing.

For a current strict policy, `Status.StrictTiming` provides diagnostic ticks on the local monotonic clock.
Divide differences by `Frequency` to get elapsed seconds. At isolation of an open lease, the service saves
`PriorMatchStart` (start of the last accepted probe), `ProbeStart` (start of the probe in progress) and
`ProbeReturn` (when the observer call returned, if recorded before isolation). A timeout can leave
`ProbeReturn` at zero. These ticks describe local calls, including manual checks. They do not date an
upstream switch. `Detected` records the decision to isolate an open lease.
`RevokeStart`, `Revoked` and `Stopped` record the first attempt, successful lease close and confirmed proxy stop.
`IsolationConfirmed` records a subsequent read on a fresh WFP handle that found every expected lease key absent.
A remaining key or a read error keeps the proxy stopped and blocks policy replacement or release until a retry succeeds.
This local timestamp does not confirm full rule integrity or remote receipt. Check `StrictState` separately.
Before restarting, the service checks persistent filters and application identities independently.
A failed check (`BaseReadbackFailed`) keeps the proxy stopped until verification succeeds.
Missing base filters also trigger isolation before the first lease, without inventing a revocation time.
If supervision observes a dead proxy first, it must retire any previous lease before starting a replacement.
`LastIsolation` identifies the trigger. `Match1`, `Match2` and `Granted` track verification and permission readback.
Zero means no recorded observation. A failed attempt can leave earlier values in place. Correlate each
event with the current service instance, policy, state and test interval. These values stay in memory
and cannot establish delivery time at a remote receiver.

`Status.ExitVerificationScope` is `ObserverRequestOnly` for an enabled policy with an observer and `None`
otherwise. `Ready` and `LaunchPathVerified` do not attest the exit used by another destination. An upstream
that sends the observer through A and application traffic through B can keep returning matches indefinitely.
Pinning the final exit for all destinations requires upstream enforcement. Verify business traffic with
independent receiver logs for each request, separating new and established connections.

The probe interval, response budget and validity period are not bounds on the time to confirmed isolation.
Traffic may pass before detection. Scheduling, rule operations and proxy shutdown also take time. Local
status cannot establish whether a remote peer received data from a write that failed or got no reply.

## Desktop protection migration

Claude, Cowork and the dedicated browser installations belong to Claude Desktop Protection.
AppGuard rejects new assignments for those targets. The installed desktop protection configuration
reserves both `RelayPort` and `CagePort`, even if those listeners are temporarily stopped. A retained
configuration after uninstall releases both reservations. Legacy desktop application filters reserve
port 18447. AppGuard reads those filters without modifying them, and an empty legacy sublayer leaves
the port available. A foreign or unidentified TCP listener on the selected port prevents takeover.
During host handover a matching dedicated image can keep its listener. Once the proxy is supervised,
the listener must match the supervised PID as well. Ordinary Firefox installations remain selectable.

If a startup conflict prevents the service from matching the policy to its installed rules, it keeps
those rules and refuses replacements that could not be rolled back. Resolve the conflict and restart
the service to recheck the saved policy, or explicitly disable it during migration.

`--status` exposes `Status.OwnershipConflicts` and
`Status.LegacySpecializedPolicy`. If a legacy application policy is present, installed filters stay
in place and the generic service declines to take it over. Inspect the old policy and use the original
owner's explicit `--disable` during a planned migration.

The managed-core protocol retains an empty `claudeHosts` array for new global and rule policies.
A legacy nonempty list prevents replacement until an administrator explicitly uses
`--mode-interlock-off`. The old `--claude` option and specialized package launch are unavailable.
`--mode-interlock-status` returns top-level `ProtectionReady` only for a verified matching Global or
Rule WFP boundary with no hold or legacy policy. It reports the mode boundary independently of public
exit verification. Local users can read both status commands without elevation.

## Opt-in system DNS protection

The `ProtectSystemDns` policy field and the system DNS checkbox default to off. The option
requires service hosting and affects Windows DNS Client queries from all apps. It installs an owned
Windows NRPT root rule for `127.0.0.1`. The persistent WFP fence lets the DNS Client service use
the dedicated IPv4 loopback resolver on port 53 and denies its other outbound traffic. The rules
reserve the DNS bind and receive paths, including TCP and UDP. Explicit disable removes the owned
NRPT route and then the WFP rules. Emergency cleanup does the same even when the app service is
unavailable. Existing NRPT policies are preserved. A competing root policy fails activation, and
more-specific policies may make those namespaces unavailable with the DNS fence on.

The dedicated Mihomo config must include `dns.enable: true` and `dns.listen: 127.0.0.1:53`
in its `dns` section. Configure its upstream to use the intended chain. For example,
`'https://resolver.example/dns-query#second'` names a DoH endpoint and an existing second-hop
policy called `second`. Configure bootstrap resolution and use literal proxy endpoint
addresses where possible. The core's WFP rules still restrict all actual egress to approved first hops.
`SystemDnsRouteVerified` and `DnsListenerVerified` report the applied local policy and listener,
while the separate first-hop and egress checks describe the protected proxy path.

If the dedicated resolver or its upstream fails, uncached Windows system lookups can fail.
Unselected applications retain their own direct socket access. Their lookups also use the
dedicated resolver when they call Windows DNS Client. LAN names need an upstream that knows
the relevant zones. An unselected app's independent DNS stack is outside this option.

## Lifetime

| Event | Service hosting on | Service hosting off |
| --- | --- | --- |
| Tray exits | rules stay | rules end |
| Service stop, crash, upgrade | rules stay; selected apps fail closed until the proxy returns | n/a |
| Reboot | persistent rules reload with BFE; window before BFE is unverified | rules end |
| Explicit disable | rules removed | rules removed |
| Uninstall | refused while rules exist | refused while rules exist |

## Commands

```powershell
$g = 'C:\Program Files\Mihomo-Kill-Switch\MihomoAppGuard.exe'
& $g --status                 # any local user; no addresses in output
& $g --apply C:\path\policy.json   # elevated administrator
& $g --verify-now             # elevated
& $g --disable                # elevated; explicit user disable
& $g --emergency-remove       # elevated; works without the service; safe to repeat
& $g --uninstall-check        # exit 0 when no application rules remain
```

Add `--session` to talk to the tray-bound session host.

## Not covered (reported as such)

DNS through the Windows DNS Client when the separate option is off; delegated requests by unselected
process identities; browser ICE candidate address disclosure; ICMP/raw sockets
(unverified); boot window before BFE loads persistent filters and BFE interruption (unverified); flows
authorized before a commit depend on ALE reauthorization (guest matrix). The dedicated proxy runs as a child
of the LocalSystem service; running it under a less privileged account is a follow-up.

## Cleanup and rollback

1. Tray → App Protection → Disable, or `MihomoAppGuard.exe --disable`.
2. If the service is broken: `MihomoAppGuard.exe --emergency-remove` (repeatable). It stops the service
   (otherwise its self-heal would reinstall the rules), marks the policy disabled, and deletes product filters, the product sublayer and provider, and leftover prototype filters.
   Session-hosted rules end when their tray exits.
3. Check: `MihomoAppGuard.exe --uninstall-check` exits 0; `netsh wfp show filters` lists no product key.
4. Uninstall removes the service only if its registered command matches the installed service binary.
   Under `%ProgramData%\MihomoKillSwitch`, it removes the application and mode policies, recognized
   pending policy files, the dedicated interlock marker and proxy caches identified by matching
   `.owned` receipts. It removes directories only when empty. The user's protected proxy config is kept.
   After upgrading from v1.9.0, check for `protected-run\cache.db` directly under the work directory.
   This older cache has no ownership receipt and can survive uninstall. Interactive setup reports the retained path. Silent uninstall shows no dialog. Treat it as private data.
   Verify its origin before removal. Do not delete unknown files or purge the directory recursively.
5. In a guest, revert to the snapshot if anything above fails.


### Resident handoffs in v1.9.0

The administrator-only follow request consumes a live mode generation and requires a verified resident floor, a healthy outgoing mode and an opposite Rule or Global target. The reply reserves a selection under a persistent traffic hold. It cannot confirm a switch. The tray verifies the saved and active Verge modes, stages the target and requires a fresh core confirmation. Old generations, conflicting requests, Direct and TUN changes cannot use this route to release the hold.

The service keeps a dynamic WFP lease for Rule. Permanent filters and boot filters remain installed. The verified core can perform rule-directed DIRECT routing over IPv4. Other applications must use TUN or a local proxy, subject to their independent restrictions. Physical IPv6 stays blocked. Losing the lease blocks external traffic until a new handoff. The status reply exposes a bounded list of in-memory state codes and local times only.
