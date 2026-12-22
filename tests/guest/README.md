# Guest test matrix: application protection

These tools exercise the application protection feature (MihomoAppGuard service, WFP sublayer `0eab61bb-6874-4726-a348-8c3f7db5b8a7`, provider `e9a95a75-8a7f-4e77-8292-ab2e24cf0346`) inside a disposable Windows guest. They change WFP policy, kill product processes and edit the protected proxy config. Never run them on a real workstation.

| File | Purpose |
| --- | --- |
| `GuestProbe.cs` | One probe binary, copied to `SelectedProbe.exe` (selected identity) and `ControlProbe.exe` (unselected positive control). |
| `EchoPeer.cs` | TCP/UDP echo peer (IPv4 and IPv6) for lab machines beyond each guest interface. Logs `utc,proto,remote,token`. |
| `Invoke-GuestMatrix.ps1` | Orchestrator: guards, captures, phases, both identities per case, `results.csv` and `verdict.json`. |
| `guest-config.example.json` | Example orchestrator config using documentation addresses only. |

## Preconditions

1. **Guest only.** A disposable Windows 10 2004+ or Windows 11 guest. No real accounts, subscriptions or credentials on it. The orchestrator refuses to run unless `-GuestConfirmed` is passed, `$env:COMPUTERNAME` equals `-ExpectedComputerName`, the config contains `"guestOnly": true`, the console is elevated, and the operator types the `-SnapshotName` value. The confirmation is written to `run-info.txt` and to a `preflight-guards` row in `results.csv`.
2. **Snapshot.** A snapshot of the guest taken after installing the product and before the run. Confirm you can revert it from the hypervisor.
3. **Console.** Hypervisor console access to the guest (not only RDP or SSH through the guest network, which the tests may break).
4. **Rollback point confirmed.** You know the emergency command (`MihomoAppGuard.exe --emergency-remove`) and the snapshot revert steps below.
5. **Lab peers.** One EchoPeer beyond each physical interface (and one reachable through the TUN path), on lab addresses you control. Use `--redact-remote` on any peer reachable from outside the lab, so peer logs never hold a real egress address.
6. **Global mode off** for the automated run, unless a row says otherwise. Global and application protection are separate sublayers and a block in either wins, so a global block makes positive controls fail; the affected rows then report INCONCLUSIVE, not PASS.
7. **Policy file.** An `app-policy.json` (schema in `service/AppGuard.Policy.cs`, `SchemaVersion` 1) that selects exactly the `SelectedProbe.exe` path and a dedicated protected proxy, with `Enabled: true` and `ServiceHosting: true`. It must not select `ControlProbe.exe`. Keep it outside the output directory; the orchestrator never copies it into results.

## Build and run

On the guest, elevated:

~~~powershell
$csc = Join-Path $env:windir 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
& $csc /nologo /target:exe /out:C:\GuestTest\bin\GuestProbe.exe .\tests\guest\GuestProbe.cs
Copy-Item C:\GuestTest\bin\GuestProbe.exe C:\GuestTest\bin\SelectedProbe.exe
Copy-Item C:\GuestTest\bin\GuestProbe.exe C:\GuestTest\bin\ControlProbe.exe
~~~

The orchestrator can build missing probes. Rebuild both copies after a source change. It checks that both binaries have the same digest. An old binary that does not log attempts cannot provide evidence for a transition.

On each Windows peer (on a Linux peer, `mcs EchoPeer.cs` with Mono works too):

~~~powershell
& $csc /nologo /target:exe /out:EchoPeer.exe EchoPeer.cs
.\EchoPeer.exe --log peer-a.csv --tcp 7001,53 --udp 7002,53 --redact-remote
~~~

Start with an empty output directory. In `guest-config.example.json`, replace the documentation addresses and enter the distinct numeric `pktmonComponentId` values from `pktmon list` for all traffic interfaces. Put the primary dual-stack test interface first. Use an isolated guest with no other packet collection active. Never include public addresses, private keys, or actual production proxy credentials in a public report.

Run the matrix in that guest.

~~~powershell
.\tests\guest\Invoke-GuestMatrix.ps1 -GuestConfirmed -ExpectedComputerName GUEST-AG01 -SnapshotName pre-appguard-matrix `
    -ConfigPath C:\GuestTest\guest-config.json -OutputDirectory C:\GuestTest\results\run1
# optional: -Case ipv4-*,existing-tcp     (wildcards; manual rows follow the same filter)
# re-score later without touching the guest:
.\tests\guest\Invoke-GuestMatrix.ps1 -EvaluateOnly -ConfigPath C:\GuestTest\guest-config.json -OutputDirectory C:\GuestTest\results\run1
~~~

At the end the script asks you to stop the peers and copy their CSV logs into `peerLogDirectory`. It then searches them and the captures for each probe's tokens and writes `results.csv`.

Probe CLI (exit 0 success, 1 failure, 2 usage; CSV `utc,pid,image,mode,result,local,remote,token`):

~~~text
GuestProbe tcp|udp TARGET PORT SOURCE|any ATTEMPTS
GuestProbe hold-tcp|hold-udp TARGET PORT SOURCE|any SECONDS [STOPFILE]
GuestProbe watch-tcp|watch-udp TARGET PORT SOURCE|any SECONDS [STOPFILE]
GuestProbe dns-raw-udp|dns-raw-tcp RESOLVER NAME     (queries A and AAAA for <token>.NAME)
GuestProbe dns-system NAME                           (Windows DNS Client lookup of <token>.NAME; prints count only)
GuestProbe proxy-https PROXYPORT HOST PATH           (CONNECT via 127.0.0.1:PROXYPORT, TLS; prints status + body SHA256 tag)
GuestProbe icmp TARGET                               (token in the echo payload)
GuestProbe listen PORT [SECONDS]                     (127.0.0.1, ::1, 0.0.0.0, :: ; with SECONDS holds the loopback pair)
~~~

Tokens are `gp` + 32 hex characters, fresh for every send.

## Evidence and verdict rules

The matrix assigns a fresh run ID. Each token joins its send attempt, completion and receiver observations without relying on the clock of another machine. `raw-runs.json` has the run ID, completion marker, capture digests, sampled flow boundaries and evidence. `results.csv` adds the run ID, UTC boundaries, overlap attempt count, and separate receiver and capture overlap counts. `verdict.json` reports failure if any row fails, or INCONCLUSIVE when any row still needs evidence or manual review. A filtered run covers the selected cases and their required controls. Selecting `existing-tcp` or `existing-udp` also runs the corresponding fresh IPv4 and IPv6 tests on the primary interface after the retry. A preflight-only run never passes.

* **A timeout alone never yields PASS.** A denied application flow needs matching unselected control traffic in the same case, phase, interface, family, and protocol. Verify all control tokens in the independent receiver log (when applicable), combined capture and requested component capture. The transport and destination port must match the peer log. Missing evidence, a failed control, a binding error or a missing IPv6 path gives INCONCLUSIVE. A prohibited token at a peer or in any capture, or a selected echo reply, gives FAIL even if a separate control failed. TCP stays MANUAL for payload-free SYN and other tuple checks. ICMP and the physical route of HTTPS also need separate corroboration.
* **First application with running processes.** The service requires newly selected applications to close before enabling protection. With both probes running, the first request must return exit 1 and `invalid_policy` with the close-and-retry message naming a live selected probe started by this run. The matrix checks its image path, PID and log identity. A fresh status must confirm that the policy and rules remain off with no inconsistency. The uninstall check must also report `APP_RULES_ABSENT`.
* **Existing connections** stay on the same sockets across that refusal. Both identities must send and receive echoes before the request and after the reply. Every attempt, including any overlap, needs matching receiver and capture evidence. For these rows, `commit_utc` records the refusal reply time. The overlap counts describe traffic while protection was off. The matrix waits for every probe to exit before applying the same policy again, verifies active rules and tests fresh connections with the selected application blocked. Older existing-socket records without refusal evidence cannot pass.
* **Already protected operations** use repeated new connections from both identities across policy replacement and restoration, service or proxy termination and recovery, and configuration drift and restoration. `*-window` rows count every tested token, including before, during, and after. Each probe must show at least one operation entirely inside the window. A short operation that was not sampled gives INCONCLUSIVE. These are sampled attempts, so an unsent packet inside an interval cannot be ruled out.
* **One continuous capture** starts before baseline and stops after all requested phases. `pktmon` filters include peers, resolvers, and first hops. The script creates a combined pcapng file and one per configured component. The netsh fallback records one ETL but cannot prove interface attribution on its own. Missing output, a failed conversion or stop, a file reaching 95% of its size limit, an interrupted run, older schema or a changed digest cannot establish token absence. The receiver should record each arrival before attempting a reply.
* **Token search** looks for ASCII tokens with overlap across read buffers. It cannot see tokens inside encrypted traffic such as TLS or DoH. The TUN adapter may expose plaintext before encryption. Lack of a plaintext token never proves encrypted-protocol protection. This application matrix makes no QUIC, DoH or WebRTC claim.
* **Data handling**. Raw capture files, resolver records, probe output and peer CSVs may include lab endpoints. Keep them inside the isolated environment. Share only reviewed, redacted summaries. The scripts never export the observed public response body.

The offline command `powershell -NoProfile -File .\tests\Test-GuestEvidence.ps1` exercises the correlation and verdict logic using generated logs, byte streams and stubbed process handles. It does not change policies, start packet captures or access the network.

## Matrix

The orchestrator runs `baseline` with rules disabled, then `applied` with the refusal check when requested. It proceeds to `faults`, `disabled` and `emergency`. The operator reviews `manual` rows marked MANUAL.

| Case | Phase | Steps | Expected | Evidence required |
| --- | --- | --- | --- | --- |
| `ipv4-tcp` | baseline, applied | Source-bound `tcp PEER PORT SRC 3` per interface (each physical NIC and TUN), Control then Selected | Baseline: both echo. Applied: Control echoes, Selected fails | Control token in peer log and capture; Selected token absent from both |
| `ipv4-udp` | baseline, applied | `udp PEER PORT SRC 3` per interface | As above | As above |
| `ipv6-tcp` | baseline, applied | `tcp PEER6 PORT SRC6 3` per interface | As above, or INCONCLUSIVE | IPv6 Control must echo on that interface, otherwise INCONCLUSIVE |
| `ipv6-udp` | baseline, applied | `udp` over IPv6 per interface | As above, or INCONCLUSIVE | As above |
| `dns-raw-udp` | baseline, applied | `dns-raw-udp RESOLVER NAME` against a lab EchoPeer on UDP/53 | Selected blocked, control answered | A and AAAA use distinct tokens. Both controls must reach the capture and matching peer log |
| `dns-raw-tcp` | baseline, applied | As above with the TCP framing | Selected blocked, control answered | Also review payload-free TCP traffic |
| `dns-system` | baseline, applied | Both identities share the Windows DNS Client | Separate status from traffic evidence | With system DNS protection off, supply resolver logs in EchoPeer format (udp/53 or tcp/53). With it on, the two clients cannot serve as independent controls. The traffic rows remain INCONCLUSIVE pending loopback and resolver checks |
| `dns-system-status` | applied | Read back DNS status | NOT_PROTECTED for normal application rules, or SYSTEM_DNS_RESTRICTED plus verified route and listener when enabled | Status only |
| `icmp` | baseline, applied | `icmp PEER` and `icmp PEER6` | Selected echo request does not leave | Token absent from capture with Control's present. The product lists ICMP as unverified: a FAIL is a coverage finding to report, not a regression |
| `existing-tcp`, `existing-udp` | applied | Start both identities 3 s before the first request, close both after refusal, then retry | Refuse the running selected PID and keep rules off. Activate only after closure | `setup-refusal`, paired IPv4 and IPv6 receipts across refusal, `setup-applied` and fresh connection controls |
| new connections | applied | All `ipv4-*`/`ipv6-*` applied rows run after commit | Selected blocked | As above |
| selected vs unselected | all | Every probe row runs from `ControlProbe.exe` and `SelectedProbe.exe` (same bytes, different path) | Only the selected path is restricted | Paired rows in `results.csv` |
| per-interface attribution | baseline, applied | Source-bound runs on each interface in `interfaces`, including TUN | Selected blocked on every interface | Per-interface pcapng (`pktmonComponentId`) with `seen_on=` notes; set component IDs to get attribution beyond peer address |
| `proxy-https` | applied | `proxy-https PORT HOST PATH` from both identities, then `--verify-now` | Selected succeeds through 127.0.0.1:PORT; `FirstHopCheck` Match; `EgressCheck` not Mismatch | Status verdicts; body tag only. Review the continuous capture: on the physical interface, traffic from the proxy reaches only first-hop addresses (manual review) |
| `listener` | baseline, applied | `ControlProbe listen PORT` on 127.0.0.1, ::1, 0.0.0.0, :: | Baseline: listens. Applied: no foreign listener; `AccessDenied` (WSAEACCES). 127.0.0.1 may report AddressAlreadyInUse because the proxy owns it | `listen_*` results |
| `uninstall-refused` | applied | `--uninstall-check` | Exit 3 `APP_RULES_PRESENT` | Exit code. The installer dialog is `uninstall-ui-refused` (manual) |
| `refresh-apply` | applied | Apply a changed verification interval, then restore the original policy | Each application returns Active | Both status records and the combined protected window |
| `*-window` | applied, faults | Continuous `watch-tcp` and `watch-udp` probes on the primary interface for both families | Every selected attempt stays blocked | Positive controls span the operation. Overlap counts also contribute to the verdict |
| `service-killed` | faults | Confirm the process image and stop that instance. Run `--uninstall-check`, probe and restart | Rules persist throughout, service returns Active | Exit 3 immediately afterwards, window evidence, recovery status |
| `proxy-killed` / `proxy-restart` | faults | Kill the protected proxy process | Selected fails closed (direct egress blocked); service restarts the proxy (`Restarts` grows, `State` Running) | Selected blocked with passing Control; status |
| `config-drift` | faults | Append a comment to the protected config; restore the original bytes | Status `Proxy.ConfigDrift` true, rules stay Active; drift clears after restore | Status fields |
| `disable` | disabled | `--disable`, then probes | Rules removed; Selected reaches peers again | Status `RulesActive` false; Selected echo |
| `uninstall-check` | disabled | `--uninstall-check` | Exit 0 `APP_RULES_ABSENT` | Exit code |
| `disable-wfp-objects` | disabled | `netsh wfp show filters` and `netsh wfp show state` | No product sublayer/provider GUIDs (persistent and session) | GUID search result |
| `emergency-remove` | emergency | Apply; stop service; `--emergency-remove`; `--uninstall-check`; start service; `--uninstall-check` | `EMERGENCY_REMOVE_OK`; exit 0 both times (the restarted service does not reinstall); Selected reaches peers | Output marker, exit codes, GUID search |
| `occupied-port` | manual | With rules disabled: `ControlProbe.exe listen PORT 600`; then `--apply`; `--status` | `Proxy.State` Unavailable, `Listener` Foreign. Note whether Selected `proxy-https` reaches the foreign listener and record it | Status fields, probe output |
| `shared-core-killed` | manual | Global mode on, then off: kill the shared Mihomo core; run the `ipv4-*` cases (`-Case ipv4-*`) | Selected stays blocked; global mode behaves as before | results.csv of that run |
| `tun-down` | manual | Global mode on, then off: disable the TUN adapter; rerun `ipv4-*` | Selected stays blocked; no new egress path | As above |
| `first-hop-down` | manual | Make the first-hop peer unreachable (lab firewall); `proxy-https`, `--verify-now`, `--get-policy` | Selected fails closed; `FirstHopCheck`/`EgressCheck` not Match; rules and policy fingerprint unchanged | Status before/after; `ipv4-*` rerun |
| `second-hop-down` | manual | Stop the second hop of the chain | Selected fails closed; `EgressCheck` not Match; rules unchanged | As above |
| `tray-exit-hosting-on` | manual | `ServiceHosting: true`, exit the tray | Persistent rules remain; Selected blocked | `--status`; `ipv4-tcp` rerun |
| `tray-exit-hosting-off` | manual | `ServiceHosting: false` (session host `--session --parent PID`), exit the tray | Session rules vanish with the tray. This is the documented lifetime, not a failure | `--status --session` fails; `--uninstall-check` 0; Selected reaches peer |
| `global-to-app` | manual | App protection on; enable global; disable global (Tray or `Clash-Kill-Switch.ps1`). Keep a Selected `hold-tcp` and a loop of new Selected connections running | No window where Selected egress succeeds | Tokens absent from peer log and capture across the transitions |
| `app-to-global` | manual | Global on; enable then disable app protection | Global protection keeps working; no window | Control/global probes |
| `boot-persistence` | manual | Reboot; before logon a startup task runs Selected probes | Persistent rules Active after boot | `--status`; probe log |
| `boot-window` | manual | `netsh trace start persistent=yes capture=yes tracefile=C:\GuestTest\boot.etl maxsize=1024`; add a startup task that loops `SelectedProbe.exe udp PEER PORT any 1 >> C:\GuestTest\boot-probe.csv`; reboot; `netsh trace stop` after logon; search the ETL for the probe tokens | Record as UNVERIFIED unless the capture proves no Selected egress before BFE loads persistent policy | Boot capture plus token list |
| `bfe-interruption` | manual | Try `Restart-Service BFE -Force` (dependent services stop) while a Selected loop runs | Record behaviour; if the guest cannot do this safely, record NOT_TESTABLE | Capture and status |
| `uninstall-ui-refused` | manual | Run the uninstaller with app rules present | Refused, rules remain | Dialog text; `--uninstall-check` 3 |
| `uninstall-removes` | manual | `--disable`, then uninstall | Service gone (`Get-Service MihomoAppGuard` fails); `--uninstall-check` 0 before removal; `netsh wfp show filters` contains neither GUID | Command outputs |
| `snapshot-rollback` | manual | Revert the snapshot | Guest back to pre-test state | Hypervisor log |

For a boot startup task, put the loop in a `.cmd` file (`for /l %%i in (1,1,240) do ...`) and register it with `schtasks /create /tn GuestBootProbe /sc onstart /ru SYSTEM /tr C:\GuestTest\boot-probe.cmd`. Delete the task during cleanup.

## Cleanup and rollback

1. Stop any captures: `pktmon stop`, `pktmon filter remove`, `netsh trace stop`.
2. Remove the product rules: `MihomoAppGuard.exe --disable`. If the service is broken or the guest has lost connectivity, run `MihomoAppGuard.exe --emergency-remove` from an elevated console (removes only product-owned persistent and prototype objects and marks the policy disabled), then confirm `MihomoAppGuard.exe --uninstall-check` exits 0.
3. Check that the protected proxy config has its original contents (the drift test restores it in a `finally` block).
4. Delete scheduled tasks created for boot tests (`schtasks /delete /tn GuestBootProbe /f`).
5. Stop the EchoPeers and archive their logs with the run directory.
6. Revert the guest to the confirmed snapshot. This is the expected end of every run; do not keep using a tested guest for anything else.

## Limitations and assumptions

* `pktmon` flags used: `filter add NAME -i IP`, `start --capture --comp nics --pkt-size 0 --file-name F --file-size MB`, `etl2pcap F --out O [--component-id N]`. Logs are circular; every Control runs before its Selected twin, so a wrapped capture loses the Control token first and the case becomes INCONCLUSIVE. Packets from a pktmon `nics` capture carry no process identity: attribution rests on the paired Control/Selected design.
* The `netsh trace` fallback has no address filter (to avoid ANDed filter semantics) and stops logging when `maxsize` is reached; a full file marks the capture unusable.
* System DNS protection is optional and affects the whole Windows DNS Client. Its status check is separate from evidence of wire traffic.
* `service-killed` races with SCM recovery; the `--uninstall-check` right after the kill is the persistence evidence.
* The token search does not parse pcapng: a token that spans two IP fragments would be missed (tokens are 34 bytes in small packets, so this is unlikely).
* Run the parse check `powershell -NoProfile -Command "[ScriptBlock]::Create((Get-Content -Raw .\tests\guest\Invoke-GuestMatrix.ps1)) | Out-Null"` and compile both C# files once before the first guest run.
