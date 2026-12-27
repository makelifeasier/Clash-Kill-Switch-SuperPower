// Entry point for MihomoAppGuard.exe: the Windows service, the tray-bound session host, and CLI verbs.
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Security.Principal;
using System.ServiceProcess;
using System.Text;
using System.Threading;
using System.Web.Script.Serialization;

namespace MihomoAppGuard
{
    public sealed class AppGuardService : ServiceBase
    {
        private AppGuardEngine engine;
        private PipeServer server;
        private ModeTransitionBroker modeBroker;
        private IRuleExecutor executor;

        public AppGuardService()
        {
            ServiceName = AppGuardConstants.ServiceName;
            CanStop = true;
            CanShutdown = true;
            AutoLog = true;
        }

        protected override void OnStart(string[] args)
        {
            // Two package policy commands and their helper restarts can outlast the default SCM wait hint.
            RequestAdditionalTime(300000);
            // Take ownership of the machine-state directory before reading anything from it.
            FilePolicyStore.EnsureProtectedDirectory(FilePolicyStore.DefaultDirectory);
            HostParts parts = Program.CreateHost(Hosting.Persistent);
            executor = parts.Executor;
            engine = parts.Engine;
            modeBroker = new ModeTransitionBroker(engine);
            modeBroker.ProtectServiceTransition(false);
            engine.Start(true);
            server = new PipeServer(AppGuardConstants.PipeName, modeBroker, new ElevatedAdminAuthorizer(), AppGuardConstants.RequestTimeoutMs);
            server.Start();
        }

        protected override void OnStop() { Shutdown(); }
        protected override void OnShutdown() { Shutdown(); }

        // Stopping the service (crash, upgrade, SCM stop, OS shutdown) leaves persistent rules in place.
        // Protected applications fail closed until the service starts again or a user disables protection.
        private void Shutdown()
        {
            if (modeBroker != null) { modeBroker.ProtectServiceTransition(true); modeBroker = null; }
            if (server != null) { server.Dispose(); server = null; }
            if (engine != null) { engine.Dispose(); engine = null; }
            if (executor != null) { executor.Dispose(); executor = null; }
        }
    }

    // Keep native calls behind a single boundary so broker/IPC tests never touch WFP.
    internal class ModeFilters
    {
        internal virtual bool ResidentHasObjects() { return ClashKillSwitch.ResidentHasObjects(); }
        internal virtual bool ResidentVerified() { return ClashKillSwitch.ResidentVerified(); }
        internal virtual bool ResidentActive() { return ClashKillSwitch.ResidentActive(); }
        internal virtual void RepairResidentIfPresent() { ClashKillSwitch.RepairResidentIfPresent(); }
        internal virtual void SetResident(bool on)
        {
            ClashKillSwitch.SetResident(on);
            if (!on) ClashKillSwitch.PruneResidentSublayer();
        }

        internal virtual bool HasGlobalPacketPolicy() { return ClashKillSwitch.GetActiveSlot() >= 0 && ClashKillSwitch.HasGlobalPacketPolicy(); }
        internal virtual bool PersistentModeHoldVerified() { return ClashKillSwitch.PersistentModeHoldVerified(); }
        internal virtual bool ModeInterlockHasObjects() { return ClashKillSwitch.ModeInterlockHasObjects(); }
        internal virtual void SetPersistentModeHold(bool on) { ClashKillSwitch.SetPersistentModeHold(on); }

        internal virtual bool TryReleaseToPolicy(string mode, Dictionary<string, object> request)
        {
            uint index = 0;
            if (mode == "rule" &&
                (!UInt32.TryParse(ModeTransitionBroker.Value(request, "InterfaceIndex"), out index) || index == 0)) return false;
            return ClashKillSwitch.TryReleaseToPolicy(mode, index);
        }

        private ClashKillSwitch residentRule;
        internal virtual bool ResidentRuleActive()
        {
            return residentRule != null && ClashKillSwitch.ResidentRuleActive();
        }
        internal virtual void RevokeResidentRule()
        {
            if (residentRule == null) return;
            residentRule.Dispose();
            residentRule = null;
        }

        internal virtual bool RuleBoundaryHasObjects() { return ClashKillSwitch.RuleBoundaryHasObjects(); }
        internal virtual bool RuleBoundaryVerified() { return ClashKillSwitch.RuleBoundaryVerified(); }

        internal virtual void InstallRuleBoundary(Dictionary<string, object> request)
        {
            uint interfaceIndex;
            string core = ModeTransitionBroker.Value(request, "Core");
            if (!UInt32.TryParse(ModeTransitionBroker.Value(request, "InterfaceIndex"), out interfaceIndex) || interfaceIndex == 0 ||
                String.IsNullOrEmpty(core) || !Path.IsPathRooted(core) || FileTrust.UntrustedWriter(core) != null)
                throw new PolicyException("Rule mode must confirm a live TUN interface and an approved core image.");

            // The protected selection is published atomically only after the tray
            // verifies the signed package. Never accept both hashes at once.
            string root = Path.GetDirectoryName(Program.ExePath);
            string selected = Path.Combine(root, "CoreSwitch", "approved.sha256");
            string manifest = File.Exists(selected) ? selected : Path.Combine(root, "managed-core.sha256");
            if (FileTrust.UntrustedWriter(manifest) != null || new FileInfo(manifest).Length > 80 ||
                !String.Equals(File.ReadAllText(manifest).Trim(), FileTrust.Sha256(core), StringComparison.OrdinalIgnoreCase))
                throw new PolicyException("Rule mode core does not match the installed approval.");

            string path = Path.Combine(FilePolicyStore.DefaultDirectory, "rule-relay.json");
            var relayStore = new FilePolicyStore(path) { UntrustedWriter = FileTrust.UntrustedWriter };
            string relayJson = relayStore.Load();
            if (relayJson == null)
            {
                ClashKillSwitch.SetRuleBoundary(true, interfaceIndex, core, addApplicationHops: WfpRuleExecutor.AddApplicationRuleFirstHops);
            }
            else
            {
                var relay = PolicyJson.ParseValue(relayJson) as Dictionary<string, object>;
                string image = ModeTransitionBroker.Value(relay, "Executable");
                string expectedHash = ModeTransitionBroker.Value(relay, "Sha256");
                string protocol = ModeTransitionBroker.Value(relay, "Protocol");
                ushort port;
                System.Net.IPAddress address;
                if (relay == null || String.IsNullOrEmpty(image) || !Path.IsPathRooted(image) ||
                    String.Equals(Path.GetFullPath(core), Path.GetFullPath(image), StringComparison.OrdinalIgnoreCase) ||
                    FileTrust.UntrustedWriter(image) != null || String.IsNullOrEmpty(expectedHash) ||
                    !String.Equals(expectedHash, FileTrust.Sha256(image), StringComparison.OrdinalIgnoreCase) ||
                    !System.Net.IPAddress.TryParse(ModeTransitionBroker.Value(relay, "Address"), out address) ||
                    System.Net.IPAddress.IsLoopback(address) || (address.IsIPv4MappedToIPv6 || address.IsIPv6Multicast) ||
                    address.Equals(System.Net.IPAddress.Any) || address.Equals(System.Net.IPAddress.IPv6Any) ||
                    !UInt16.TryParse(ModeTransitionBroker.Value(relay, "Port"), out port) || port == 0 ||
                    (protocol != "tcp" && protocol != "udp"))
                    throw new PolicyException("The configured Rule relay is not pinned to an approved executable and endpoint.");

                ClashKillSwitch.SetRuleBoundary(true, interfaceIndex, core, image, address, port,
                    protocol == "tcp" ? (byte)6 : (byte)17, WfpRuleExecutor.AddApplicationRuleFirstHops);
            }
            if (!ClashKillSwitch.RuleBoundaryVerified())
                throw new InvalidOperationException("The Rule egress boundary could not be verified.");
            if (ResidentHasObjects())
            {
                RevokeResidentRule();
                residentRule = ClashKillSwitch.OpenResidentRule(interfaceIndex, core);
                if (!ResidentRuleActive()) throw new InvalidOperationException("Missing resident Rule lease.");
            }
        }

        internal virtual bool SyncSessionRuleBoundary()
        {
            if (!WfpRuleExecutor.SessionPlanExists()) return true;
            try
            {
                string result = AppGuardClient.Send(Program.SessionPipeName, "{\"Command\":\"sync-rule-boundary\"}",
                    Program.ExePath, 500, responseTimeoutMs: 2500);
                var reply = PolicyJson.ParseValue(result) as Dictionary<string, object>;
                object ok;
                return reply != null && reply.TryGetValue("Ok", out ok) && ok is bool && (bool)ok;
            }
            catch (Exception)
            {
                // The new Rule boundary still blocks the session proxy if its owner is busy or has exited.
                // The session's regular integrity check retries the reconciliation.
                return false;
            }
        }

        internal virtual void RemoveRuleBoundary()
        {
            if (ClashKillSwitch.RuleBoundaryHasObjects())
                ClashKillSwitch.SetRuleBoundary(false, 0, null);
            if (ClashKillSwitch.RuleBoundaryHasObjects())
                throw new InvalidOperationException("The Rule egress boundary still exists.");
        }
    }

    internal sealed class ModeTransitionBroker : IRequestHandler
    {
        // Legacy broker files remain readable. Only an explicit off transition may clear their hosts.

        private readonly IRequestHandler applications;
        private readonly IPolicyStore store;
        private readonly ModeFilters filters;
        private readonly object modeLock = new object();
        private bool shuttingDown;
        // Closed vocabulary, session-local and bounded. No request, caller or address is logged.
        private readonly Queue<string> events = new Queue<string>();
        private string lastEvent;
        private void Record(string code)
        {
            if (code == lastEvent) return;
            if (events.Count >= 24) events.Dequeue();
            events.Enqueue(DateTime.Now.ToString("HH:mm:ss", CultureInfo.InvariantCulture) + " " + code);
            lastEvent = code;
        }
        // A v1 core reads the generation *before* asking for a hold. Exactly
        // one such request can be outstanding. All access is under modeLock.
        private string pendingGeneration;
        private bool generationBlocked;

        public ModeTransitionBroker(IRequestHandler applications)
            : this(applications, new FilePolicyStore(Path.Combine(FilePolicyStore.DefaultDirectory, "mode-interlock.json"))
                { UntrustedWriter = FileTrust.UntrustedWriter }, new ModeFilters()) { }

        internal ModeTransitionBroker(IRequestHandler applications, IPolicyStore store, ModeFilters filters)
        {
            this.applications = applications;
            this.store = store;
            this.filters = filters;
        }

        internal static string Value(Dictionary<string, object> data, string key)
        {
            object item;
            return data != null && data.TryGetValue(key, out item) ? item as string : null;
        }

        private void RequireHeld()
        {
            if (!filters.PersistentModeHoldVerified()) filters.SetPersistentModeHold(true);
            if (!filters.PersistentModeHoldVerified())
                throw new InvalidOperationException("Could not verify the mode interlock in WFP.");
        }

        // The WFP objects are the opt-in. A missing policy file or a service restart
        // must never turn on resident protection for someone who did not request it.
        private bool ResidentAllowsGlobal()
        {
            return !filters.ResidentHasObjects() ||
                (filters.ResidentVerified() && filters.ResidentActive());
        }

        private void RepairResidentAtStartup()
        {
            if (!filters.ResidentHasObjects()) return;
            try
            {
                if (!filters.ResidentVerified())
                {
                    filters.RepairResidentIfPresent();
                    if (filters.ResidentHasObjects() && !filters.ResidentVerified())
                        throw new InvalidOperationException("Resident protection repair failed.");
                }
            }
            catch
            {
                // Preserve the independent transition hold while allowing an admin
                // to inspect the broken resident policy and retry or recover it.
                RequireHeld();
            }
        }

        internal void ProtectServiceTransition(bool stopping)
        {
            lock (modeLock)
            {
                shuttingDown = stopping;
                InvalidateConfirmation();
                Record(stopping ? "stopping" : "started");
                if (!stopping) RepairResidentAtStartup();
                Dictionary<string, object> policy;
                try { policy = ReadPolicy(); }
                catch (PolicyException)
                {
                    RequireHeld();
                    return;
                }
                string mode = Value(policy, "mode");
                if ((mode == "global" && (stopping || !filters.HasGlobalPacketPolicy() || !ResidentAllowsGlobal())) ||
                    (mode == "rule" && (!filters.RuleBoundaryVerified() || filters.ResidentHasObjects())) ||
                    Value(policy, "requested") != null)
                {
                    RequireHeld();
                    filters.RevokeResidentRule();
                    Record("recovery");
                }
                if (!stopping && (mode == "global" || mode == "rule"))
                {
                    // Rotation happens before the pipe is opened, including after a crash.
                    try { RenewGeneration(policy); }
                    catch { RequireHeld(); }
                }
            }
        }

        private void InvalidateConfirmation()
        {
            pendingGeneration = null;
            generationBlocked = true;
        }

        private void StorePolicy(Dictionary<string, object> policy)
        {
            // Failed persistence must never re-authorize the previous on-disk receipt.
            InvalidateConfirmation();
            store.Save(new JavaScriptSerializer().Serialize(policy));
            generationBlocked = false;
        }

        private void RenewGeneration(Dictionary<string, object> policy)
        {
            policy["generation"] = Guid.NewGuid().ToString("N");
            StorePolicy(policy);
        }

        private Dictionary<string, object> ReadPolicy()
        {
            string current = store.Load();
            if (current == null) return null;

            var parsed = PolicyJson.ParseValue(current) as Dictionary<string, object>;
            if (parsed == null) throw new PolicyException("Invalid mode interlock policy.");
            return parsed;
        }

        private static Dictionary<string, object> Unavailable(string message)
        {
            var result = PipeServer.Error("mode_unavailable", message);
            result["ProtectionReady"] = false;
            // Ok=false means these values must not be displayed as an off state.
            result["Resident"] = result["ResidentVerified"] = result["ResidentActive"] = false;
            return result;
        }

        public Dictionary<string, object> Handle(string command, Dictionary<string, object> request, bool mayMutate, string caller)
        {
            if (!command.StartsWith("mode-interlock-", StringComparison.Ordinal))
                return applications.Handle(command, request, mayMutate, caller);

            lock (modeLock)
            {
                if (command != "mode-interlock-status")
                {
                    if (shuttingDown) return PipeServer.Error("service_stopping", "Mode protection is stopping and will keep its network hold.");
                    if (!mayMutate) return PipeServer.Error("access_denied", "An elevated caller is required.");
                }

                Dictionary<string, object> policy = null;
                bool awaitingGlobal = false;
                bool? sessionRuleBoundaryReady = null;
                switch (command)
                {
                    case "mode-interlock-resident-on":
                        policy = ReadPolicy();
                        bool inRule = Value(policy, "mode") == "rule";
                        if (inRule != filters.RuleBoundaryHasObjects() || (inRule && !filters.RuleBoundaryVerified()))
                            return PipeServer.Error("rule_active", "Verify the Rule boundary before enabling resident protection.");
                        if (ProtectionOwnership.HasLegacyHosts(policy))
                            return PipeServer.Error("legacy_mode", "Complete migration or explicitly disable legacy mode protection first.");
                        if (inRule) RequireHeld();
                        filters.SetResident(true);
                        if (!filters.ResidentVerified())
                            return PipeServer.Error("resident_unverified", "Cannot verify resident protection in WFP.");
                        if (inRule || Value(policy, "mode") == "global")
                        {
                            policy["follow"] = true;
                            RenewGeneration(policy);
                        }
                        Record("resident-on");
                        break;
                    case "mode-interlock-resident-off":
                        policy = ReadPolicy();
                        filters.RevokeResidentRule();
                        if (policy != null && policy.Remove("follow")) RenewGeneration(policy);
                        filters.SetResident(false);
                        if (filters.ResidentHasObjects())
                            return PipeServer.Error("resident_remains", "Resident filters are still installed.");
                        Record("resident-off");
                        break;
                    case "mode-interlock-follow":
                        policy = ReadPolicy();
                        string previous = Value(policy, "mode"), target = Value(request, "Mode");
                        string before = Value(policy, "generation");
                        object canFollow;
                        if (String.IsNullOrEmpty(before) || before != Value(request, "Generation") ||
                            !((previous == "global" && target == "rule") || (previous == "rule" && target == "global")) ||
                            !policy.TryGetValue("follow", out canFollow) || !Object.Equals(canFollow, true) ||
                            policy.ContainsKey("requested") || ProtectionOwnership.HasLegacyHosts(policy) ||
                            generationBlocked || pendingGeneration != null || filters.ModeInterlockHasObjects() ||
                            !filters.ResidentVerified() ||
                            (previous == "rule" ? !filters.RuleBoundaryVerified() || !filters.ResidentRuleActive() :
                                !filters.HasGlobalPacketPolicy() || !filters.ResidentActive()))
                            return PipeServer.Error("stale_mode", "Resident handoff is not available for this request.");
                        RequireHeld();
                        filters.RevokeResidentRule();
                        policy["requested"] = target;
                        RenewGeneration(policy);
                        Record(target == "rule" ? "follow-rule" : "follow-global");
                        break;
                    case "mode-interlock-stage":
                        string mode = Value(request, "Mode");
                        object legacyFlag;
                        if ((mode != "global" && mode != "rule") ||
                            (request.TryGetValue("Claude", out legacyFlag) && !Object.Equals(legacyFlag, false)) ||
                            request.ContainsKey("claudeHosts"))
                            return PipeServer.Error("invalid_mode", "Only generic global and rule modes are supported.");
                        if (filters.ResidentHasObjects() && !filters.ResidentVerified())
                        {
                            RequireHeld();
                            return PipeServer.Error("resident_unverified", "The resident floor is incomplete.");
                        }
                        if (ProtectionOwnership.HasLegacyHosts(ReadPolicy()))
                            return PipeServer.Error("legacy_mode", "Existing specialized protection retained. Complete migration or explicitly disable it first.");
                        RequireHeld();
                        filters.RevokeResidentRule();
                        Record(mode == "rule" ? "stage-rule" : "stage-global");
                        policy = new Dictionary<string, object> {
                            { "mode", mode }, { "follow", filters.ResidentHasObjects() },
                            { "generation", Guid.NewGuid().ToString("N") },
                            { "broker", Program.ExePath },
                            { "claudeHosts", new string[0] }
                        };
                        StorePolicy(policy);
                        break;
                    case "mode-interlock-hold":
                        bool overlap = pendingGeneration != null || generationBlocked;
                        InvalidateConfirmation();
                        RequireHeld();
                        policy = ReadPolicy();
                        if (Value(policy, "requested") != null)
                            return PipeServer.Error("mode_pending", "Still waiting for a verified handoff.");
                        if (Value(policy, "mode") == "global" || Value(policy, "mode") == "rule")
                        {
                            // The legacy wire format has no request ID. Two pending holds
                            // cannot be disambiguated. Reject both and require a fresh read.
                            if (overlap)
                            {
                                RenewGeneration(policy);
                                return PipeServer.Error("stale_mode", "Overlapping mode requests. The network hold remains. Retry the transition.");
                            }
                            pendingGeneration = Value(policy, "generation");
                            generationBlocked = false;
                        }
                        break;
                    case "mode-interlock-conflict":
                        InvalidateConfirmation();
                        RequireHeld();
                        policy = ReadPolicy();
                        filters.RevokeResidentRule();
                        if (policy != null)
                        {
                            policy.Remove("requested");
                            RenewGeneration(policy);
                        }
                        Record("conflict");
                        break;
                    case "mode-interlock-confirm":
                        policy = ReadPolicy();
                        string generation = Value(request, "Generation");
                        if (generationBlocked || policy == null || String.IsNullOrEmpty(generation) ||
                            !String.Equals(generation, pendingGeneration, StringComparison.Ordinal) ||
                            !String.Equals(generation, Value(policy, "generation"), StringComparison.Ordinal) ||
                            !String.Equals(Value(request, "Mode"), Value(policy, "mode"), StringComparison.Ordinal))
                            return PipeServer.Error("stale_mode", "This confirmation does not match the current protective transition.");

                        // Both supported core versions always arm the hold before confirmation.
                        // Consume even on a failed install. An on-disk snapshot alone is never a receipt.
                        InvalidateConfirmation();
                        if (policy.ContainsKey("requested") || (filters.ResidentHasObjects() && !filters.ResidentVerified()))
                        {
                            RequireHeld();
                            return PipeServer.Error("resident_unverified", "A verified handoff is required.");
                        }

                        if (Value(policy, "mode") == "global" &&
                            (!filters.HasGlobalPacketPolicy() || !ResidentAllowsGlobal()))
                        {
                            RequireHeld();
                            // The tray POST rereads the policy once Global is installed.
                            RenewGeneration(policy);
                            awaitingGlobal = true;
                            break;
                        }

                        if (Value(policy, "mode") == "rule")
                        {
                            RequireHeld();
                            filters.RevokeResidentRule();
                            filters.InstallRuleBoundary(request);
                            sessionRuleBoundaryReady = filters.SyncSessionRuleBoundary();
                        }
                        else if (filters.RuleBoundaryHasObjects())
                        {
                            RequireHeld();
                            filters.RemoveRuleBoundary();
                        }

                        RenewGeneration(policy);
                        // A previous readback may be stale after session sync or disk IO.
                        // Commit the handoff only if the replacement still exists in WFP.
                        if (!filters.TryReleaseToPolicy(Value(policy, "mode"), request))
                        {
                            RequireHeld();
                            Record("recovery");
                            return PipeServer.Error("replacement_lost", "Protection changed during handoff. The network hold remains.");
                        }
                        if (filters.ModeInterlockHasObjects())
                            return PipeServer.Error("hold_remains", "The mode interlock is still installed.");
                        Record(Value(policy, "mode") == "rule" ? "rule" : "global");
                        break;
                    case "mode-interlock-off":
                        RequireHeld();
                        if (filters.ResidentHasObjects() && !filters.ResidentVerified())
                            return PipeServer.Error("resident_unverified", "Repair or explicitly disable resident protection before releasing the mode hold.");
                        policy = new Dictionary<string, object> { { "mode", "off" }, { "claudeHosts", new string[0] } };
                        StorePolicy(policy);
                        filters.RevokeResidentRule();
                        filters.RemoveRuleBoundary();
                        filters.SetPersistentModeHold(false);
                        Record(filters.ResidentHasObjects() ? "standby" : "off");
                        if (filters.ModeInterlockHasObjects())
                            return PipeServer.Error("hold_remains", "The mode interlock is still installed.");
                        break;
                    case "mode-interlock-status":
                        try { policy = ReadPolicy(); }
                        catch (Exception)
                        {
                            return Unavailable("Cannot verify the stored mode policy.");
                        }
                        break;
                    default:
                        return PipeServer.Error("unknown_command", "Unknown mode interlock command.");
                }

                bool legacy = ProtectionOwnership.HasLegacyHosts(policy);
                bool held = true, boundary = false, ready = false;
                bool resident, verified, active;
                try
                {
                    resident = filters.ResidentHasObjects();
                    verified = resident && filters.ResidentVerified();
                    active = verified && (Value(policy, "mode") == "rule" ?
                        filters.ResidentRuleActive() : (Value(policy, "mode") == "global" && filters.ResidentActive()));
                    held = filters.PersistentModeHoldVerified();
                    boundary = filters.RuleBoundaryVerified();
                    if (command == "mode-interlock-status" && !shuttingDown && !filters.ModeInterlockHasObjects())
                    {
                        bool global = filters.HasGlobalPacketPolicy();
                        ready = Value(policy, "requested") == null && (!resident || active) &&
                            ProtectionOwnership.Ready(Value(policy, "mode"), legacy, held, global, boundary);
                    }
                }
                catch (Exception)
                {
                    if (command != "mode-interlock-status") throw;
                    var unavailable = Unavailable("Cannot verify WFP mode protection.");
                    unavailable["LegacySpecializedPolicy"] = legacy;
                    return unavailable;
                }
                return new Dictionary<string, object> {
                    { "Ok", true }, { "Held", held },
                    { "Resident", resident }, { "ResidentVerified", verified }, { "ResidentActive", active },
                    { "Requested", Value(policy, "requested") }, { "Events", events.ToArray() },
                    { "AwaitingGlobal", awaitingGlobal },
                    { "SessionRuleBoundaryReady", sessionRuleBoundaryReady },
                    { "RuleBoundary", boundary },
                    { "Claude", legacy }, { "LegacySpecializedPolicy", legacy },
                    { "ProtectionReady", ready },
                    { "Mode", policy == null ? "off" : Value(policy, "mode") }
                };
            }
        }
    }

    public sealed class HostParts
    {
        public IRuleExecutor Executor;
        public AppGuardEngine Engine;
    }

    public static class Program
    {
        private const int ReadResponseTimeoutMs = 45000;
        public const string SessionPipeName = AppGuardConstants.PipeName + ".session";

        public static string ExePath { get { return Assembly.GetExecutingAssembly().Location; } }
        public static string InstallRoot { get { return Path.GetDirectoryName(ExePath); } }
        public static string PolicyPath { get { return Path.Combine(FilePolicyStore.DefaultDirectory, "app-policy.json"); } }

        public static HostParts CreateHost(Hosting hosting)
        {
            var executor = new WfpRuleExecutor(hosting);
            var sockets = new IpHelperSocketTable();
            string work = Path.Combine(FilePolicyStore.DefaultDirectory, "protected-run");
            var supervisor = new ProxySupervisor(sockets, work);
            var options = new EngineOptions {
                RequireClosed = delegate(List<PlanIdentity> targets) {
                    var paths = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
                    var families = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
                    foreach (PlanIdentity item in targets)
                        if (item.PackageFamily != null) families.Add(item.PackageFamily);
                        else paths.Add(item.Path);
                    int helper = families.Count == 0 ? 0 : AppGuardClient.GetRunningServicePid("CodexSandboxService.OpenAI.Codex");
                    Process[] processes = Process.GetProcesses();
                    try
                    {
                        foreach (Process process in processes)
                        {
                            // The packaged service is separately restarted and checked for its tag.
                            int pid = process.Id;
                            if ((paths.Count != 0 && paths.Contains(sockets.ImageOf(pid))) ||
                                (families.Count != 0 && pid != helper && families.Contains(PackageProcessTags.FamilyOf(pid))))
                                throw new PolicyException("请先退出新增应用及后台进程，再重新开启保护。Close the new application and retry (PID " + pid + ").");
                        }
                    }
                    finally { foreach (Process process in processes) process.Dispose(); }
                },
                InstallRoot = InstallRoot,
                DesktopPorts = ProtectionOwnership.ConfiguredPorts,
                LegacyRelayRules = WfpRuleExecutor.LegacyRelayRulesPresent,
                HandoverPlanInstalled = IsPlanInstalled,
                CleanupUnusedPackageTags = PackageTagPolicy.CleanupUnused,
                ConfigurePackageTag = delegate(string family, bool enabled) {
                    var tag = new PackageTagPolicy(family);
                    if (enabled)
                    {
                        tag.SetInstalled(true);
                        PackageProcessTags.RequireTaggedProcesses(tag.Family, tag.Tag);
                    }
                    else tag.RemoveIfUnused();
                },
                VerifyPackageTag = family => new PackageTagPolicy(family).VerifyInstalled(),
                VerifyPackageProcesses = family => PackageProcessTags.RequireTaggedProcesses(
                    family, RulePlanner.PackageTagForFamily(family), false),
                VerifySystemDns = SystemDnsPolicy.VerifyLoopbackRoute,
                ConfigureSystemDns = hosting == Hosting.Persistent ? (Action<bool>)SystemDnsPolicy.SetLoopbackRoute : null
            };
            var store = new FilePolicyStore(PolicyPath) { UntrustedWriter = FileTrust.UntrustedWriter };
            var engine = new AppGuardEngine(hosting, executor, store, sockets, supervisor, options);
            return new HostParts { Executor = executor, Engine = engine };
        }

        private static bool IsPlanInstalled(RulePlan plan, IList<byte[]> expectedAppIds)
        {
            using (var reader = new WfpRuleExecutor(plan.Hosting))
            {
                InstalledState state = reader.Inspect(plan);
                if (!state.Complete) return false;
                for (int i = 0; i < expectedAppIds.Count; i++)
                {
                    byte[] id;
                    if (!state.InstalledAppIds.TryGetValue(i, out id) ||
                        !System.Linq.Enumerable.SequenceEqual(id, expectedAppIds[i])) return false;
                }
                return true;
            }
        }

        public static int Main(string[] args)
        {
            if (args.Length == 0)
            {
                ServiceBase.Run(new AppGuardService());
                return 0;
            }
            try
            {
                switch (args[0])
                {
                    case "--session": return RunSession(args);
                    case "--emergency-remove": return EmergencyRemove();
                    case "--status": return Client("status", null, Has(args, "--session"));
                    case "--disable": return Client("disable", null, Has(args, "--session"));
                    case "--verify-now": return Client("verify-now", null, Has(args, "--session"));
                    case "--get-policy": return Client("get-policy", null, Has(args, "--session"));
                    case "--launch-isolated":
                        return LaunchIsolated(args);
                    case "--launch-protected-package":
                        return LaunchProtectedPackage(args);
                    case "--apply":
                    {
                        if (args.Length < 2) return Usage();
                        var extra = new Dictionary<string, object>();
                        extra["Policy"] = PolicyJson.ParseValue(File.ReadAllText(args[1], Encoding.UTF8));
                        return Client("apply", extra, Has(args, "--session"));
                    }
                    case "--mode-interlock-hold": return Client("mode-interlock-hold", null, false);
                    case "--mode-interlock-status": return Client("mode-interlock-status", null, false);
                    case "--mode-interlock-off": return Client("mode-interlock-off", null, false);
                    case "--mode-interlock-resident-on":
                    case "--mode-interlock-resident-off":
                        if (args.Length != 1) return Usage();
                        return Client(args[0].Substring(2), null, false);
                    case "--mode-interlock-conflict": return Client("mode-interlock-conflict", null, false);
                    case "--mode-interlock-stage":
                        if (args.Length != 2) return Usage();
                        return Client("mode-interlock-stage", new Dictionary<string, object> { { "Mode", args[1] } }, false);
                    case "--mode-interlock-follow":
                        if (args.Length != 3) return Usage();
                        return Client("mode-interlock-follow", new Dictionary<string, object> {
                            { "Mode", args[1] }, { "Generation", args[2] } }, false);
                    case "--mode-interlock-confirm":
                        if (args.Length != 3 && args.Length != 5) return Usage();
                        var confirmation = new Dictionary<string, object> { { "Mode", args[1] }, { "Generation", args[2] } };
                        if (args.Length == 5)
                        {
                            confirmation["Core"] = args[3];
                            confirmation["InterfaceIndex"] = args[4];
                        }
                        return Client("mode-interlock-confirm", confirmation, false);
                    case "--resident-check":
                        if (args.Length != 1) return Usage();
                        return ClashKillSwitch.ResidentHasObjects() ? 8 : 0;
                    case "--emergency-release-resident":
                        if (args.Length != 1) return Usage();
                        if (!IsElevated()) throw new UnauthorizedAccessException("An elevated caller is required.");
                        ClashKillSwitch.SetResident(false);
                        ClashKillSwitch.PruneResidentSublayer();
                        return ClashKillSwitch.ResidentHasObjects() ? 3 : 0;
                    case "--emergency-release-mode":
                        if (!IsElevated()) throw new UnauthorizedAccessException("An elevated caller is required.");
                        ClashKillSwitch.SetRuleBoundary(false, 0, null);
                        ClashKillSwitch.SetPersistentModeHold(false);
                        return ClashKillSwitch.ModeInterlockHasObjects() || ClashKillSwitch.RuleBoundaryHasObjects() ? 3 : 0;
                    case "--uninstall-check": return UninstallCheck();
                    default: return Usage();
                }
            }
            catch (Exception ex)
            {
                Console.Error.WriteLine("ERROR: " + ex.Message);
                return 1;
            }
        }

        private static bool Has(string[] args, string flag)
        {
            return Array.IndexOf(args, flag) > 0;
        }

        private static int Usage()
        {
            Console.Error.WriteLine("MihomoAppGuard.exe [--status|--disable|--verify-now|--get-policy] [--session]");
            Console.Error.WriteLine("MihomoAppGuard.exe --apply POLICY.json [--session]");
            Console.Error.WriteLine("MihomoAppGuard.exe --launch-isolated  (dedicated standard account, installed service)");
            Console.Error.WriteLine("MihomoAppGuard.exe --launch-protected-package PACKAGE_FAMILY [--session] [--interactive] [--lang zh|en]  (ordinary desktop user)");
            Console.Error.WriteLine("MihomoAppGuard.exe --session --parent PID   (tray-bound host; rules end when PID exits)");
            Console.Error.WriteLine("MihomoAppGuard.exe --mode-interlock-resident-on | --mode-interlock-resident-off (elevated)");
            Console.Error.WriteLine("MihomoAppGuard.exe --resident-check         (exit 8 if resident filters remain)");
            Console.Error.WriteLine("MihomoAppGuard.exe --emergency-release-resident (elevated; resident filters only)");
            Console.Error.WriteLine("MihomoAppGuard.exe --emergency-remove       (elevated; application protection only)");
            Console.Error.WriteLine("MihomoAppGuard.exe --uninstall-check        (exit 0 when no product rules remain)");
            return 2;
        }

        private static bool IsElevated()
        {
            using (WindowsIdentity id = WindowsIdentity.GetCurrent())
                return new WindowsPrincipal(id).IsInRole(WindowsBuiltInRole.Administrator);
        }

        private static int Client(string command, Dictionary<string, object> extra, bool session)
        {
            string pipe = session ? SessionPipeName : AppGuardConstants.PipeName;
            var req = extra != null ? new Dictionary<string, object>(extra) : new Dictionary<string, object>();
            req["Command"] = command;
            var json = new JavaScriptSerializer { MaxJsonLength = AppGuardConstants.MaxFrameBytes };
            // verify-now can run a 15 s egress check plus a first-hop check; leave room for both.
            // App Control may refresh two policies and restart two packaged helpers.
            // Keep the pipe connection deadline short while allowing the serialized mutation to finish.
            bool modeInterlock = command.StartsWith("mode-interlock-", StringComparison.Ordinal);
            int responseTimeout = modeInterlock ? 6000 : (command == "apply" || command == "disable" ? 600000 : ReadResponseTimeoutMs);
            int connectTimeout = modeInterlock ? 2500 : 30000;
            // Read-only service clients include the unelevated Windows link dispatcher.
            // When Windows denies image queries, authenticate its server PID through SCM.
            bool allowServicePid = !session && (command == "status" || command == "mode-interlock-status");
            string reply = AppGuardClient.Send(pipe, json.Serialize(req), ExePath, connectTimeout,
                allowInstalledServicePid: allowServicePid, responseTimeoutMs: responseTimeout);
            Console.WriteLine(reply);
            var d = PolicyJson.ParseValue(reply) as Dictionary<string, object>;
            object ok;
            return d != null && d.TryGetValue("Ok", out ok) && ok is bool && (bool)ok ? 0 : 1;
        }

        [ComImport, Guid("2e941141-7f97-4756-ba1d-9decde894a3d"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
        private interface IApplicationActivationManager
        {
            [PreserveSig]
            int ActivateApplication([MarshalAs(UnmanagedType.LPWStr)] string app,
                [MarshalAs(UnmanagedType.LPWStr)] string arguments, uint options, out uint processId);
        }

        [DllImport("user32.dll", CharSet = CharSet.Unicode)]
        private static extern int MessageBox(IntPtr owner, string text, string caption, uint type);

        [DllImport("advapi32.dll", SetLastError = true)]
        private static extern bool GetTokenInformation(IntPtr token, int informationClass,
            out int value, int size, out int returned);

        private sealed class LaunchDenied : InvalidOperationException
        {
            internal readonly string Chinese;
            internal LaunchDenied(string english, string chinese) : base(english) { Chinese = chinese; }
        }

        private static Dictionary<string, object> ReadIsolation(string fingerprint, string grantId)
        {
            // A scheduled probe can overlap either of the two launch checks.
            // Never accept Checking as Ready, and never retry a revoked decision.
            var wait = Stopwatch.StartNew();
            Dictionary<string, object> state, reply;
            while (true)
            {
                string response = AppGuardClient.Send(AppGuardConstants.PipeName, "{\"Command\":\"status\"}", ExePath, 5000, true,
                    responseTimeoutMs: ReadResponseTimeoutMs);
                reply = PolicyJson.ParseValue(response) as Dictionary<string, object>;
                state = LaunchField(reply, "Status") as Dictionary<string, object>;
                if (!Object.Equals(LaunchField(reply, "Ok"), true)) break;
                string currentGrant = LaunchField(state, "IsolationGrantId") as string;
                if (String.IsNullOrEmpty(currentGrant) || (grantId != null && grantId != currentGrant))
                    throw new PolicyException("Isolation grant unavailable or changed.");
                grantId = currentGrant;
                if (!IsolationPolicy.CanWaitForLaunch(state, fingerprint, wait.ElapsedMilliseconds)) break;
                if (fingerprint == null) fingerprint = (string)state["PolicyFingerprint"];
                Thread.Sleep(60);
            }
            if (!Object.Equals(LaunchField(reply, "Ok"), true) ||
                !Object.Equals(LaunchField(state, "Hosting"), "Persistent") ||
                !Object.Equals(LaunchField(state, "StrictState"), "Ready") ||
                !Object.Equals(LaunchField(state, "RulesState"), "Active") ||
                !Object.Equals(LaunchField(state, "Inconsistent"), false) ||
                String.IsNullOrEmpty(LaunchField(state, "PolicyFingerprint") as string) ||
                (fingerprint != null && !Object.Equals(fingerprint, LaunchField(state, "PolicyFingerprint"))))
                throw new PolicyException("Isolation is not ready or the policy has changed. State=" +
                    LaunchField(state, "StrictState") + ", reason=" + LaunchField(state, "StrictReason"));
            foreach (string field in new[] { "PolicyEnabled", "StrictExit", "RulesActive", "IdentityVerified",
                "LaunchPathVerified", "ProxyListenerVerified", "IsolationImageVerified" })
                if (!Object.Equals(LaunchField(state, field), true))
                    throw new PolicyException("Isolation check failed: " + field);
            return state;
        }

        private static int LaunchIsolated(string[] args)
        {
            try
            {
                if (args.Length != 1) throw new PolicyException("The isolated launcher accepts no overrides.");
                var s = ReadIsolation(null, null);
                string grantId = (string)s["IsolationGrantId"];
                string fingerprint = (string)s["PolicyFingerprint"];
                return IsolatedLaunch.Run((string)s["IsolationAccountSid"], (string)s["IsolationImagePath"],
                    (string)s["IsolationImageSha256"], () => ReadIsolation(fingerprint, grantId) != null);
            }
            catch (Exception ex)
            {
                Console.Error.WriteLine("Isolation denied. " + ex.GetType().Name + " " + ex.Message);
                return 18;
            }
        }

        private static int LaunchProtectedPackage(string[] args)
        {
            if (args.Length < 2) return Usage();
            bool session = false, interactive = false;
            string language = null, policyFingerprint = null;
            for (int i = 2; i < args.Length; ++i)
            {
                if (args[i] == "--session" && !session) session = true;
                else if (args[i] == "--interactive" && !interactive) interactive = true;
                else if (args[i] == "--policy-fingerprint" && policyFingerprint == null && i + 1 < args.Length)
                    policyFingerprint = args[++i];
                else if (args[i] == "--lang" && language == null && i + 1 < args.Length &&
                    (args[i + 1] == "zh" || args[i + 1] == "en")) language = args[++i];
                else return Usage();
            }
            try
            {
                string family = PolicyJson.NormalizeSupportedPackageFamily(args[1]);
                if (family != ProtectionOwnership.SupportedLaunchFamily)
                    throw new LaunchDenied("Use the separate desktop protection program.", "请使用独立的桌面专项保护程序。");
                int desktopSession;
                using (Process self = Process.GetCurrentProcess()) desktopSession = self.SessionId;
                using (WindowsIdentity id = WindowsIdentity.GetCurrent())
                {
                    int elevated, returned;
                    if (desktopSession == 0 || !Environment.UserInteractive || id.IsSystem || IsElevated() ||
                        !GetTokenInformation(id.Token, 20 /* TokenElevation */, out elevated, sizeof(int), out returned) ||
                        returned != sizeof(int) || elevated != 0)
                        throw new LaunchDenied("Start from your desktop as a standard user, without Run as administrator.",
                            "请在普通用户桌面启动，不要以管理员身份运行。");
                }

                // Keep concurrent tray and CLI launches in this desktop session from racing each other.
                bool created;
                using (var gate = new Mutex(false, @"Local\MihomoAppGuard.Launch." + family, out created))
                {
                    if (!created) throw new LaunchDenied("A protected launch is in progress. Wait for it to finish.",
                        "受保护启动正在进行，请等待本次启动完成。");
                    ActivateProtectedPackage(family, desktopSession, session, policyFingerprint);
                }
                return 0;
            }
            catch (Exception ex)
            {
                if (!interactive || !Environment.UserInteractive) throw;
                bool zh = (language ?? CultureInfo.CurrentUICulture.TwoLetterISOLanguageName) == "zh";
                var denial = ex as LaunchDenied;
                string message = denial != null ? (zh ? denial.Chinese : denial.Message) :
                    (zh ? "无法确认启动条件。请检查应用安装和保护服务，在托盘重新验证代理后重试。" :
                          "Could not start the package. Check its installation and the protection service, then verify the proxy again in the tray.");
                Console.Error.WriteLine("ERROR: " + ex.Message);
                MessageBox(IntPtr.Zero, message, zh ? "受保护启动失败" : "Protected launch failed", 0x30);
                return 1;
            }
        }

        private static void RequireClosedPackage(string family, int desktopSession)
        {
            // Match the signed package, including background processes with another image name.
            const string mainImage = "ChatGPT";
            Process[] candidates = Process.GetProcesses();
            try
            {
                foreach (Process candidate in candidates)
                {
                    if (candidate.SessionId != desktopSession) continue;
                    string actual = PackageProcessTags.FamilyOf(candidate.Id);
                    if (String.Equals(actual, family, StringComparison.OrdinalIgnoreCase))
                        throw new LaunchDenied("Exit " + mainImage + " Desktop and its background processes, then retry.",
                            "请完全退出 " + mainImage + " 桌面版及其后台进程，再重试。");
                    // Windows can deny access to unrelated system processes even in the desktop session.
                    if (actual == null && String.Equals(candidate.ProcessName, mainImage, StringComparison.OrdinalIgnoreCase))
                        throw new LaunchDenied("Cannot identify a running " + mainImage + " process. Close it and retry.",
                            "无法核验正在运行的 " + mainImage + " 进程。请将其关闭后重试。");
                }
            }
            finally { foreach (Process candidate in candidates) candidate.Dispose(); }
        }

        private static void ActivateProtectedPackage(string family, int desktopSession, bool session, string policyFingerprint)
        {
            var json = new JavaScriptSerializer { MaxJsonLength = AppGuardConstants.MaxFrameBytes };
            string pipe = session ? SessionPipeName : AppGuardConstants.PipeName;
            string request = json.Serialize(new Dictionary<string, object> { { "Command", "status" } });
            var clsid = new Guid("45ba127d-10a8-46ea-8ab7-56ea9078943c");
            var activation = (IApplicationActivationManager)Activator.CreateInstance(Type.GetTypeFromCLSID(clsid, true));
            try
            {
                string response = AppGuardClient.Send(pipe, request, ExePath, 5000, !session,
                    responseTimeoutMs: ReadResponseTimeoutMs);
                var reply = PolicyJson.ParseValue(response) as Dictionary<string, object>;
                RequireClosedPackage(family, desktopSession);
                int port = ProtectedPackageLaunchPort(reply, family, policyFingerprint);
                string arguments = "--proxy-server=http://127.0.0.1:" + port.ToString(CultureInfo.InvariantCulture);
                string appId = family + "!App";
                uint pid;
                Marshal.ThrowExceptionForHR(activation.ActivateApplication(appId, arguments, 0, out pid));
                Console.WriteLine("App launch requested with the dedicated proxy. ICE candidate addresses are controlled by the application.");
            }
            finally { Marshal.ReleaseComObject(activation); }
        }

        private static object LaunchField(Dictionary<string, object> source, string key)
        {
            object value;
            return source != null && source.TryGetValue(key, out value) ? value : null;
        }

        private static bool FreshMatch(Dictionary<string, object> state, string key, DateTime now)
        {
            var check = LaunchField(state, key) as Dictionary<string, object>;
            DateTime ran;
            return Object.Equals(LaunchField(check, "Verdict"), "Match") &&
                DateTime.TryParseExact(LaunchField(check, "LastRunUtc") as string, "u", CultureInfo.InvariantCulture,
                    DateTimeStyles.AssumeUniversal | DateTimeStyles.AdjustToUniversal, out ran) &&
                ran <= now && now - ran <= TimeSpan.FromSeconds(60);
        }

        internal static int ProtectedPackageLaunchPort(Dictionary<string, object> reply, string family, string policyFingerprint = null)
        {
            var state = LaunchField(reply, "Status") as Dictionary<string, object>;
            if (family != ProtectionOwnership.SupportedLaunchFamily || Object.Equals(LaunchField(state, "LegacySpecializedPolicy"), true))
                throw new LaunchDenied("This package is not managed here.", "此应用不由本工具启动。");
            if (Object.Equals(LaunchField(state, "StrictExit"), true) &&
                !Object.Equals(LaunchField(state, "StrictState"), "Ready"))
                throw new LaunchDenied("Strict exit verification is not ready.", "严格出口校验尚未就绪。");
            if (!Object.Equals(LaunchField(reply, "Ok"), true) || !Object.Equals(LaunchField(state, "PolicyEnabled"), true) ||
                !Object.Equals(LaunchField(state, "RulesActive"), true) || !Object.Equals(LaunchField(state, "RulesState"), "Active") ||
                !Object.Equals(LaunchField(state, "Inconsistent"), false))
                throw new LaunchDenied("Apply application protection and confirm its rules are active before launching.",
                    "请先应用程序保护并确认规则已生效，再启动。");

            if (policyFingerprint != null && !Object.Equals(policyFingerprint, LaunchField(state, "PolicyFingerprint")))
                throw new LaunchDenied("The applied policy changed. Verify again before launching.", "保护策略已变更，请重新校验后启动。");
            bool selected = false;
            var entries = LaunchField(state, "Identities") as System.Collections.IEnumerable;
            if (entries != null)
                foreach (object entry in entries)
                {
                    var identity = entry as Dictionary<string, object>;
                    if (!Object.Equals(LaunchField(identity, "PackageFamily"), family)) continue;
                    if (selected || !Object.Equals(LaunchField(identity, "Verified"), true))
                        throw new LaunchDenied("Package identity could not be confirmed. Reapply application protection.",
                            "无法确认应用包身份。请重新应用程序保护。");
                    selected = true;
                }
            if (!selected) throw new LaunchDenied("Select this desktop package in Application Protection and apply the settings.",
                "请在应用保护中选中该桌面应用包，并应用设置。");

            if (!Object.Equals(LaunchField(state, "IdentityVerified"), true))
                throw new LaunchDenied("Reapply application protection to verify all selected identities.",
                    "请重新应用程序保护，确认所选应用的身份均已通过验证。");
            string dns = LaunchField(state, "Dns") as string;
            if (dns == null || (!dns.StartsWith("SYSTEM_DNS_RESTRICTED:", StringComparison.Ordinal) &&
                                !dns.StartsWith("NOT_PROTECTED:", StringComparison.Ordinal)))
                throw new LaunchDenied("System DNS protection is not ready. Check the resolver and verify the protected proxy again.",
                    "系统 DNS 保护尚未就绪。请检查解析器并重新验证专用代理。");

            var proxy = LaunchField(state, "Proxy") as Dictionary<string, object>;
            object port = LaunchField(proxy, "Port");
            if (!Object.Equals(LaunchField(state, "ProxyListenerVerified"), true) ||
                !Object.Equals(LaunchField(proxy, "ConfigDrift"), false) || !(port is int) || (int)port < 1024 || (int)port > 65535)
                throw new LaunchDenied("The dedicated proxy is not ready or its configuration changed. Reapply and verify it.",
                    "专用代理尚未就绪或配置已变更，请重新应用并验证。");

            DateTime now = DateTime.UtcNow;
            if (!Object.Equals(LaunchField(state, "LaunchPathVerified"), true) ||
                !Object.Equals(LaunchField(state, "ProxyPathVerified"), true) ||
                !FreshMatch(state, "FirstHopCheck", now) || !FreshMatch(state, "EgressCheck", now))
                throw new LaunchDenied("Verify the dedicated proxy in the tray and retry within 60 seconds. The first hop and expected exit IP must both match.",
                    "请在托盘验证专用代理，确认首跳和预期出口 IP 均匹配，并在 60 秒内重试。");
            return (int)port;
        }

        /// <summary>
        /// Idempotent and usable when the service is broken: removes only product-owned persistent and prototype
        /// objects, then records the policy as disabled so a restarted service does not reinstall them.
        /// </summary>
        private static int EmergencyRemove()
        {
            if (!IsElevated()) { Console.Error.WriteLine("ERROR: run from an elevated administrator prompt."); return 1; }
            int exit = 0;
            // A running service would re-install its in-memory plan on its next self-heal, so stop it first.
            // Its persistent rules stay until the removal below; a session host must be stopped by closing its tray.
            try
            {
                using (var sc = new ServiceController(AppGuardConstants.ServiceName))
                {
                    if (sc.Status != ServiceControllerStatus.Stopped)
                    {
                        if (sc.Status != ServiceControllerStatus.StopPending) sc.Stop();
                        sc.WaitForStatus(ServiceControllerStatus.Stopped, TimeSpan.FromSeconds(30));
                        Console.WriteLine("service: stopped (start it again with: sc start " + AppGuardConstants.ServiceName + ")");
                    }
                }
            }
            catch (InvalidOperationException ex)
            {
                var error = ex.InnerException as System.ComponentModel.Win32Exception;
                if (error == null || error.NativeErrorCode != 1060)
                {
                    Console.Error.WriteLine("service: could not confirm stop (" + ex.Message + "); rules retained");
                    return 1;
                }
                Console.WriteLine("service: not installed");
            }
            catch (System.ServiceProcess.TimeoutException)
            {
                Console.Error.WriteLine("service: did not stop within 30 s; rules retained");
                return 1;
            }
            try
            {
                var store = new FilePolicyStore(PolicyPath);
                string json = store.Load();
                if (json != null)
                {
                    AppPolicy p;
                    try { p = PolicyJson.Parse(json).Policy; }
                    catch (PolicyException) { p = AppPolicy.CreateDisabledDefault(); }
                    p.Enabled = false;
                    store.Save(PolicyJson.Serialize(p));
                    Console.WriteLine("policy: marked disabled");
                }
            }
            catch (Exception ex)
            {
                Console.Error.WriteLine("policy: could not mark disabled; rules retained: " + ex.Message);
                return 1;
            }
            if (!TryEmergencyCleanup("DNS route", () => SystemDnsPolicy.SetLoopbackRoute(false))) exit = 1;
            bool rulesRemoved = TryEmergencyCleanup("WFP rules", delegate {
                foreach (string line in WfpRuleExecutor.EmergencyRemove()) Console.WriteLine(line);
                if (WfpRuleExecutor.AnyProductObjectsPresent()) throw new InvalidOperationException("Product WFP objects remain.");
            });
            if (!rulesRemoved) exit = 1;
            // If rules remain, removing their package identity tags could create a direct path.
            if (rulesRemoved && !TryEmergencyCleanup("package tags", () => PackageTagPolicy.CleanupAll(false))) exit = 1;
            Console.WriteLine(exit == 0 ? "EMERGENCY_REMOVE_OK" : "EMERGENCY_REMOVE_INCOMPLETE");
            return exit;
        }

        private static bool TryEmergencyCleanup(string step, Action cleanup)
        {
            try { cleanup(); return true; }
            catch (Exception ex)
            {
                Console.Error.WriteLine(step + ": " + ex.Message + " (safe to retry)");
                return false;
            }
        }

        private static int UninstallCheck()
        {
            if (ClashKillSwitch.ResidentHasObjects())
            {
                Console.WriteLine("RESIDENT_PRESENT");
                return 3;
            }
            if (ClashKillSwitch.ModeInterlockHasObjects() || ClashKillSwitch.RuleBoundaryHasObjects())
            {
                Console.WriteLine("MODE_INTERLOCK_PRESENT");
                return 3;
            }
            bool present = WfpRuleExecutor.AnyProductObjectsPresent();
            if (!present)
            {
                try
                {
                    PackageTagPolicy.CleanupAll(true);
                    SystemDnsPolicy.RequireNoOwnedRoute();
                    ClashKillSwitch.PruneInactiveRuleBoundary();
                    ClashKillSwitch.PruneResidentSublayer();
                }
                catch (Exception ex)
                {
                    Console.Error.WriteLine("Application protection cleanup could not be verified: " + ex.Message);
                    return 3;
                }
            }
            Console.WriteLine(present ? "APP_RULES_PRESENT" : "APP_RULES_ABSENT");
            return present ? 3 : 0;
        }

        private static int RunSession(string[] args)
        {
            if (!IsElevated()) { Console.Error.WriteLine("ERROR: the session host must run elevated."); return 1; }
            int parentIndex = Array.IndexOf(args, "--parent");
            int parentPid;
            if (parentIndex < 0 || parentIndex + 1 >= args.Length || !int.TryParse(args[parentIndex + 1], NumberStyles.None, CultureInfo.InvariantCulture, out parentPid))
                return Usage();
            Process parent;
            try { parent = Process.GetProcessById(parentPid); }
            catch (ArgumentException) { Console.Error.WriteLine("ERROR: parent process is not running."); return 1; }

            using (var singleton = new Mutex(false, @"Global\MihomoAppGuardSessionHost"))
            {
                bool owned;
                try { owned = singleton.WaitOne(0); }
                catch (AbandonedMutexException) { owned = true; }
                if (!owned) { Console.Error.WriteLine("ERROR: a session host is already running."); return 1; }
                try
                {
                    FilePolicyStore.EnsureProtectedDirectory(FilePolicyStore.DefaultDirectory);
                    HostParts parts = CreateHost(Hosting.Session);
                    using (parts.Executor)
                    using (parts.Engine)
                    using (var server = new PipeServer(SessionPipeName, parts.Engine, new ElevatedAdminAuthorizer(), AppGuardConstants.RequestTimeoutMs))
                    {
                        parts.Engine.Start(true);
                        server.Start();
                        Console.WriteLine("SESSION_HOST_READY");
                        // Rules end with this process: when the tray exits, the dynamic WFP session closes.
                        parent.WaitForExit();
                    }
                }
                finally
                {
                    try { PackageTagPolicy.CleanupUnused(); }
                    finally { singleton.ReleaseMutex(); }
                }
            }
            return 0;
        }
    }

}
