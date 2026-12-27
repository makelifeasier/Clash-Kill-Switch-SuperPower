using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Globalization;
using System.Linq;
using System.Threading;

namespace MihomoAppGuard
{
    // All mutations use writeGate. Neither a network read nor a wait for a probe
    // holds that gate. A late result can never renew a replaced or revoked lease.
    public sealed partial class AppGuardEngine
    {
        // While isolated the first match never authorizes traffic. Preserve the
        // two-second recovery spacing and six-second limit for that sample.
        private const int RecoveryInterval = 2, RecoveryValidity = 6, StrictMatches = 2;
        private const int StrictInterval = 1, StrictValidity = 3;
        private readonly Stopwatch strictClock = Stopwatch.StartNew();
        private Timer strictTimer, strictWake;
        private int strictWatching;
        private long checkingEpoch = -1, probeDeadline;
        private CancellationTokenSource activeProbe;
        private DateTime probeUntilUtc;
        private bool stopping, leased, revokeFailed;
        private int successfulChecks, verifiedPid, verifiedRestart;
        private int verifiedExit = -1;
        private long epoch, validThrough, nextProbe;
        private DateTime validFrom, validUntil;
        private string strictReason = "VerificationRequired";

        // Monotonic readback for the most recent strict isolation/recovery.
        // Same clock as local traffic probes. No addresses or request bodies.
        // Only the current service process retains these fields, under writeGate.
        private long lastMatchStart, activeStart, activeReturn;
        private long priorMatchAt, isolationProbeAt, isolationReturnAt;
        private long detectedAt, revokeStartedAt, revokedAt, stoppedAt, isolationConfirmedAt;
        private long firstMatchAt, secondMatchAt, grantedAt;
        private string isolationGrantId;
        private string lastIsolation;
        // Guarded by writeGate. Retain only the time and the existing internal
        // reason code, never an app, network identifier, or exception message.
        private readonly Queue<string> strictTransitions = new Queue<string>(24);


        private List<string> OwnershipConflicts(AppPolicy p)
        {
            if (!p.Enabled) return new List<string>();
            var conflicts = new List<string>();
            try
            {
                conflicts.AddRange(ProtectionOwnership.Conflicts(p, options.DesktopPorts == null ? null : options.DesktopPorts()));
                ProtectedProxySettings proxy = p.ProtectedProxy;
                if (proxy == null) return conflicts;
                if (proxy.Port == 18447 && options.LegacyRelayRules != null && options.LegacyRelayRules())
                    conflicts.Add("Legacy desktop protection still owns relay port 18447.");
                // During a host handover the same dedicated image may already be
                // listening. Once supervised, require this precise PID as well.
                int pid = supervisor.Pid;
                List<SocketRow> listeners = IpHelperSocketTable.Listeners(sockets, proxy.Port);
                ListenerResult owner = SocketClassifier.CheckListener(listeners, proxy.Port, proxy.Executable, sockets.ImageOf, pid);
                if (owner.Verdict == ListenerVerdict.Foreign)
                {
                    // An update may legitimately replace our own supervised image
                    // at its existing port. Never extend that exception to a different PID.
                    ProtectedProxySettings current;
                    lock (stateGate) current = effectivePlan == null ? null : effective.ProtectedProxy;
                    if (pid <= 0 || current == null || current.Port != proxy.Port || supervisor.Pid != pid ||
                        SocketClassifier.CheckListener(listeners, proxy.Port, current.Executable, sockets.ImageOf, pid).Verdict != ListenerVerdict.Owned)
                        conflicts.Add("Another or unidentified process is listening on protected port " + proxy.Port);
                }
            }
            catch (Exception ex) { conflicts.Add("Cannot verify protected port ownership: " + ex.Message); }
            return conflicts;
        }

        // Both hosts share a policy file. A pre-existing tray process must not save
        // over a service-only policy it never loaded.
        private void GuardSessionMutation()
        {
            if (hosting != Hosting.Session) return;
            string json = store.Load();
            if (json == null) return;
            AppPolicy saved = PolicyJson.Parse(json).Policy;
            if (saved.Enabled && (saved.Verification.StrictExit ||
                (saved.ServiceHosting && ProtectionOwnership.Conflicts(saved, null).Count != 0)))
                throw new PolicyException("Disable this policy explicitly through its persistent service owner.");
        }

        private static bool SameIdentities(InstalledState state, IList<byte[]> ids)
        {
            if (state == null || !state.Complete || ids == null || ids.Count == 0) return false;
            for (int i = 0; i < ids.Count; i++)
            {
                byte[] actual;
                if (!state.InstalledAppIds.TryGetValue(i, out actual) || actual == null || !actual.SequenceEqual(ids[i])) return false;
            }
            return true;
        }

        private bool Fresh()
        {
            if (validThrough == 0 || strictClock.ElapsedMilliseconds >= validThrough) return false;
            DateTime now = options.UtcNow();
            return now >= validFrom && now < validUntil;
        }

        private void ResetStrictLocked()
        {
            epoch++;
            // The worker owns disposal. Never wait for its network I/O here.
            if (activeProbe != null)
            {
                try { activeProbe.Cancel(); }
                // Socket cancellation is best effort. Always continue to WFP revocation.
                catch (AggregateException) { SetError("Could not schedule strict observer shutdown."); }
            }
            successfulChecks = verifiedPid = verifiedRestart = 0;
            verifiedExit = -1;
            validThrough = nextProbe = probeDeadline = lastMatchStart = 0;
            validFrom = validUntil = DateTime.MinValue;
            strictReason = "VerificationRequired";
            leased = revokeFailed = false;
            isolationGrantId = null;
            lock (stateGate) pairedHopMatch = false;
        }

        private void IsolateBeforeMutationLocked(string why)
        {
            IsolateLocked(why);
            if (revokeFailed)
                throw new PolicyException("Strict isolation is unconfirmed. Keep the existing rules and retry after isolation succeeds.");
        }

        // Keep the verified bytes pinned for the entire grant, including direct
        // launches of the same image outside the cooperative CLI.
        private System.IO.FileStream isolatedImage;

        private void IsolateLocked(string why)
        {
            // A damaged base can also expose the proxy before the first lease.
            // Repair must not replace a previous lease's timing with a new event.
            bool hadLease = leased;
            bool isolate = leased || revokeFailed || why == "RulesIncomplete";
            bool record = leased || (revokeFailed && detectedAt != 0 && isolationConfirmedAt == 0);
            if (leased)
            {
                detectedAt = Stopwatch.GetTimestamp();
                // Freeze the local observation timeline before recovery can replace it.
                priorMatchAt = lastMatchStart;
                isolationProbeAt = activeStart;
                isolationReturnAt = activeReturn;
                lastIsolation = why;
                revokeStartedAt = revokedAt = stoppedAt = isolationConfirmedAt = 0;
            }
            long scheduled = nextProbe;
            ResetStrictLocked();
            nextProbe = scheduled;
            strictReason = why;
            if (!isolate) return;
            bool closeFailed = false;
            try
            {
                if (record && revokeStartedAt == 0) revokeStartedAt = Stopwatch.GetTimestamp();
                ((IVerificationLease)executor).Revoke();
                if (record && revokedAt == 0) revokedAt = Stopwatch.GetTimestamp();
            }
            catch (Exception ex)
            {
                revokeFailed = true;
                closeFailed = true;
                strictReason = "RevocationRetry";
                SetError("Cannot confirm strict permit removal: " + ex.GetType().Name);
            }
            // WFP reauthorization of an existing flow can be asynchronous. Close
            // the supervised process too, then verify through a fresh instance.
            bool drift = supervisor.ConfigDrift;
            try
            {
                supervisor.Configure(null);
                if (supervisor.Pid != 0) throw new InvalidOperationException("The old proxy is still running.");
                if (record && stoppedAt == 0) stoppedAt = Stopwatch.GetTimestamp();
            }
            catch (Exception ex)
            {
                // ResetStrictLocked advances epoch, so the generic stale-probe
                // handler cannot record this error. Retry both operations on tick.
                revokeFailed = true;
                strictReason = "ProxyStopFailed";
                SetError("Cannot confirm protected proxy shutdown: " + ex.GetType().Name);
            }
            if (closeFailed && executor is ILeaseCleanup)
            {
                // A second way to remove permissions, never an authorization
                // path. Keep isolation unconfirmed until close and readback.
                try { ((ILeaseCleanup)executor).RemoveUnconfirmedPermits(); }
                catch (Exception ex) { SetError("Cannot remove outstanding strict permits: " + ex.GetType().Name); }
            }
            if (!revokeFailed)
            {
                try
                {
                    if (!((IVerificationLease)executor).PermitsAbsent(effectivePlan))
                        throw new InvalidOperationException("Strict permit still present.");
                    if (isolatedImage != null)
                    {
                        isolatedImage.Dispose();
                        isolatedImage = null;
                    }
                    if (record) isolationConfirmedAt = Stopwatch.GetTimestamp();
                }
                catch (Exception ex)
                {
                    revokeFailed = true;
                    strictReason = "PermitReadbackFailed";
                    SetError("Cannot verify strict permit removal: " + ex.GetType().Name);
                }
            }
            if (!stopping && !revokeFailed && !inconsistent)
            {
                // Closing a dynamic session proves nothing about the persistent
                // blocks. Check the installed plan and its identities separately.
                try
                {
                    if (!SameIdentities(executor.Inspect(effectivePlan), effectiveAppIds))
                        throw new InvalidOperationException("Strict base filters are incomplete.");
                }
                catch (Exception ex)
                {
                    revokeFailed = true;
                    strictReason = "BaseReadbackFailed";
                    SetError("Cannot verify strict protection after revocation: " + ex.GetType().Name);
                }
                if (!revokeFailed && !drift) supervisor.Configure(effective.ProtectedProxy);
            }
            // Do not delay revocation or process shutdown for reporting.
            if (hadLease)
            {
                if (strictTransitions.Count == 24) strictTransitions.Dequeue();
                strictTransitions.Enqueue(DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss ", CultureInfo.InvariantCulture) + why);
            }
            SetEvent("Strict protection: " + why + (revokeFailed ? "; isolation unconfirmed." : "; temporary permits revoked."));
        }

        private bool CurrentStrict(RulePlan plan)
        {
            return !stopping && plan != null && plan.LeasePermits.Count > 0 &&
                ReferenceEquals(plan, effectivePlan) && effective.Enabled && effective.Verification.StrictExit;
        }

        // A crash can be observed by supervision before the next strict watchdog.
        // Never restart on a previously granted lease or an unverified block set.
        private void SuperviseProxy()
        {
            lock (writeGate)
            {
                if (stopping) return;
                if (effective.Enabled && effective.Verification.StrictExit && supervisor.Pid == 0)
                {
                    if (!CurrentStrict(effectivePlan) || inconsistent) return;
                    if (leased || revokeFailed || successfulChecks != 0 || checkingEpoch == epoch)
                    {
                        IsolateLocked("ProxyChanged");
                        return;
                    }
                    if (!SameIdentities(executor.Inspect(effectivePlan), effectiveAppIds) ||
                        !((IVerificationLease)executor).PermitsAbsent(effectivePlan))
                    {
                        IsolateLocked("RulesIncomplete");
                        return;
                    }
                }
            }
            // Do not retain the policy lock across file checks and process startup.
            supervisor.Tick();
        }

        private string StrictProblem(RulePlan plan, int pid)
        {
            if (inconsistent) return "ReapplyRequired";
            if (revokeFailed) return "RevocationRetry";
            if (validThrough != 0 && !Fresh()) return "VerificationExpired";
            if (supervisor.ConfigDrift) return "ProxyConfigChanged";
            if (verifiedPid != 0 && (pid != verifiedPid || supervisor.RestartCount != verifiedRestart)) return "ProxyChanged";
            if (!TrustedListener(effective.ProtectedProxy, pid)) return "ProxyUnavailable";
            if (plan.ProtectSystemDns && (!dnsRouteVerified || !SystemDnsListenerReady(pid))) return "DnsUnverified";
            if (!SameIdentities(executor.Inspect(plan), effectiveAppIds)) return "RulesIncomplete";
            FirstHopResult hop = SocketClassifier.CheckFirstHop(IpHelperSocketTable.Connections(sockets, pid), pid, effective.ProtectedProxy.FirstHops);
            if (hop.Verdict == FirstHopVerdict.Mismatch) return "FirstHopMismatch";
            // Rule readback and socket enumeration may span the old deadline.
            if (validThrough != 0 && !Fresh()) return "VerificationExpired";
            return null;
        }

        private string VerifyStrictEvidence(AppPolicy policy, RulePlan plan, IList<byte[]> ids)
        {
            if (OwnershipConflicts(policy).Count > 0) return "OwnershipConflict";
            if (policy.Isolation != null)
            {
                // Re-evaluate membership outside the policy lock on each successful round.
                try { IsolationPolicy.RequireLocalAccount(policy.Isolation.AccountSid); }
                catch { return "IsolationAccountChanged"; }
            }
            for (int i = 0; i < plan.Identities.Count; i++)
            {
                PlanIdentity identity = plan.Identities[i];
                if (identity.PackageFamily == null && !options.PathFacts.FileExists(identity.Path)) return "IdentityUnavailable";
                if (!ResolveIdentity(identity.Path, identity.PackageFamily).SequenceEqual(ids[i])) return "IdentityChanged";
                if (identity.PackageFamily == null) continue;
                if (options.VerifyPackageTag != null) options.VerifyPackageTag(identity.PackageFamily);
                if (options.VerifyPackageProcesses != null) options.VerifyPackageProcesses(identity.PackageFamily);
            }
            if (plan.ProtectSystemDns && options.VerifySystemDns != null)
            {
                try { options.VerifySystemDns(); }
                catch (Exception) { return "DnsRouteFailure"; }
            }
            return null;
        }

        private void StrictFailure(RulePlan plan, long generation, Exception ex)
        {
            lock (writeGate)
            {
                if (!CurrentStrict(plan) || generation != epoch) return;
                IsolateLocked("VerificationError");
                SetError("Strict verification failed: " + ex.Message);
            }
        }

        private bool StrictEligibleLocked(RulePlan plan, int pid, bool manual)
        {
            string problem = StrictProblem(plan, pid);
            // Keep legacy policies loadable so their persistent
            // blocks survive an upgrade. Never issue a lease on that evidence.
            if (problem == null && effective.Verification.BusinessHost == null)
            {
                if (leased || successfulChecks != 0 || checkingEpoch == epoch)
                    IsolateLocked("BusinessCheckRequired");
                else strictReason = "BusinessCheckRequired";
                return false;
            }
            if (problem == null) return true;
            if (manual || leased || revokeFailed || problem == "RulesIncomplete" || successfulChecks != 0 || checkingEpoch == epoch)
                IsolateLocked(problem);
            else if (strictReason == "VerificationRequired") strictReason = problem;
            return false;
        }

        // The periodic watchdog remains independent. Wake at the nearest deadline
        // too, so starting just after a tick does not cost a whole extra second.
        // All timer changes (including disposal) are serialized by writeGate.
        private void ArmStrictLocked()
        {
            if (strictWake == null || stopping) return;
            long due = checkingEpoch < 0 ? nextProbe : probeDeadline;
            if (validThrough != 0 && (due == 0 || validThrough < due)) due = validThrough;
            if (due != 0)
                strictWake.Change((int)Math.Max(1L, due - strictClock.ElapsedMilliseconds), Timeout.Infinite);
        }

        internal void StrictTick()
        {
            if (Interlocked.Exchange(ref strictWatching, 1) != 0) return;
            RulePlan plan = null;
            long generation = 0;
            try
            {
                lock (stateGate) if (!effective.Enabled || !effective.Verification.StrictExit) return;
                lock (writeGate)
                {
                    plan = effectivePlan;
                    generation = epoch;
                    if (!CurrentStrict(plan)) return;
                    if (probeDeadline != 0 && (strictClock.ElapsedMilliseconds >= probeDeadline || options.UtcNow() >= probeUntilUtc))
                    {
                        IsolateLocked("Timeout");
                        lock (stateGate)
                        {
                            egressPid = 0;
                            egress.Record("Timeout", false, "The observation deadline elapsed.", null);
                        }
                        return;
                    }
                    if (checkingEpoch >= 0 || strictClock.ElapsedMilliseconds < nextProbe)
                    {
                        if (StrictEligibleLocked(plan, supervisor.Pid, false)) ArmStrictLocked();
                        return;
                    }
                }
            }
            catch (Exception ex) { StrictFailure(plan, generation, ex); return; }
            finally { Interlocked.Exchange(ref strictWatching, 0); }
            // Release the watchdog before entering the observer. The worker
            // rechecks the plan and schedule in case another caller won the race.
            StrictProbe(plan, true);
        }

        private void StrictProbe(RulePlan plan, bool scheduled = false)
        {
            bool ownsProbe = false;
            int timeout = Math.Min(3000, options.EgressTimeoutMs);
            long generation = 0;
            try
            {
                AppPolicy p;
                IList<byte[]> ids;
                int pid, restart;
                long start;
                DateTime startUtc;
                CancellationToken cancellation;
                lock (writeGate)
                {
                    if (!CurrentStrict(plan) || checkingEpoch >= 0 ||
                        (scheduled && strictClock.ElapsedMilliseconds < nextProbe)) return;
                    generation = epoch;
                    p = effective;
                    ids = effectiveAppIds;
                    pid = supervisor.Pid;
                    restart = supervisor.RestartCount;
                    if (!StrictEligibleLocked(plan, pid, !scheduled)) return;
                    checkingEpoch = generation;
                    ownsProbe = true;
                    activeProbe = new CancellationTokenSource();
                    cancellation = activeProbe.Token;
                    lock (stateGate) pairedHopMatch = false;
                    activeStart = Stopwatch.GetTimestamp();
                    start = strictClock.ElapsedMilliseconds;
                    startUtc = options.UtcNow();
                    // Failures keep the slower retry cadence. Only a fully
                    // verified lease gets the faster renewal schedule below.
                    nextProbe = start + RecoveryInterval * 1000L;
                    probeDeadline = start + timeout;
                    probeUntilUtc = startUtc.AddMilliseconds(timeout);
                    ArmStrictLocked();
                }

                FirstHopResult hop = null;
                Func<System.Net.IPEndPoint, bool> acceptPeer = delegate(System.Net.IPEndPoint client)
                {
                    if (cancellation.IsCancellationRequested || supervisor.Pid != pid || supervisor.RestartCount != restart ||
                        !executor.Inspect(plan).Complete ||
                        !SocketClassifier.HasProxyConnection(IpHelperSocketTable.Connections(sockets, pid), pid, p.ProtectedProxy.Port, client))
                        return false;
                    // Identity readback can span disable, reapply, or a proxy restart.
                    lock (writeGate)
                        return CurrentStrict(plan) && generation == epoch && supervisor.Pid == pid &&
                            supervisor.RestartCount == restart && !supervisor.ConfigDrift;
                };
                Action observeTunnel = delegate
                {
                    hop = SocketClassifier.CheckFirstHop(IpHelperSocketTable.Connections(sockets, pid), pid, p.ProtectedProxy.FirstHops);
                    // TLS setup may have outlived the policy, proxy or observation.
                    // Once the tunnel is unusable, waiting for a GET cannot repair
                    // its first-hop sample. Do not send it or disturb a newer lease.
                    lock (writeGate)
                    {
                        if (!CurrentStrict(plan) || generation != epoch)
                            throw new System.IO.InvalidDataException("Superseded observer tunnel.");
                        DateTime now = options.UtcNow();
                        string problem = strictClock.ElapsedMilliseconds >= probeDeadline || now < startUtc || now >= probeUntilUtc ? "Timeout" :
                            supervisor.Pid != pid || supervisor.RestartCount != restart ? "ProxyChanged" :
                            supervisor.ConfigDrift ? "ProxyConfigChanged" :
                            validThrough != 0 && !Fresh() ? "VerificationExpired" :
                            hop.Verdict == FirstHopVerdict.Mismatch ? "FirstHopMismatch" :
                            hop.Verdict != FirstHopVerdict.Match ? "FirstHopUnverified" : null;
                        if (problem == null) return;
                        IsolateLocked(problem);
                        lock (stateGate)
                        {
                            firstHopPid = pid;
                            firstHop.Record(hop.Verdict.ToString(), hop.Verdict == FirstHopVerdict.Match, hop.Detail, null);
                            egressPid = 0;
                            egress.Record(problem == "Timeout" ? "Timeout" : "ProxyUnavailable", false,
                                "Tunnel rejected before observer request.", null);
                        }
                    }
                    throw new System.IO.InvalidDataException("Rejected observer tunnel.");
                };
                VerificationSettings verification = p.Verification;
                EgressObserver observer = options.ObserverFactory(p.ProtectedProxy.Port, timeout, new Uri(verification.ObserverUrl));
                observer.ProbeCancellation = cancellation;
                EgressResult result = observer.Check(verification.ExpectedExitIps, acceptPeer, observeTunnel);
                if (result.Verdict == EgressVerdict.Match &&
                    result.ExpectedIndex >= 0 && result.ExpectedIndex < verification.ExpectedExitIps.Count &&
                    hop != null && hop.Verdict == FirstHopVerdict.Match)
                {
                    // Two independent tunnels share a single deadline and count as
                    // one sample. Never send a second request after a known failure.
                    int remaining;
                    lock (writeGate)
                    {
                        if (!CurrentStrict(plan) || generation != epoch) return;
                        DateTime now = options.UtcNow();
                        remaining = (int)Math.Min(probeDeadline - strictClock.ElapsedMilliseconds,
                            (probeUntilUtc - now).TotalMilliseconds);
                        if (remaining <= 0 || now < startUtc) { IsolateLocked("Timeout"); return; }
                        string issue = StrictProblem(plan, supervisor.Pid);
                        if (issue != null) { IsolateLocked(issue); return; }
                        if (pid != supervisor.Pid || restart != supervisor.RestartCount) { IsolateLocked("ProxyChanged"); return; }
                    }
                    int first = result.ExpectedIndex;
                    hop = null; // Require a fresh first-hop sample for the business tunnel.
                    observer = options.ObserverFactory(p.ProtectedProxy.Port, remaining, new Uri(verification.CrossCheckUrl));
                    observer.ProbeCancellation = cancellation;
                    result = observer.Check(verification.ExpectedExitIps, acceptPeer, observeTunnel);
                    if (result.Verdict == EgressVerdict.Match && result.ExpectedIndex != first)
                        result = new EgressResult { Verdict = EgressVerdict.Mismatch, Detail = "The two observer routes disagree." };
                }
                // A slow tag/NRPT query must not block the watchdog or extend the
                // observation lifetime. Never delay isolation on a known mismatch.
                long returnedAt = Stopwatch.GetTimestamp();
                long observed = strictClock.ElapsedMilliseconds;
                DateTime observedUtc = options.UtcNow();
                // Even the first sample needs a clock guard. No previous lease
                // exists to expire if the system slept during the first probe.
                if (result.Verdict == EgressVerdict.Match)
                {
                    if (observed - start >= timeout || observedUtc < startUtc || (observedUtc - startUtc).TotalMilliseconds >= timeout)
                        result = new EgressResult { Verdict = EgressVerdict.Timeout, Detail = "The observation deadline elapsed." };
                    else if (result.ExpectedIndex < 0 || result.ExpectedIndex >= p.Verification.ExpectedExitIps.Count)
                        result = new EgressResult { Verdict = EgressVerdict.Malformed, Detail = "No verified expected address." };
                }
                string evidence = null;
                if (result.Verdict == EgressVerdict.Match && hop != null && hop.Verdict == FirstHopVerdict.Match)
                {
                    lock (writeGate)
                    {
                        if (!CurrentStrict(plan) || generation != epoch) return;
                        // Network response received. The previous lease still
                        // expires on time while slower local checks complete.
                        activeReturn = returnedAt;
                        probeDeadline = 0;
                        ArmStrictLocked();
                    }
                    evidence = VerifyStrictEvidence(p, plan, ids);
                }

                lock (writeGate)
                {
                    if (!CurrentStrict(plan) || generation != epoch) return;
                    activeReturn = returnedAt;
                    bool matchedHop = hop != null && hop.Verdict == FirstHopVerdict.Match;
                    bool mismatch = result.Verdict == EgressVerdict.Mismatch;
                    if (mismatch) IsolateLocked("ExitMismatch");
                    lock (stateGate)
                    {
                        egressPid = pid;
                        egress.Record(result.Verdict.ToString(), result.Verdict == EgressVerdict.Match, result.Detail, result.ObservedTag);
                        if (hop != null)
                        {
                            firstHopPid = pid;
                            firstHop.Record(hop.Verdict.ToString(), matchedHop, hop.Detail, null);
                        }
                    }
                    if (mismatch) return;
                    if (restart != supervisor.RestartCount || pid != supervisor.Pid) { IsolateLocked("ProxyChanged"); return; }
                    if (strictClock.ElapsedMilliseconds - start >= StrictValidity * 1000L) { IsolateLocked("StaleProbe"); return; }
                    if (result.Verdict == EgressVerdict.Timeout)
                    {
                        IsolateLocked("Timeout");
                        return;
                    }
                    if (result.Verdict != EgressVerdict.Match || !matchedHop)
                    {
                        IsolateLocked(!matchedHop && result.Verdict == EgressVerdict.Match ? "FirstHopUnverified" : result.Verdict.ToString());
                        return;
                    }
                    if (evidence == "DnsRouteFailure")
                    {
                        lock (stateGate) dnsRouteVerified = false;
                        nextInspectUtc = DateTime.MinValue;
                    }
                    string problem = evidence ?? StrictProblem(plan, pid);
                    if (problem != null) { IsolateLocked(problem); return; }

                    verifiedPid = pid;
                    verifiedRestart = restart;
                    // A and B can both be allowed exits. A single observation
                    // of each does not demonstrate stable recovery on either.
                    if (!leased && verifiedExit != result.ExpectedIndex) successfulChecks = 0;
                    verifiedExit = result.ExpectedIndex;
                    bool renewing = leased || successfulChecks + 1 >= StrictMatches;
                    int lifetime = renewing ? StrictValidity : RecoveryValidity;
                    validThrough = start + lifetime * 1000L;
                    validFrom = observedUtc;
                    validUntil = startUtc.AddSeconds(lifetime);
                    if (!Fresh()) { IsolateLocked("StaleProbe"); return; }
                    successfulChecks = Math.Min(successfulChecks + 1, StrictMatches);
                    if (!leased && successfulChecks == 1)
                    {
                        firstMatchAt = Stopwatch.GetTimestamp();
                        secondMatchAt = grantedAt = 0;
                    }
                    if (!leased && successfulChecks >= StrictMatches)
                    {
                        if (p.Isolation != null)
                        {
                            try
                            {
                                isolatedImage = p.Isolation.LockImage(p.Applications[0].Path);
                            }
                            catch
                            {
                                IsolateLocked("IsolationImageMismatch");
                                return;
                            }
                            try
                            {
                                if (options.RequireClosed != null)
                                    options.RequireClosed(plan.Identities.GetRange(0, 1));
                            }
                            catch
                            {
                                isolatedImage.Dispose();
                                isolatedImage = null;
                                IsolateLocked("CloseIsolatedImage");
                                return;
                            }
                            if (!Fresh())
                            {
                                isolatedImage.Dispose();
                                isolatedImage = null;
                                IsolateLocked("StaleProbe");
                                return;
                            }
                        }
                        secondMatchAt = Stopwatch.GetTimestamp();
                        leased = true; // also revoke if commit succeeded but readback throws
                        ((IVerificationLease)executor).Grant(plan, effectiveAppIds);
                        problem = StrictProblem(plan, pid);
                        if (problem != null) { IsolateLocked(problem); return; }
                        grantedAt = Stopwatch.GetTimestamp();
                        if (isolatedImage != null) isolationGrantId = Guid.NewGuid().ToString("N");
                        SetEvent("Strict exit verified. Temporary permits granted.");
                    }
                    if (leased) nextProbe = start + StrictInterval * 1000L;
                    lastMatchStart = activeStart;
                    strictReason = leased ? "Verified" : "RecoveryCheckRequired";
                    lock (stateGate) pairedHopMatch = leased;
                }
            }
            catch (Exception ex) { StrictFailure(plan, generation, ex); }
            finally
            {
                if (ownsProbe) lock (writeGate)
                {
                    if (activeProbe != null) activeProbe.Dispose();
                    activeProbe = null;
                    checkingEpoch = -1;
                    probeDeadline = activeStart = activeReturn = 0;
                    if (CurrentStrict(plan) && generation == epoch) ArmStrictLocked();
                }
            }
        }

        private void AppendStrictStatus(Dictionary<string, object> s, AppPolicy p, RulePlan plan, int pid, InstalledState installed)
        {
            List<string> conflicts = OwnershipConflicts(p);
            s["OwnershipConflicts"] = conflicts.ToArray();
            s["LegacySpecializedPolicy"] = p.Enabled && ProtectionOwnership.Conflicts(p, null).Count > 0;
            bool strict = p.Enabled && p.Verification.StrictExit;
            s["StrictExit"] = strict;
            s["StrictIntervalSeconds"] = StrictInterval;
            s["StrictValiditySeconds"] = StrictValidity;
            s["StrictRecoveryMatches"] = StrictMatches;
            s["StrictRecoveryIntervalSeconds"] = RecoveryInterval;
            s["StrictFirstMatchValiditySeconds"] = RecoveryValidity;
            s["StrictObserverCount"] = !strict ? 0 : p.Verification.CrossCheckUrl == null ? 1 : 2;
            lock (writeGate)
            {
                bool current = strict && CurrentStrict(plan);
                bool intact = current && SameIdentities(installed, effectiveAppIds);
                bool fresh = current && Fresh();
                bool ready = intact && leased && fresh && p.Verification.BusinessHost != null && !inconsistent && !supervisor.ConfigDrift && pid == verifiedPid &&
                    supervisor.Pid == pid && supervisor.RestartCount == verifiedRestart &&
                    (bool)s["ProxyListenerVerified"] && conflicts.Count == 0 &&
                    (!p.ProtectSystemDns || (dnsRouteVerified && (bool)s["DnsListenerVerified"]));
                string state = !strict ? "Off" : !intact || revokeFailed ? "IsolationFailed" :
                    leased && !ready ? "Pending" :
                    checkingEpoch == epoch || (!leased && fresh && successfulChecks > 0) ? "Checking" :
                    ready ? "Ready" : "Isolated";
                // A probe can finish after BuildStatus captured the paired proof. Never
                // advertise readiness based on a newer lease and an older, denied proof.
                bool missingProof = state == "Ready" && !(bool)s["LaunchPathVerified"];
                if (missingProof) state = "Pending";
                if (p.Isolation != null)
                {
                    bool pinned = current && leased && isolatedImage != null && !isolatedImage.SafeFileHandle.IsClosed;
                    s["IsolationImageVerified"] = pinned;
                    // A status read can straddle a completed probe: the old
                    // snapshot lacks its paired proof even though this very
                    // lease is still valid. Request a fresh read, never grant here.
                    s["IsolationLaunchRecheck"] = ready && pinned && !revokeFailed &&
                        (bool)s["IdentityVerified"] && (checkingEpoch == epoch || missingProof);
                    s["IsolationGrantId"] = ready && pinned && !revokeFailed ? isolationGrantId : null;
                    s["IsolationAccountSid"] = p.Isolation.AccountSid;
                    s["IsolationImageSha256"] = p.Isolation.ImageSha256;
                    s["IsolationImagePath"] = p.Applications[0].Path;
                    if (state == "Ready" && (!pinned || !(bool)s["IdentityVerified"])) state = "IsolationFailed";
                }
                s["StrictState"] = state;
                if (current) s["StrictTransitions"] = strictTransitions.Reverse().ToArray();
                if (current)
                {
                    s["StrictTiming"] = new Dictionary<string, object> {
                        { "Frequency", Stopwatch.Frequency }, { "LastIsolation", lastIsolation },
                        { "PriorMatchStart", priorMatchAt }, { "ProbeStart", isolationProbeAt }, { "ProbeReturn", isolationReturnAt },
                        { "Detected", detectedAt }, { "RevokeStart", revokeStartedAt },
                        { "Revoked", revokedAt }, { "Stopped", stoppedAt }, { "IsolationConfirmed", isolationConfirmedAt },
                        { "Match1", firstMatchAt }, { "Match2", secondMatchAt }, { "Granted", grantedAt }
                    };
                }
                s["StrictIsolated"] = intact && !leased && !revokeFailed;
                s["StrictReason"] = !strict ? "" : revokeFailed ? strictReason :
                    !intact ? "RulesUnverified" : supervisor.ConfigDrift ? "ProxyConfigChanged" :
                    validThrough != 0 && !fresh ? "VerificationExpired" :
                    p.Verification.BusinessHost == null ? "BusinessCheckRequired" :
                    missingProof ? "VerificationRequired" : strictReason;
                s["StrictValidUntilUtc"] = current && validThrough != 0 ? validUntil.ToString("u", CultureInfo.InvariantCulture) : "";
                s["StrictSuccesses"] = fresh ? successfulChecks : 0;
                if ((strict && state != "Ready") || conflicts.Count != 0 || !ReferenceEquals(plan, effectivePlan))
                {
                    s["ProxyPathVerified"] = false;
                    s["LaunchPathVerified"] = false;
                }
                if (strict && p.ProtectSystemDns && !leased && intact && !revokeFailed)
                    s["Dns"] = "SYSTEM_DNS_CLOSED: strict application verification has not granted a DNS permit.";
            }
        }
    }
}
