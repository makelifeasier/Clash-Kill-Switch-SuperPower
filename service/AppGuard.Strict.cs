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
        private const int StrictInterval = 2, StrictValidity = 6, StrictMatches = 2;
        private readonly Stopwatch strictClock = Stopwatch.StartNew();
        private Timer strictTimer;
        private int strictWatching, strictChecking;
        private bool stopping, leased, revokeFailed;
        private int successfulChecks, verifiedPid, verifiedRestart;
        private long epoch, validThrough, nextProbe;
        private DateTime validUntil;
        private string strictReason = "VerificationRequired";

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
                List<SocketRow> listeners = sockets.Snapshot();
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
            return validThrough != 0 && strictClock.ElapsedMilliseconds < validThrough && options.UtcNow() < validUntil;
        }

        private void ResetStrictLocked()
        {
            epoch++;
            successfulChecks = verifiedPid = verifiedRestart = 0;
            validThrough = nextProbe = 0;
            validUntil = DateTime.MinValue;
            strictReason = "VerificationRequired";
            leased = revokeFailed = false;
            lock (stateGate) pairedHopMatch = false;
        }

        private void IsolateLocked(string why)
        {
            bool wasOpen = leased || revokeFailed;
            long scheduled = nextProbe;
            ResetStrictLocked();
            nextProbe = scheduled;
            strictReason = why;
            if (!wasOpen) return;
            try { ((IVerificationLease)executor).Revoke(); }
            catch (Exception ex)
            {
                revokeFailed = true;
                SetError("Cannot confirm strict permit removal: " + ex.Message);
            }
            // WFP reauthorization of an existing flow can be asynchronous. Close
            // the supervised process too, then verify through a fresh instance.
            bool drift = supervisor.ConfigDrift;
            supervisor.Configure(null);
            if (!stopping && !revokeFailed && !drift && !inconsistent) supervisor.Configure(effective.ProtectedProxy);
            SetEvent("Strict protection: " + why + (revokeFailed ? "; permit removal unconfirmed." : "; temporary permits revoked."));
        }

        private bool CurrentStrict(RulePlan plan)
        {
            return !stopping && plan != null && plan.LeasePermits.Count > 0 &&
                ReferenceEquals(plan, effectivePlan) && effective.Enabled && effective.Verification.StrictExit;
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
            FirstHopResult hop = SocketClassifier.CheckFirstHop(sockets.Snapshot(), pid, effective.ProtectedProxy.FirstHops);
            if (hop.Verdict == FirstHopVerdict.Mismatch) return "FirstHopMismatch";
            return null;
        }

        private string VerifyStrictEvidence(AppPolicy policy, RulePlan plan, IList<byte[]> ids)
        {
            if (OwnershipConflicts(policy).Count > 0) return "OwnershipConflict";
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
                    string problem = StrictProblem(plan, supervisor.Pid);
                    if (problem != null)
                    {
                        if (leased || revokeFailed || successfulChecks != 0 || strictChecking != 0)
                            IsolateLocked(problem);
                        else if (strictReason == "VerificationRequired") strictReason = problem;
                        return;
                    }
                    if (strictClock.ElapsedMilliseconds < nextProbe || strictChecking != 0) return;
                    nextProbe = strictClock.ElapsedMilliseconds + StrictInterval * 1000L;
                    ThreadPool.QueueUserWorkItem(delegate { StrictProbe(plan); });
                }
            }
            catch (Exception ex) { StrictFailure(plan, generation, ex); }
            finally { Interlocked.Exchange(ref strictWatching, 0); }
        }

        private void StrictProbe(RulePlan plan)
        {
            if (Interlocked.Exchange(ref strictChecking, 1) != 0) return;
            long generation = 0;
            try
            {
                AppPolicy p;
                IList<byte[]> ids;
                int pid, restart;
                long start;
                lock (writeGate)
                {
                    if (!CurrentStrict(plan)) return;
                    generation = epoch;
                    p = effective;
                    ids = effectiveAppIds;
                    pid = supervisor.Pid;
                    restart = supervisor.RestartCount;
                    string problem = StrictProblem(plan, pid);
                    if (problem != null) { IsolateLocked(problem); return; }
                    lock (stateGate) pairedHopMatch = false;
                    start = strictClock.ElapsedMilliseconds;
                    nextProbe = start + StrictInterval * 1000L;
                }

                FirstHopResult hop = null;
                EgressObserver observer = options.ObserverFactory(p.ProtectedProxy.Port, Math.Min(3000, options.EgressTimeoutMs), new Uri(p.Verification.ObserverUrl));
                EgressResult result = observer.Check(p.Verification.ExpectedExitIps, delegate(System.Net.IPEndPoint client)
                {
                    return supervisor.Pid == pid && supervisor.RestartCount == restart && executor.Inspect(plan).Complete &&
                        SocketClassifier.HasProxyConnection(sockets.Snapshot(), pid, p.ProtectedProxy.Port, client);
                }, delegate
                {
                    hop = SocketClassifier.CheckFirstHop(sockets.Snapshot(), pid, p.ProtectedProxy.FirstHops);
                    if (hop.Verdict != FirstHopVerdict.Mismatch) return;
                    // The tunnel exists, but no observer request has been sent yet.
                    // Revoke now instead of waiting for a response on the wrong hop.
                    lock (writeGate)
                    {
                        if (CurrentStrict(plan) && generation == epoch)
                        {
                            IsolateLocked("FirstHopMismatch");
                            lock (stateGate)
                            {
                                firstHopPid = pid;
                                firstHop.Record("Mismatch", false, hop.Detail, null);
                                egressPid = 0;
                                egress.Record("ProxyUnavailable", false, "First hop rejected before observer request.", null);
                            }
                        }
                    }
                    throw new System.IO.InvalidDataException("Rejected observer tunnel.");
                });
                // A slow tag/NRPT query must not block the watchdog or extend the
                // observation lifetime. Never delay isolation on a known mismatch.
                long observed = strictClock.ElapsedMilliseconds;
                DateTime observedUtc = options.UtcNow();
                string evidence = result.Verdict == EgressVerdict.Match && hop != null && hop.Verdict == FirstHopVerdict.Match
                    ? VerifyStrictEvidence(p, plan, ids) : null;

                lock (writeGate)
                {
                    if (!CurrentStrict(plan) || generation != epoch) return;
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
                    validThrough = observed + StrictValidity * 1000L;
                    validUntil = observedUtc.AddSeconds(StrictValidity);
                    if (!Fresh()) { IsolateLocked("StaleProbe"); return; }
                    successfulChecks = Math.Min(successfulChecks + 1, StrictMatches);
                    if (!leased && successfulChecks >= StrictMatches)
                    {
                        leased = true; // also revoke if commit succeeded but readback throws
                        ((IVerificationLease)executor).Grant(plan, effectiveAppIds);
                        problem = StrictProblem(plan, pid);
                        if (problem != null) { IsolateLocked(problem); return; }
                        SetEvent("Strict exit verified. Temporary permits granted.");
                    }
                    strictReason = leased ? "Verified" : "RecoveryCheckRequired";
                    lock (stateGate) pairedHopMatch = leased;
                }
            }
            catch (Exception ex) { StrictFailure(plan, generation, ex); }
            finally { Interlocked.Exchange(ref strictChecking, 0); }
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
            lock (writeGate)
            {
                bool current = strict && CurrentStrict(plan);
                bool intact = current && SameIdentities(installed, effectiveAppIds);
                bool ready = intact && leased && Fresh() && !inconsistent && pid == verifiedPid &&
                    supervisor.Pid == pid && supervisor.RestartCount == verifiedRestart &&
                    (bool)s["ProxyListenerVerified"] && conflicts.Count == 0 &&
                    (!p.ProtectSystemDns || (dnsRouteVerified && (bool)s["DnsListenerVerified"]));
                string state = !strict ? "Off" : !intact || revokeFailed ? "IsolationFailed" :
                    leased && !ready ? "Pending" :
                    strictChecking != 0 || (!leased && successfulChecks > 0) ? "Checking" :
                    ready ? "Ready" : "Isolated";
                s["StrictState"] = state;
                s["StrictIsolated"] = intact && !leased && !revokeFailed;
                s["StrictReason"] = !strict ? "" : !intact ? "RulesUnverified" : strictReason;
                s["StrictValidUntilUtc"] = current && validThrough != 0 ? validUntil.ToString("u", CultureInfo.InvariantCulture) : "";
                s["StrictSuccesses"] = current ? successfulChecks : 0;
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
