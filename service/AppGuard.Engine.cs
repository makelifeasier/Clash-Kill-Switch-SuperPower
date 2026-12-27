// The single writer for application rules. Strict verification manages only temporary
// exceptions to an independently persistent blocking policy.
using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Security.AccessControl;
using System.Security.Principal;
using System.Text;
using System.Threading;

namespace MihomoAppGuard
{
    public interface IPolicyStore
    {
        /// <summary>Returns null when no policy file exists.</summary>
        string Load();
        /// <summary>Atomically replaces the stored policy.</summary>
        void Save(string json);
    }

    public sealed class FilePolicyStore : IPolicyStore
    {
        private readonly string path;
        public FilePolicyStore(string path) { this.path = path; }
        public string PathName { get { return path; } }

        public static string DefaultDirectory
        {
            get { return Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.CommonApplicationData), "MihomoKillSwitch"); }
        }

        /// <summary>Optional trust check run before loading (production: FileTrust.UntrustedWriter).</summary>
        public Func<string, string> UntrustedWriter;

        public string Load()
        {
            if (!File.Exists(path)) return null;
            if (UntrustedWriter != null)
            {
                string why = UntrustedWriter(path);
                if (why != null) throw new PolicyException("Stored policy is not admin-only (" + why + ") and was not loaded.");
            }
            var info = new FileInfo(path);
            if (info.Length > PolicyJson.MaxDocumentBytes) throw new PolicyException("Stored policy is too large.");
            return File.ReadAllText(path, new UTF8Encoding(false, true));
        }

        public void Save(string json)
        {
            string dir = Path.GetDirectoryName(path);
            LockDirectory(dir);
            string temp = Path.Combine(dir, ".app-policy-" + Guid.NewGuid().ToString("N") + ".tmp");
            try
            {
                File.WriteAllText(temp, json, new UTF8Encoding(false));
                if (File.Exists(path)) File.Replace(temp, path, null);
                else File.Move(temp, path);
            }
            finally { if (File.Exists(temp)) File.Delete(temp); }
        }

        /// <summary>
        /// Machine policy lives in a directory owned by Administrators and writable only by SYSTEM and Administrators;
        /// users get no access. Also locks the pending\ and protected\ subdirectories the tray and the user write into.
        /// </summary>
        public static void EnsureProtectedDirectory(string dir)
        {
            LockDirectory(dir);
            foreach (string sub in new[] { "pending", "protected" }) LockDirectory(Path.Combine(dir, sub));
        }

        internal static void LockDirectory(string dir)
        {
            Directory.CreateDirectory(dir);
            if ((new DirectoryInfo(dir).Attributes & FileAttributes.ReparsePoint) != 0)
                throw new PolicyException("Refusing a reparse point at " + dir + ".");
            var sec = new DirectorySecurity();
            sec.SetOwner(new SecurityIdentifier(WellKnownSidType.BuiltinAdministratorsSid, null));
            sec.SetAccessRuleProtection(true, false);
            sec.AddAccessRule(new FileSystemAccessRule(new SecurityIdentifier(WellKnownSidType.LocalSystemSid, null),
                FileSystemRights.FullControl, InheritanceFlags.ContainerInherit | InheritanceFlags.ObjectInherit, PropagationFlags.None, AccessControlType.Allow));
            sec.AddAccessRule(new FileSystemAccessRule(new SecurityIdentifier(WellKnownSidType.BuiltinAdministratorsSid, null),
                FileSystemRights.FullControl, InheritanceFlags.ContainerInherit | InheritanceFlags.ObjectInherit, PropagationFlags.None, AccessControlType.Allow));
            Directory.SetAccessControl(dir, sec);
        }
    }

    public sealed class EngineOptions
    {
        public string InstallRoot;                          // directory of the service executable
        public IPathFacts PathFacts = new RealPathFacts();
        public Func<string, string> UntrustedWriter = FileTrust.UntrustedWriter;
        public Func<string, string> UntrustedExecutor = FileTrust.UntrustedExecutor;
        public Func<RulePlan, IList<byte[]>, bool> HandoverPlanInstalled;
        public Action<bool> ConfigureSystemDns;
        internal Action VerifySystemDns;
        internal Func<ProtectionOwnership.DesktopPorts> DesktopPorts;
        internal Func<bool> LegacyRelayRules;
        internal Func<DateTime> UtcNow = delegate { return DateTime.UtcNow; };
        internal Action<string, bool> ConfigurePackageTag;
        internal Action<string> VerifyPackageTag;
        internal Action<string> VerifyPackageProcesses;
        internal Action<List<PlanIdentity>> RequireClosed;
        internal Action CleanupUnusedPackageTags;
        public Func<int, int, Uri, EgressObserver> ObserverFactory = delegate(int port, int timeout, Uri uri) { return new EgressObserver(port, uri, timeout, null); };
        public int EgressTimeoutMs = 15000;
    }

    public sealed partial class AppGuardEngine : IRequestHandler, IDisposable
    {
        private readonly Hosting hosting;
        private readonly IRuleExecutor executor;
        private readonly IPolicyStore store;
        private readonly ISocketTable sockets;
        private readonly ProxySupervisor supervisor;
        private readonly EngineOptions options;

        private readonly object writeGate = new object();   // serializes every rule mutation
        private readonly object stateGate = new object();   // guards the fields below

        private AppPolicy effective = AppPolicy.CreateDisabledDefault();
        private RulePlan effectivePlan;
        private List<byte[]> effectiveAppIds;
        private string lastError = "";
        private DateTime? lastAppliedUtc;
        private List<string> warnings = new List<string>();
        private string lastEvent = "";
        private bool inconsistent;
        private bool dnsRouteVerified;
        private CheckTracker firstHop = new CheckTracker { Name = "FirstHop" };
        private CheckTracker egress = new CheckTracker { Name = "Egress" };
        private DateTime nextFirstHopUtc = DateTime.MinValue;
        private DateTime nextEgressUtc = DateTime.MinValue;
        private DateTime nextInspectUtc = DateTime.MinValue;
        private Timer timer;
        private int ticking;
        private int firstHopPid;
        private int egressPid;
        private bool pairedHopMatch;

        public AppGuardEngine(Hosting hosting, IRuleExecutor executor, IPolicyStore store, ISocketTable sockets,
            ProxySupervisor supervisor, EngineOptions options)
        {
            if (executor.Hosting != hosting) throw new ArgumentException("Executor hosting mismatch.");
            this.hosting = hosting;
            this.executor = executor;
            this.store = store;
            this.sockets = sockets;
            this.supervisor = supervisor;
            this.options = options;
        }

        public Hosting Hosting { get { return hosting; } }

        /// <summary>
        /// Startup reconciliation. Existing persistent rules are never removed because the policy file is
        /// missing or unreadable; a stop, crash or upgrade is not a user disable.
        /// </summary>
        public void Start(bool startTimer)
        {
            lock (writeGate)
            {
                AppPolicy stored;
                try
                {
                    string json = store.Load();
                    if (json == null) stored = AppPolicy.CreateDisabledDefault();
                    else
                    {
                        PolicyParseResult parsed = PolicyJson.Parse(json);
                        stored = parsed.Policy;
                        if (parsed.Migrated) SetWarning(parsed.MigrationNote);
                    }
                }
                catch (Exception ex)
                {
                    List<Guid> present = SafeListFilters();
                    SetError("Stored policy is unreadable (" + ex.Message + "). " +
                        (present.Count > 0 ? "Existing application rules were retained." : "No application rules are installed."));
                    inconsistent = present.Count > 0;
                    if (startTimer) StartTimer();
                    return;
                }

                if (stored.Enabled)
                {
                    List<string> conflicts = OwnershipConflicts(stored);
                    if (conflicts.Count != 0 || (stored.Verification.StrictExit && hosting != Hosting.Persistent))
                    {
                        // Preserve the last owner's filters. Never synthesize a new generic plan
                        // for a reserved identity, including when its executable has disappeared.
                        lock (stateGate)
                        {
                            effective = stored;
                            inconsistent = true;
                            lastError = conflicts.Count != 0
                                ? "Stored policy retained. Explicitly disable it before migration. " + String.Join(" ", conflicts)
                                : "Strict exit protection belongs to the persistent service.";
                        }
                        if (startTimer) StartTimer();
                        return;
                    }
                }
                bool hostedHere = stored.Enabled && (hosting == Hosting.Session || stored.ServiceHosting);
                if (!hostedHere)
                {
                    List<Guid> leftovers = SafeListFilters();
                    lock (stateGate)
                    {
                        effective = stored;
                        if (leftovers.Count > 0)
                        {
                            inconsistent = true;
                            lastError = "Application rules are present but the stored policy does not host them here. They were retained. " +
                                        "Disable again or run the emergency recovery command to remove them.";
                        }
                    }
                }
                else
                {
                    try { ApplyLocked(stored, "startup"); }
                    catch (Exception ex) { AdoptInstalledRules(stored, ex); }
                }
            }
            if (startTimer) StartTimer();
        }

        /// <summary>
        /// Startup could not re-validate the stored policy (for example a selected program is missing). Keep the
        /// installed rules, report the policy as enabled and inconsistent, adopt the installed identities so
        /// self-heal can still work, and keep supervising the protected proxy. Nothing is loosened.
        /// </summary>
        private void AdoptInstalledRules(AppPolicy stored, Exception cause)
        {
            RulePlan plan = null;
            List<byte[]> ids = null;
            try
            {
                plan = RulePlanner.Build(stored, hosting, options.ConfigurePackageTag != null);
                InstalledState st = executor.Inspect(plan);
                // Never reconstruct a different saved plan over a retained v2 fence.
                // Leave no effective plan for the self-heal loop to replay.
                if (!st.Complete && hosting == Hosting.Persistent && executor.ListProductFilters().Any(IsolationPolicy.IsFence))
                    throw new PolicyException("Account isolation is unconfirmed.");
                var adopted = new List<byte[]>();
                for (int i = 0; i < plan.Identities.Count; i++)
                {
                    byte[] id;
                    if (!st.InstalledAppIds.TryGetValue(i, out id)) { adopted = null; break; }
                    adopted.Add(id);
                }
                ids = adopted;
                if (ids == null) plan = null;
            }
            catch (Exception) { plan = null; ids = null; }
            lock (stateGate)
            {
                effective = stored;
                effectivePlan = plan;
                effectiveAppIds = ids;
                inconsistent = true;
                lastError = "Startup could not re-validate the stored policy (" + cause.Message + "). Installed rules were retained" +
                    (plan != null ? " and are monitored." : "; they could not be matched to the policy. Apply again or disable.");
            }
            // Reconciliation failed. Keep existing restrictions, but do not start an unverified proxy.
            supervisor.Configure(null);
        }

        private void StartTimer()
        {
            timer = new Timer(delegate { Tick(); }, null, 1000, 5000);
            strictWake = new Timer(delegate { StrictTick(); }, null, Timeout.Infinite, Timeout.Infinite);
            strictTimer = new Timer(delegate { StrictTick(); }, null, 1000, 1000);
        }

        private List<Guid> SafeListFilters()
        {
            try { return executor.ListProductFilters(); }
            catch (Exception) { return new List<Guid>(); }
        }

        public void Tick()
        {
            if (Interlocked.Exchange(ref ticking, 1) == 1) return;
            try
            {
                // Each stage is isolated so one failure cannot starve the others.
                try { SuperviseProxy(); } catch (Exception ex) { SetError("Proxy supervision failed: " + ex.Message); }
                DateTime now = DateTime.UtcNow;
                if (now >= nextInspectUtc)
                {
                    nextInspectUtc = now.AddSeconds(30);
                    try { SelfHeal(); } catch (Exception ex) { SetError("Rule inspection failed: " + ex.Message); }
                }
                lock (stateGate) if (effective.Enabled && effective.Verification.StrictExit) return;
                if (now >= nextFirstHopUtc)
                {
                    nextFirstHopUtc = now.AddSeconds(60);
                    try { RunFirstHopCheck(); } catch (Exception ex) { SetError("First-hop check failed: " + ex.Message); }
                }
                RunScheduledEgressCheck();
            }
            finally { Interlocked.Exchange(ref ticking, 0); }
        }

        /// <summary>Re-installs rules that disappeared outside the product while the policy is enabled here.</summary>
        internal void SelfHeal()
        {
            lock (writeGate)
            {
                RulePlan plan; List<byte[]> ids;
                lock (stateGate) { plan = effectivePlan; ids = effectiveAppIds; }
                if (plan == null) return;
                InstalledState st = executor.Inspect(plan);
                if (!st.Complete || (plan.LeasePermits.Count > 0 && !SameIdentities(st, ids)))
                {
                    if (plan.LeasePermits.Count > 0) IsolateLocked("RulesIncomplete");
                    try
                    {
                        executor.Replace(plan, ids);
                        if (plan.LeasePermits.Count > 0 && revokeFailed)
                        {
                            IsolateLocked("RulesRepaired");
                            if (revokeFailed) return;
                        }
                        SetEvent("Rules were incomplete (" + st.MissingKeys.Count + " missing, " + st.UnexpectedKeys.Count + " unexpected) and were re-applied.");
                    }
                    catch (Exception ex)
                    {
                        SetError("Rules are incomplete and re-applying failed: " + ex.Message);
                        return;
                    }
                }
                // Strict probes verify package and DNS state outside writeGate. An
                // active lease must remain revocable during these slower OS calls.
                if (plan.LeasePermits.Count > 0 && leased) return;
                if (options.VerifyPackageTag != null)
                {
                    foreach (string family in PackageFamilies(plan))
                    {
                        try { options.VerifyPackageTag(family); }
                        catch
                        {
                            if (plan.LeasePermits.Count > 0) IsolateLocked("PackageTagFailure");
                            try { options.ConfigurePackageTag(family, true); }
                            catch (Exception ex) { SetError("Package tag policy repair failed for " + family + ": " + ex.Message); }
                        }
                    }
                }
                if (plan.ProtectSystemDns)
                {
                    try
                    {
                        options.ConfigureSystemDns(true);
                        lock (stateGate) dnsRouteVerified = true;
                    }
                    catch (Exception ex)
                    {
                        lock (stateGate) dnsRouteVerified = false;
                        if (plan.LeasePermits.Count > 0) IsolateLocked("DnsRouteFailure");
                        SetError("System DNS route verification failed. The DNS fence remains active: " + ex.Message);
                    }
                }
            }
        }

        public void Apply(AppPolicy requested)
        {
            lock (writeGate) ApplyLocked(requested, "apply");
        }

        private static IEnumerable<string> PackageFamilies(RulePlan plan)
        {
            return plan == null ? Enumerable.Empty<string>() :
                plan.Identities.Where(identity => identity.PackageFamily != null).Select(identity => identity.PackageFamily);
        }

        // The proxy has not been trusted yet. Keep the requested deny scope; never
        // grant access to a proxy or reserve a system port while checking its files.
        private static RulePlan InitialBlock(RulePlan plan, int selectedCount)
        {
            var block = new RulePlan {
                Hosting = plan.Hosting, ProviderKey = plan.ProviderKey, SublayerKey = plan.SublayerKey,
                PolicyFingerprint = "initial-block:" + plan.PolicyFingerprint,
                Identities = plan.Identities.GetRange(0, selectedCount),
                DedicatedMachine = plan.DedicatedMachine,
                Filters = plan.Filters.FindAll(f => f.Action == PlanAction.Block &&
                    (RulePlanner.IsMachineBlock(plan, f) ||
                     (f.Conditions.Count == 1 && (f.Conditions[0].Field == PlanField.AccountSid ||
                     (f.Conditions[0].IdentitySlot >= 0 && f.Conditions[0].IdentitySlot < selectedCount)))))
            };
            RulePlanner.AssertInvariants(block);
            return block;
        }

        private void ApplyLocked(AppPolicy requested, string reason)
        {
            AppPolicy next = requested.Clone();
            if (reason != "startup")
            {
                GuardSessionMutation();
                // A retained policy may still be enabled after an ownership conflict.
                // Never replace untracked rules: a failed save could not restore them.
                if (inconsistent && effectivePlan == null && executor.ListProductFilters().Count > 0)
                    throw new PolicyException("Existing rules were retained. Resolve the conflict and restart the service to reconcile them, or explicitly disable them.");
                if (effective.Enabled && ProtectionOwnership.Conflicts(effective, null).Count > 0)
                    throw new PolicyException("Explicitly disable the existing specialized policy before migration.");
                if (effective.Enabled && effective.Isolation != null &&
                    (next.Isolation == null || next.Isolation.AccountSid != effective.Isolation.AccountSid ||
                     next.Isolation.DedicatedMachine != effective.Isolation.DedicatedMachine ||
                     next.Applications.Count != 1 || effective.Applications.Count != 1 ||
                     !String.Equals(effective.Applications[0].Path, next.Applications[0].Path, StringComparison.OrdinalIgnoreCase)))
                    throw new PolicyException("Explicitly disable isolation before changing its scope, account or target path.");
                if (effective.Enabled && effective.Verification.StrictExit && (!next.Enabled || !next.Verification.StrictExit ||
                    (effective.Verification.CrossCheckUrl != null && next.Verification.CrossCheckUrl == null)))
                    throw new PolicyException("Explicitly disable strict protection before selecting a weaker policy.");
            }
            List<string> newWarnings = PolicyValidator.Validate(next, options.PathFacts);

            if (!next.Enabled) { DisableLocked(next); return; }
            if (next.Isolation != null) IsolationPolicy.RequireLocalAccount(next.Isolation.AccountSid);
            if (next.Verification.StrictExit && (hosting != Hosting.Persistent || !(executor is IVerificationLease)))
                throw new PolicyException("A persistent service with dynamic permit support is required for strict protection.");
            List<string> conflicts = ProtectionOwnership.Conflicts(next, null);
            if (conflicts.Count != 0) throw new PolicyException(String.Join(" ", conflicts));

            if (next.ProtectSystemDns && (hosting != Hosting.Persistent || options.ConfigureSystemDns == null))
                throw new PolicyException("The installed system service is required for system DNS protection.");
            List<byte[]> ids = ResolveIdentities(next);
            if (hosting == Hosting.Persistent && !next.ServiceHosting)
            {
                CheckInstallLayout(next);
                // Handover to a tray-hosted session: never drop persistent rules until session rules exist.
                RulePlan sessionPlan = RulePlanner.Build(next, Hosting.Session, options.ConfigurePackageTag != null);
                if (options.HandoverPlanInstalled == null || !options.HandoverPlanInstalled(sessionPlan, ids))
                    throw new PolicyException("The session host has not installed this complete policy; persistent rules were kept.");
                bool hadSystemDns = effectivePlan != null && effectivePlan.ProtectSystemDns;
                if (hadSystemDns) options.ConfigureSystemDns(false);
                try { store.Save(PolicyJson.Serialize(next)); }
                catch
                {
                    if (hadSystemDns) options.ConfigureSystemDns(true);
                    throw;
                }
                try { executor.RemoveAll(); }
                catch
                {
                    if (hadSystemDns) options.ConfigureSystemDns(true);
                    throw;
                }
                supervisor.Configure(null);
                lock (stateGate)
                {
                    effective = next; effectivePlan = null; effectiveAppIds = null; lastError = ""; inconsistent = false;
                    dnsRouteVerified = false;
                    lastAppliedUtc = DateTime.UtcNow; warnings = newWarnings;
                }
                SetEvent("Service hosting turned off. Protection now lasts only while the session host (tray) runs.");
                if (options.CleanupUnusedPackageTags != null)
                {
                    try { options.CleanupUnusedPackageTags(); }
                    catch (Exception ex) { SetWarning("Unused package tag cleanup failed: " + ex.Message); }
                }
                return;
            }

            RulePlan plan = RulePlanner.Build(next, hosting, options.ConfigurePackageTag != null);
            RulePlanner.AssertInvariants(plan);

            RulePlan previousPlan; List<byte[]> previousIds;
            lock (stateGate) { previousPlan = effectivePlan; previousIds = effectiveAppIds; }

            // Only a verified, unchanged identity has continuous coverage.
            var entering = new List<PlanIdentity>();
            if (reason == "apply" && options.RequireClosed != null)
            {
                bool covered = previousPlan != null && SameIdentities(executor.Inspect(previousPlan), previousIds);
                for (int i = 0; i < next.Applications.Count; i++)
                {
                    if (next.Isolation == null && covered && previousPlan.Identities.Where((item, j) =>
                        item.Kind == PlanIdentityKind.Selected && previousIds[j].SequenceEqual(ids[i])).Any()) continue;
                    entering.Add(plan.Identities[i]);
                }
                if (entering.Count > 0) options.RequireClosed(entering);
            }

            if (previousPlan != null && previousPlan.LeasePermits.Count > 0)
                IsolateBeforeMutationLocked("PolicyChange");
            bool alreadyInstalled = false;
            if (reason == "startup")
            {
                // A restart or upgrade must not churn rules that already match the stored policy.
                InstalledState st = executor.Inspect(plan);
                alreadyInstalled = st.Complete;
                for (int i = 0; alreadyInstalled && i < ids.Count; i++)
                {
                    byte[] installedId;
                    alreadyInstalled = st.InstalledAppIds.TryGetValue(i, out installedId) && installedId.SequenceEqual(ids[i]);
                }
                if (!alreadyInstalled && hosting == Hosting.Persistent && executor.ListProductFilters().Any(IsolationPolicy.IsFence))
                    throw new PolicyException("Existing account fences differ from the saved policy. Retaining isolation.");
            }
            bool previousDns = previousPlan != null && previousPlan.ProtectSystemDns;
            bool initialBlock = false, rulesReplaced = false, routeChanged = false;
            var previousFamilies = new HashSet<string>(PackageFamilies(previousPlan), StringComparer.OrdinalIgnoreCase);
            var nextFamilies = new HashSet<string>(PackageFamilies(plan), StringComparer.OrdinalIgnoreCase);
            var addedTags = new List<string>();
            var removedTags = new List<string>();
            try
            {
                // First opt-in only. A restart, update, or untracked persistent rule set must
                // never lose its existing restrictions to a temporary, narrower plan.
                if (reason == "apply" && previousPlan == null && executor.ListProductFilters().Count == 0)
                {
                    int count = next.Applications.Count;
                    executor.Replace(InitialBlock(plan, count), ids.GetRange(0, count));
                    initialBlock = true;
                }
                CheckInstallLayout(next);
                if (next.ProtectSystemDns)
                    CheckSystemDnsPortAvailable(next.ProtectedProxy);

                if (previousDns && !next.ProtectSystemDns)
                {
                    routeChanged = true;
                    options.ConfigureSystemDns(false);
                }
                if (!alreadyInstalled)
                {
                    executor.Replace(plan, ids);
                    initialBlock = false;
                    rulesReplaced = true;
                }
                // Detect launches racing the first check and WFP commit before saving.
                if (entering.Count > 0) options.RequireClosed(entering);
                if (options.ConfigurePackageTag != null)
                {
                    foreach (string family in nextFamilies)
                    {
                        // Deployment can succeed before process verification throws.
                        if (!previousFamilies.Contains(family)) addedTags.Add(family);
                        options.ConfigurePackageTag(family, true);
                    }
                    foreach (string family in previousFamilies.Except(nextFamilies, StringComparer.OrdinalIgnoreCase))
                    {
                        removedTags.Add(family);
                        options.ConfigurePackageTag(family, false);
                    }
                }
                if (next.ProtectSystemDns)
                {
                    routeChanged = true;
                    options.ConfigureSystemDns(true);
                }
                if (reason != "startup") store.Save(PolicyJson.Serialize(next));
            }
            catch (Exception applyError)
            {
                if (reason == "startup" || (!initialBlock && !rulesReplaced && !routeChanged && addedTags.Count == 0 && removedTags.Count == 0)) throw;
                string rollback;
                try
                {
                    // A failed second transaction leaves only the temporary blocks. Keep
                    // effectivePlan null if their removal fails, so status cannot claim Active.
                    if (initialBlock) executor.RemoveAll();
                    if (routeChanged && !previousDns) options.ConfigureSystemDns(false);
                    if (rulesReplaced)
                    {
                        if (previousPlan != null) executor.Replace(previousPlan, previousIds);
                        else executor.RemoveAll();
                        rulesReplaced = false;
                    }
                    var tagErrors = new List<Exception>();
                    foreach (string family in removedTags)
                    {
                        try { options.ConfigurePackageTag(family, true); }
                        catch (Exception ex) { tagErrors.Add(ex); }
                    }
                    foreach (string family in addedTags)
                    {
                        try { options.ConfigurePackageTag(family, false); }
                        catch (Exception ex) { tagErrors.Add(ex); }
                    }
                    if (routeChanged && previousDns) options.ConfigureSystemDns(true);
                    if (tagErrors.Count != 0) throw new AggregateException("Package tag rollback failed.", tagErrors);
                    rollback = "previous rules restored";
                }
                catch (Exception rbError)
                {
                    lock (stateGate) inconsistent = true;
                    if (routeChanged) lock (stateGate) dnsRouteVerified = false;
                    rollback = "restoring the previous state also failed (" + rbError.Message + "); verify the effective status";
                    if (rulesReplaced)
                        lock (stateGate) { effectivePlan = plan; effectiveAppIds = ids; }
                }
                throw new PolicyException("Applying or saving the policy failed (" + applyError.Message + "); " + rollback + ".");
            }

            // A prior non-strict connection to the same proxy must not outlive
            // activation. Tear down both ends before accepting new strict probes.
            if (next.Verification.StrictExit) supervisor.Configure(null);
            supervisor.Configure(next.ProtectedProxy);
            ResetStrictLocked();
            lock (stateGate)
            {
                effective = next; effectivePlan = plan; effectiveAppIds = ids;
                dnsRouteVerified = next.ProtectSystemDns;
                lastError = ""; inconsistent = false; lastAppliedUtc = DateTime.UtcNow; warnings = newWarnings;
                firstHop = new CheckTracker { Name = "FirstHop" };
                egress = new CheckTracker { Name = "Egress" };
                firstHopPid = egressPid = 0;
                pairedHopMatch = false;
                nextEgressUtc = options.UtcNow().AddSeconds(20);
                if (supervisor.LintWarnings != null) warnings.AddRange(supervisor.LintWarnings);
            }
            nextFirstHopUtc = DateTime.UtcNow.AddSeconds(10);
        }

        public void Disable()
        {
            lock (writeGate)
            {
                AppPolicy next;
                GuardSessionMutation();
                lock (stateGate) next = effective.Clone();
                next.Enabled = false;
                DisableLocked(next);
            }
        }

        /// <summary>Explicit user disable: remove rules first, then record the disabled policy.</summary>
        private void DisableLocked(AppPolicy next)
        {
            // Do not expose a live isolated image to ordinary networking on disable.
            // A service stop is separate and leaves the persistent account fence in place.
            if (effective.Isolation != null && effectivePlan != null && options.RequireClosed != null)
                options.RequireClosed(effectivePlan.Identities.GetRange(0, 1));
            bool hadSystemDns = effectivePlan != null && effectivePlan.ProtectSystemDns;
            lock (stateGate) hadSystemDns |= effective.ProtectSystemDns;
            if (effectivePlan != null && effectivePlan.LeasePermits.Count != 0) IsolateBeforeMutationLocked("Disabling");
            string dnsCleanupWarning = null;
            if (hosting == Hosting.Persistent && options.ConfigureSystemDns != null)
            {
                try { options.ConfigureSystemDns(false); }
                catch (Exception ex)
                {
                    if (hadSystemDns) throw;
                    dnsCleanupWarning = "Windows DNS policy cleanup could not be verified: " + ex.Message;
                }
            }
            try { executor.RemoveAll(); }
            catch
            {
                if (hadSystemDns)
                {
                    lock (stateGate) dnsRouteVerified = false;
                    options.ConfigureSystemDns(true);
                    lock (stateGate) dnsRouteVerified = true;
                }
                throw;
            }
            supervisor.Configure(null);
            ResetStrictLocked();
            try { store.Save(PolicyJson.Serialize(next)); }
            catch (Exception ex)
            {
                lock (stateGate) { effectivePlan = null; effectiveAppIds = null; effective = next; inconsistent = true; }
                throw new PolicyException("Rules were removed, but saving the disabled policy failed (" + ex.Message +
                    "). The service will not reinstall them unless the stored policy still says enabled; check status after restart.");
            }
            lock (stateGate)
            {
                effective = next; effectivePlan = null; effectiveAppIds = null;
                dnsRouteVerified = false;
                lastError = ""; inconsistent = false; lastAppliedUtc = DateTime.UtcNow;
            }
            if (dnsCleanupWarning != null) SetWarning(dnsCleanupWarning);
            if (options.CleanupUnusedPackageTags != null)
            {
                try { options.CleanupUnusedPackageTags(); }
                catch (Exception ex)
                {
                    SetError("Protection is disabled, but package tag cleanup failed: " + ex.Message);
                    throw;
                }
            }
            SetEvent("Application protection disabled by an administrator.");
        }

        private void CheckInstallLayout(AppPolicy p)
        {
            List<string> conflicts = OwnershipConflicts(p);
            if (conflicts.Count != 0) throw new PolicyException(String.Join(" ", conflicts));
            if (options.InstallRoot == null) return;
            string protectedDir = Path.Combine(options.InstallRoot, "protected") + "\\";
            if (!p.ProtectedProxy.Executable.StartsWith(protectedDir, StringComparison.OrdinalIgnoreCase))
                throw new PolicyException("The protected proxy must be a dedicated copy under " + protectedDir +
                    " so a shared Mihomo instance cannot serve the protected path.");
            foreach (string path in new[] { p.ProtectedProxy.Executable, p.ProtectedProxy.Config })
            {
                string why = options.UntrustedWriter(path);
                if (why != null) throw new PolicyException("Protected proxy files must be writable only by administrators: " + why);
            }
            string execution = options.UntrustedExecutor(p.ProtectedProxy.Executable);
            if (execution != null)
                throw new PolicyException("The protected proxy executable must be restricted to administrators and SYSTEM: " + execution);
            if (p.ProtectSystemDns && !ProtectedConfigLint.HasSystemDnsListener(File.ReadAllText(p.ProtectedProxy.Config)))
                throw new PolicyException("System DNS requires the protected Mihomo config to enable dns.listen on 127.0.0.1:53.");
        }

        private List<byte[]> ResolveIdentities(AppPolicy p)
        {
            var ids = new List<byte[]>();
            var identities = new List<SelectedIdentity>(p.Applications);
            identities.Add(new SelectedIdentity { Path = p.ProtectedProxy.Executable });
            if (p.Isolation != null && p.Isolation.DedicatedMachine)
                identities.Add(new SelectedIdentity { Path = IsolationPolicy.VerifierPath });
            for (int i = 0; i < identities.Count; i++)
            {
                SelectedIdentity identity = identities[i];
                string name = identity.PackageFamily ?? identity.Path;
                byte[] id;
                try { id = ResolveIdentity(identity.Path, identity.PackageFamily); }
                catch (Exception ex) { throw new PolicyException("Cannot resolve identity for " + name + ": " + ex.Message); }
                for (int j = 0; j < ids.Count; j++)
                    if (ids[j].SequenceEqual(id))
                        throw new PolicyException("Duplicate identity: " + name + " and " +
                            (identities[j].PackageFamily ?? identities[j].Path) + " resolve to the same identity.");
                ids.Add(id);
            }
            return ids;
        }

        private byte[] ResolveIdentity(string path, string packageFamily)
        {
            return packageFamily == null ? executor.ResolveAppId(path) : WfpRuleExecutor.ResolvePackageSid(packageFamily);
        }

        public void RunFirstHopCheck()
        {
            AppPolicy p; RulePlan plan;
            lock (stateGate) { p = effective; plan = effectivePlan; }
            if (!p.Enabled || p.ProtectedProxy == null || plan == null) return;
            int pid = supervisor.Pid;
            FirstHopResult r = SocketClassifier.CheckFirstHop(sockets.Snapshot(), pid, p.ProtectedProxy.FirstHops);
            if (p.Verification.StrictExit && (r.Verdict == FirstHopVerdict.Mismatch || r.Verdict == FirstHopVerdict.ProxyNotRunning))
                lock (writeGate) if (CurrentStrict(plan)) IsolateLocked(r.Verdict.ToString());
            lock (stateGate)
            {
                if (!ReferenceEquals(plan, effectivePlan)) return;
                firstHopPid = pid;
                firstHop.Record(r.Verdict.ToString(), r.Verdict == FirstHopVerdict.Match, r.Detail, null);
            }
        }

        // Saving an observer for a manual check or safe launch does not consent
        // to background requests. Strict verification has its own watchdog.
        internal void RunScheduledEgressCheck()
        {
            RulePlan scheduled;
            lock (stateGate)
            {
                DateTime now = options.UtcNow();
                if (!effective.Enabled || effectivePlan == null || effective.Verification.StrictExit ||
                    !effective.Verification.PeriodicExit || now < nextEgressUtc) return;
                scheduled = effectivePlan;
                nextEgressUtc = now.AddSeconds(effective.Verification.IntervalSeconds);
            }
            try { RunEgressCheck(scheduled); }
            catch (Exception ex) { SetError("Egress check failed: " + ex.Message); }
        }

        public void RunEgressCheck() { RunEgressCheck(null); }

        private void RunEgressCheck(RulePlan scheduled)
        {
            AppPolicy p; RulePlan plan;
            lock (stateGate) { p = effective; plan = effectivePlan; }
            if (!p.Enabled || p.ProtectedProxy == null || plan == null) return;
            if (scheduled != null && !ReferenceEquals(scheduled, plan)) return;
            if (p.Verification.StrictExit) { StrictProbe(plan); return; }
            // Do not reuse a previous launch approval if this probe aborts or times out.
            lock (stateGate)
            {
                if (!ReferenceEquals(plan, effectivePlan)) return;
                pairedHopMatch = false;
            }
            if (p.Verification.ObserverUrl == null)
            {
                lock (stateGate) egress.Record("NotConfigured", false, "No egress observer configured; final egress is unverified.", null);
                return;
            }
            int pid = supervisor.Pid;
            if (!TrustedListener(p.ProtectedProxy, pid) || !executor.Inspect(plan).Complete)
            {
                lock (stateGate) if (ReferenceEquals(plan, effectivePlan))
                    egress.Record("ProxyUnavailable", false, "No verified protected listener with complete application rules.", null);
                return;
            }
            EgressObserver obs = options.ObserverFactory(p.ProtectedProxy.Port, options.EgressTimeoutMs, new Uri(p.Verification.ObserverUrl));
            FirstHopResult tunnelHop = null;
            EgressResult r = obs.Check(p.Verification.ExpectedExitIps, delegate(System.Net.IPEndPoint client)
            {
                return supervisor.Pid == pid && executor.Inspect(plan).Complete &&
                    SocketClassifier.HasProxyConnection(sockets.Snapshot(), pid, p.ProtectedProxy.Port, client);
            }, delegate
            {
                tunnelHop = SocketClassifier.CheckFirstHop(sockets.Snapshot(), pid, p.ProtectedProxy.FirstHops);
            });
            // In ordinary mode, verification is advisory and never changes rules.
            bool listenerStillTrusted = TrustedListener(p.ProtectedProxy, pid) && executor.Inspect(plan).Complete;
            lock (stateGate)
            {
                if (!ReferenceEquals(plan, effectivePlan)) return;
                egressPid = listenerStillTrusted ? pid : 0;
                pairedHopMatch = listenerStillTrusted && tunnelHop != null && tunnelHop.Verdict == FirstHopVerdict.Match;
                if (listenerStillTrusted && tunnelHop != null)
                {
                    firstHopPid = pid;
                    firstHop.Record(tunnelHop.Verdict.ToString(), pairedHopMatch, tunnelHop.Detail, null);
                }
                if (listenerStillTrusted)
                    egress.Record(r.Verdict.ToString(), r.Verdict == EgressVerdict.Match, r.Detail, r.ObservedTag);
                else egress.Record("ProxyUnavailable", false, "The protected listener or policy changed during verification.", null);
            }
        }

        private bool TrustedListener(ProtectedProxySettings proxy, int pid)
        {
            return pid > 0 && supervisor.Pid == pid && !supervisor.ConfigDrift &&
                SocketClassifier.CheckListener(IpHelperSocketTable.Listeners(sockets, proxy.Port), proxy.Port, proxy.Executable, sockets.ImageOf, pid).Verdict == ListenerVerdict.Owned;
        }

        private bool SystemDnsListenerReady(int pid)
        {
            if (pid <= 0 || supervisor.ConfigDrift) return false;
            bool udp = false, tcp = false;
            foreach (SocketRow row in sockets.Snapshot())
            {
                if (row.LocalPort != 53 || (row.Protocol == SocketProtocol.Tcp && row.State != SocketRow.StateListen)) continue;
                if (row.Pid != pid || !System.Net.IPAddress.Loopback.Equals(row.LocalAddress)) return false;
                udp |= row.Protocol == SocketProtocol.Udp;
                tcp |= row.Protocol == SocketProtocol.Tcp;
            }
            return udp && tcp && supervisor.Pid == pid;
        }

        private void CheckSystemDnsPortAvailable(ProtectedProxySettings proxy)
        {
            int pid = supervisor.Pid;
            foreach (SocketRow row in sockets.Snapshot())
            {
                if (row.LocalPort != 53 || (row.Protocol == SocketProtocol.Tcp && row.State != SocketRow.StateListen)) continue;
                if (row.Pid != pid || pid <= 0 || !System.Net.IPAddress.Loopback.Equals(row.LocalAddress) ||
                    !String.Equals(sockets.ImageOf(pid), proxy.Executable, StringComparison.OrdinalIgnoreCase))
                    throw new PolicyException("Another listener is using DNS port 53. System DNS protection was not changed.");
            }
        }

        private void SetError(string message) { lock (stateGate) lastError = message; }
        private void SetWarning(string message) { lock (stateGate) warnings.Add(message); }
        private void SetEvent(string message)
        {
            lock (stateGate) lastEvent = DateTime.UtcNow.ToString("u", CultureInfo.InvariantCulture) + " " + message;
        }

        public Dictionary<string, object> BuildStatus()
        {
            AppPolicy p; RulePlan plan; List<byte[]> ids; string err; DateTime? applied; List<string> warn; string evt; bool incon, dnsRoute;
            lock (stateGate)
            {
                p = effective; plan = effectivePlan; ids = effectiveAppIds; err = lastError; applied = lastAppliedUtc;
                warn = new List<string>(warnings); evt = lastEvent; incon = inconsistent; dnsRoute = dnsRouteVerified;
            }
            var s = new Dictionary<string, object>();
            s["Hosting"] = hosting.ToString();
            s["Lifetime"] = hosting == Hosting.Persistent
                ? "Service-managed persistent rules. They stay when the tray exits, the service stops or crashes, and across upgrades and reboots; only an explicit disable removes them."
                : "Session-hosted rules. They end when the session host (tray) exits.";
            s["PolicyEnabled"] = p.Enabled;
            s["ServiceHostingSetting"] = p.ServiceHosting;
            s["SupportsDedicatedMachine"] = hosting == Hosting.Persistent;
            s["IsolationDedicatedMachine"] = p.Isolation != null && p.Isolation.DedicatedMachine;
            s["PolicyFingerprint"] = p.Enabled ? p.Fingerprint() : "";
            s["LastAppliedUtc"] = applied.HasValue ? applied.Value.ToString("u", CultureInfo.InvariantCulture) : "";
            s["LastError"] = err;
            s["LastEvent"] = evt;
            s["Warnings"] = warn.ToArray();
            s["Inconsistent"] = incon;

            InstalledState installed = null;
            string rulesState;
            try
            {
                installed = executor.Inspect(plan);
                if (plan == null) rulesState = installed.PresentKeys.Count + installed.UnexpectedKeys.Count > 0 ? "UnexpectedRulesPresent" : "Off";
                else rulesState = installed.Complete ? "Active" : "Incomplete";
            }
            catch (Exception ex) { rulesState = "Unknown"; err = err + " Rule inspection failed: " + ex.Message; s["LastError"] = err; }
            s["RulesActive"] = rulesState == "Active";
            s["RulesState"] = rulesState;
            if (installed != null)
            {
                s["RulesPresent"] = installed.PresentKeys.Count;
                s["RulesMissing"] = installed.MissingKeys.Count;
                s["RulesUnexpected"] = installed.UnexpectedKeys.Count;
            }

            var identities = new List<object>();
            bool allVerified = plan != null;
            var selectedImages = new List<string>();
            bool includesPackages = false;
            bool packageCoverageUnknown = false;
            if (plan != null)
            {
                for (int i = 0; i < plan.Identities.Count; i++)
                {
                    PlanIdentity pi = plan.Identities[i];
                    bool packaged = pi.PackageFamily != null;
                    if (packaged) includesPackages = true;
                    else if (pi.Kind == PlanIdentityKind.Selected) selectedImages.Add(pi.Path);
                    var d = new Dictionary<string, object>();
                    if (packaged) d["PackageFamily"] = pi.PackageFamily;
                    else d["Path"] = pi.Path;
                    d["Kind"] = packaged ? "Package" : pi.Kind == PlanIdentityKind.Selected ? pi.Role.ToString() : pi.Kind.ToString();
                    bool present = packaged || options.PathFacts.FileExists(pi.Path);
                    if (!packaged) d["Present"] = present;
                    bool verified = false;
                    string detail;
                    byte[] installedId = null;
                    if (installed != null) installed.InstalledAppIds.TryGetValue(i, out installedId);
                    if (!present) detail = "Executable is missing. Rules still match this path if the file returns.";
                    else if (installedId == null) detail = "Installed rule for this identity was not found.";
                    else
                    {
                        try
                        {
                            byte[] current = ResolveIdentity(pi.Path, pi.PackageFamily);
                            verified = current.SequenceEqual(installedId);
                            detail = verified ? "Configured identity matches the installed rules." : "Configured identity differs from the installed rules; apply again.";
                            if (verified && packaged && options.VerifyPackageTag != null)
                            {
                                options.VerifyPackageTag(pi.PackageFamily);
                                if (options.VerifyPackageProcesses != null) options.VerifyPackageProcesses(pi.PackageFamily);
                            }
                        }
                        catch (Exception ex) { verified = false; detail = "Identity could not be verified: " + ex.Message; }
                    }
                    if (packaged && !verified) packageCoverageUnknown = true;
                    d["Verified"] = verified;
                    d["Detail"] = detail;
                    if (!verified) allVerified = false;
                    identities.Add(d);
                }
            }
            s["IdentityVerified"] = allVerified;
            if (packageCoverageUnknown)
            {
                s["RulesActive"] = false;
                if (rulesState == "Active") s["RulesState"] = "PackageIdentityUnverified";
            }
            s["Identities"] = identities.ToArray();
            if (includesPackages) s["NativeIceAddressPrivacy"] = "APP_CONTROLLED";

            var proxy = new Dictionary<string, object>();
            bool listenerVerified = false;
            int proxyPid = supervisor.Pid;
            if (p.Enabled && p.ProtectedProxy != null && plan != null)
            {
                proxy["Port"] = p.ProtectedProxy.Port;
                proxy["State"] = supervisor.State.ToString();
                proxy["Detail"] = supervisor.Detail;
                proxy["ConfigDrift"] = supervisor.ConfigDrift;
                proxy["Restarts"] = supervisor.RestartCount;
                proxy["LastExitUtc"] = supervisor.LastExitUtc.HasValue ? supervisor.LastExitUtc.Value.ToString("u", CultureInfo.InvariantCulture) : "";
                var hops = new List<object>();
                foreach (HopEndpoint h in p.ProtectedProxy.FirstHops) hops.Add(h.ToString()); // protocol/port only, no address
                proxy["FirstHops"] = hops.ToArray();
                try
                {
                    ListenerResult lr = SocketClassifier.CheckListener(sockets.Snapshot(), p.ProtectedProxy.Port, p.ProtectedProxy.Executable, sockets.ImageOf);
                    proxy["Listener"] = lr.Verdict.ToString();
                    listenerVerified = rulesState == "Active" && allVerified && TrustedListener(p.ProtectedProxy, proxyPid);
                }
                catch (Exception ex) { proxy["Listener"] = "Unknown: " + ex.Message; }
            }
            s["ProxyListenerVerified"] = listenerVerified;
            s["Proxy"] = proxy;
            lock (stateGate)
            {
                s["ProxyPathVerified"] = listenerVerified && ReferenceEquals(plan, effectivePlan) &&
                    firstHopPid == proxyPid && egressPid == proxyPid &&
                    firstHop.LastVerdict == "Match" && egress.LastVerdict == "Match";
                s["LaunchPathVerified"] = pairedHopMatch && (bool)s["ProxyPathVerified"];
                s["FirstHopCheck"] = TrackerStatus(firstHop);
                s["PeriodicExit"] = p.Enabled && (p.Verification.PeriodicExit || p.Verification.StrictExit);
                s["ObserverConfigured"] = !String.IsNullOrEmpty(p.Verification.ObserverUrl);
                s["ExitVerificationScope"] = p.Enabled && (bool)s["ObserverConfigured"] ? "ObserverRequestOnly" : "None";
                s["EgressCheck"] = TrackerStatus(egress);
            }

            if (plan != null)
            {
                try
                {
                    SelectedSocketAudit a = SocketClassifier.AuditSelected(sockets.Snapshot(), selectedImages, p.ProtectedProxy.Port, sockets.ImageOf);
                    var audit = new Dictionary<string, object>();
                    audit["SelectedProcesses"] = a.SelectedProcesses;
                    audit["ProtectedPathSockets"] = a.ProtectedPathSockets;
                    audit["OtherLoopbackSockets"] = a.OtherLoopbackSockets;
                    audit["NonLoopbackSockets"] = a.NonLoopbackSockets;
                    audit["UnattributedProcesses"] = a.UnattributedProcesses;
                    if (includesPackages)
                        audit["Scope"] = "Win32 paths only. Packaged socket ownership is not measured by this audit.";
                    s["SocketAudit"] = audit;
                }
                catch (Exception ex) { s["SocketAudit"] = "Unavailable: " + ex.Message; }
            }

            if (!p.ProtectSystemDns)
                s["Dns"] = "NOT_PROTECTED: name lookups through the Windows DNS Client run in svchost.exe, a separate identity. " +
                           "Selected apps' own UDP/TCP 53 is blocked, which does not establish DNS leak protection.";
            else
            {
                bool dnsReady = false;
                try { dnsReady = rulesState == "Active" && SystemDnsListenerReady(proxyPid); }
                catch (Exception) { }
                s["DnsListenerVerified"] = dnsReady;
                s["SystemDnsRouteVerified"] = dnsRoute;
                s["Dns"] = rulesState == "Active"
                    ? (dnsReady && dnsRoute ? "SYSTEM_DNS_RESTRICTED: loopback DNS route and supervised listener verified." :
                        "SYSTEM_DNS_CLOSED: DNS rules remain active and the resolver route or listener is not verified.")
                    : "SYSTEM_DNS_UNVERIFIED: expected system DNS restrictions are incomplete.";
            }
            s["NotCovered"] = new object[] {
                "Delegated requests by unselected processes. The separate system DNS option controls only Windows DNS Client.",
                "Requests delegated to processes outside a selected package, including unselected shared browsers.",
                "Enforcement before BFE loads persistent filters at boot, and during BFE interruption: unverified.",
                "Flows authorized before rules were committed rely on ALE reauthorization: verify per guest matrix.",
                "ICMP and raw sockets from selected apps: unverified."
            };
            AppendStrictStatus(s, p, plan, proxyPid, installed);
            return s;
        }

        private static Dictionary<string, object> TrackerStatus(CheckTracker t)
        {
            var d = new Dictionary<string, object>();
            d["Verdict"] = t.LastVerdict;
            d["Detail"] = t.LastDetail;
            d["LastRunUtc"] = t.LastRunUtc.HasValue ? t.LastRunUtc.Value.ToString("u", CultureInfo.InvariantCulture) : "";
            d["LastMatchUtc"] = t.LastMatchUtc.HasValue ? t.LastMatchUtc.Value.ToString("u", CultureInfo.InvariantCulture) : "";
            d["ConsecutiveNonMatches"] = t.ConsecutiveNonMatches;
            d["LastEvent"] = t.LastEvent;
            if (t.LastTag != null) d["ObservedTag"] = t.LastTag;
            return d;
        }

        public Dictionary<string, object> Handle(string command, Dictionary<string, object> request, bool mayMutate, string caller)
        {
            var reply = new Dictionary<string, object>();
            switch (command)
            {
                case "status":
                    break;
                case "get-policy":
                {
                    AppPolicy p;
                    lock (stateGate) p = effective;
                    reply["Policy"] = PolicyJson.ParseValue(PolicyJson.Serialize(p));
                    break;
                }
                case "apply":
                {
                    PolicyJson.AllowKeys(request, "request", "Command", "Policy");
                    var policyObj = PolicyJson.ReadObject(PolicyJson.Require(request, "Policy"), "Policy");
                    PolicyParseResult parsed = PolicyJson.FromObject(policyObj);
                    try { Apply(parsed.Policy); }
                    catch (PolicyException ex)
                    {
                        SetError("Change rejected: " + ex.Message + " Inspect the current rule status before retrying.");
                        throw;
                    }
                    catch (Exception ex)
                    {
                        SetError("Apply failed: " + ex.Message + " Inspect the current rule status before retrying.");
                        Dictionary<string, object> e = PipeServer.Error("apply_failed", ex.Message);
                        e["Status"] = BuildStatus();
                        return e;
                    }
                    break;
                }
                case "disable":
                {
                    try { Disable(); }
                    catch (Exception ex)
                    {
                        SetError("Disable failed: " + ex.Message);
                        Dictionary<string, object> e = PipeServer.Error("disable_failed", ex.Message);
                        e["Status"] = BuildStatus();
                        return e;
                    }
                    break;
                }
                case "sync-rule-boundary":
                    if (!mayMutate || hosting != Hosting.Session)
                        return PipeServer.Error("access_denied", "An elevated local session owner is required.");
                    lock (writeGate)
                    {
                        RulePlan plan;
                        List<byte[]> ids;
                        lock (stateGate) { plan = effectivePlan; ids = effectiveAppIds; }
                        if (plan != null && !executor.Inspect(plan).Complete)
                            executor.Replace(plan, ids);
                    }
                    reply["Ok"] = true;
                    return reply;
                case "verify-now":
                    RunFirstHopCheck();
                    RunEgressCheck();
                    break;
                default:
                    return PipeServer.Error("unknown_command", "Unknown command.");
            }
            reply["Ok"] = true;
            reply["Status"] = BuildStatus();
            return reply;
        }

        public void Dispose()
        {
            if (timer != null) timer.Dispose();
            if (strictTimer != null) strictTimer.Dispose();
            lock (writeGate)
            {
                stopping = true;
                if (strictWake != null) strictWake.Dispose();
                try
                {
                    if (effectivePlan != null && effectivePlan.LeasePermits.Count != 0) IsolateLocked("Stopping");
                }
                finally { supervisor.Dispose(); }
            }
        }
    }
}
