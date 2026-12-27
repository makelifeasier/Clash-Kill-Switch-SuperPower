using System;
using System.Collections.Generic;
using System.IO;
using System.Diagnostics;
using System.Text;
using System.Linq;
using System.Net;
using System.Runtime.InteropServices;
using System.Threading;

namespace MihomoAppGuard
{
    // Exercise the native filter encoder and strict readback without opening WFP.
    public sealed partial class WfpRuleExecutor
    {
        internal static void TestProductCandidates()
        {
            var allocations = new List<IntPtr>();
            IntPtr item = Marshal.AllocHGlobal(Marshal.SizeOf(typeof(Filter)));
            try
            {
                Action<Guid, Guid, Guid, bool, Ownership> check = (key, layer, provider, candidate, owner) =>
                {
                    var f = new Filter { Key = key, Sublayer = layer, Flags = FilterFlagDisabled,
                        ProviderKey = provider == Guid.Empty ? IntPtr.Zero : AllocGuid(provider, allocations) };
                    Marshal.StructureToPtr(f, item, false);
                    if (PossibleProductFilter(item) != candidate || Classify(key, layer, provider) != owner)
                        throw new Exception("Unexpected filter candidate or ownership: " + key + "/" + layer + "/" + provider);
                };
                Guid none = Guid.Empty;
                foreach (Guid key in ProductKeys.AllPossibleFilterKeys(Hosting.Persistent))
                    check(key, none, none, true, Ownership.Persistent);
                foreach (Guid key in ProductKeys.AllPossibleFilterKeys(Hosting.Session))
                    check(key, none, none, true, Ownership.Session);
                check(none, ProductKeys.SessionSublayer, none, true, Ownership.Session);
                check(none, ProductKeys.PersistentSublayer, none, true, Ownership.Persistent);
                check(none, ProductKeys.PrototypeSublayer, none, true, Ownership.Prototype);
                check(none, none, ProductKeys.SessionProvider, true, Ownership.Session);
                check(none, none, ProductKeys.PersistentProvider, true, Ownership.Persistent);
                check(none, LegacyDesktopSublayer, ProductKeys.SessionProvider, true, Ownership.NotOwned);
                check(none, none, none, false, Ownership.NotOwned);
                byte[] collision = ProductKeys.AllPossibleFilterKeys(Hosting.Session).First().ToByteArray();
                collision[6] ^= 1;
                check(new Guid(collision), none, none, true, Ownership.NotOwned);
            }
            finally
            {
                Marshal.FreeHGlobal(item);
                foreach (IntPtr p in allocations) Marshal.FreeHGlobal(p);
            }
        }

        internal static void TestLegacyOwnership(RulePlan plan)
        {
            var ids = plan.Identities.Select(i => new byte[] { 1, 2, 3, 4 }).ToList();
            var native = new List<IntPtr>();
            try
            {
                var empty = new Filter { Sublayer = LegacyDesktopSublayer };
                if (IsLegacyDesktopRule(empty)) throw new Exception("empty sublayer cannot reserve a port");
                var f = plan.Filters.First(p => p.Layer == PlanLayer.ConnectV6 && p.Action == PlanAction.Block);
                Filter app = NativeFilter(plan, f, ids, IntPtr.Zero, new ByteBlob(), native, false);
                if (IsLegacyDesktopRule(app)) throw new Exception("ordinary product rule misidentified");
                app.Sublayer = LegacyDesktopSublayer;
                if (!IsLegacyDesktopRule(app)) throw new Exception("legacy application rule not recognized");
                if (Classify(app.Key, app.Sublayer, Guid.Empty) != Ownership.NotOwned)
                    throw new Exception("legacy sublayer must never be included in cleanup");
                app.Action.Type = ActionPermit;
                if (IsLegacyDesktopRule(app)) throw new Exception("unrelated permit reserved a port");
            }
            finally { foreach (IntPtr p in native) Marshal.FreeHGlobal(p); }
        }

        internal static void TestStrictReadback(RulePlan plan)
        {
            var ids = plan.Identities.Select(i => new byte[] { 1, 2, 3, 4 }).ToList();
            var native = new List<IntPtr>();
            try
            {
                IntPtr provider = AllocGuid(ProductKeys.PersistentProvider, native);
                foreach (PlanFilter f in plan.Filters.Concat(plan.LeasePermits))
                {
                    bool leased = plan.LeasePermits.Contains(f);
                    Filter filter = NativeFilter(plan, f, ids, provider, new ByteBlob(), native, leased);
                    if (!StrictFilterMatches(filter, f, leased)) throw new Exception("valid filter rejected " + f.Name);
                    if (StrictFilterMatches(filter, f, !leased)) throw new Exception("lifetime not checked " + f.Name);
                    Filter corrupt = filter;
                    corrupt.Action.Type = f.Action == PlanAction.Block ? ActionPermit : ActionBlock;
                    if (StrictFilterMatches(corrupt, f, leased)) throw new Exception("wrong action accepted");
                    corrupt = filter;
                    corrupt.Flags |= FilterFlagDisabled;
                    if (StrictFilterMatches(corrupt, f, leased)) throw new Exception("disabled filter accepted");
                    PlanCondition port = f.Conditions.Find(c => c.Field == PlanField.RemotePort);
                    if (port != null)
                    {
                        port.Number++;
                        if (StrictFilterMatches(filter, f, leased)) throw new Exception("wrong endpoint accepted");
                        port.Number--;
                    }
                }
            }
            finally { foreach (IntPtr p in native) Marshal.FreeHGlobal(p); }
        }
    }
}

namespace MihomoAppGuard.Tests
{
    internal static partial class TestProgram
    {
        // No child process, socket, WFP session or host configuration is touched.
        // The real classifier and engine see synthetic supervisor and tuple data.
        private sealed class TestSupervisor : ProxySupervisor
        {
            internal int CurrentPid, Stops;
            internal bool FailStop, IgnoreStop;
            internal TestSupervisor(FakeSockets sockets) : base(sockets, tempRoot) { }
            public override int Pid { get { return CurrentPid; } }
            public override void Configure(ProtectedProxySettings next)
            {
                if (next == null && FailStop) throw new IOException("simulated stop failure");
                if (next == null && IgnoreStop) return;
                if (next == null) { if (CurrentPid > 0) Stops++; CurrentPid = 0; }
                else { CurrentPid = 42; RestartCount++; }
            }
        }

        private sealed class TestObserver : EgressObserver
        {
            internal EgressVerdict Verdict = EgressVerdict.Match;
            internal int ExpectedIndex;
            internal Action BeforeTunnel, During;
            internal TestObserver() : base(0, null, 0, null) { }
            public override EgressResult Check(IList<string> ips, Func<IPEndPoint, bool> peer, Action tunnel)
            {
                if (!peer(new IPEndPoint(IPAddress.Loopback, 30001)))
                    return new EgressResult { Verdict = EgressVerdict.ProxyUnavailable, Detail = "peer rejected" };
                if (BeforeTunnel != null) BeforeTunnel();
                tunnel();
                if (During != null) During();
                return new EgressResult { Verdict = Verdict, Detail = "fixture", ExpectedIndex = ExpectedIndex };
            }
        }

        private static AppPolicy StrictPolicy()
        {
            AppPolicy result = Policy(AppA);
            result.Verification.StrictExit = true;
            result.Verification.CrossCheckUrl = "https://business.example/ip";
            result.Verification.BusinessHost = "business.example";
            return result;
        }

        private sealed class StrictFixture : IDisposable
        {
            internal DateTime Now = DateTime.UtcNow;
            internal ProtectionOwnership.DesktopPorts Ports;
            internal bool LegacyRelay;
            internal readonly TestObserver Observer = new TestObserver();
            internal readonly FakeSockets Sockets = new FakeSockets();
            internal readonly TestSupervisor Proxy;
            internal readonly FakeExecutor Rules = new FakeExecutor(Hosting.Persistent);
            internal readonly MemoryStore Store = new MemoryStore();
            internal readonly EngineOptions Options;
            internal AppGuardEngine Guard;
            internal StrictFixture()
            {
                Proxy = new TestSupervisor(Sockets);
                Sockets.Images[42] = ProxyExe;
                Sockets.Rows.Add(new SocketRow { Protocol = SocketProtocol.Tcp, Pid = 42, LocalAddress = IPAddress.Loopback,
                    LocalPort = 17890, State = SocketRow.StateListen });
                Sockets.Rows.Add(new SocketRow { Protocol = SocketProtocol.Tcp, Pid = 42, LocalAddress = IPAddress.Loopback,
                    LocalPort = 17890, State = SocketRow.StateEstablished, RemoteAddress = IPAddress.Loopback, RemotePort = 30001 });
                Sockets.Rows.Add(new SocketRow { Protocol = SocketProtocol.Tcp, Pid = 42, LocalAddress = IPAddress.Parse("192.0.2.30"),
                    LocalPort = 30002, State = SocketRow.StateEstablished, RemoteAddress = IPAddress.Parse("203.0.113.10"), RemotePort = 443 });
                Options = new EngineOptions {
                    InstallRoot = Install, PathFacts = Facts(), UntrustedWriter = path => null, UntrustedExecutor = path => null,
                    ObserverFactory = (port, timeout, url) => url.Host == "business.example"
                        ? new TestObserver { ExpectedIndex = Observer.ExpectedIndex } : Observer, DesktopPorts = () => Ports,
                    LegacyRelayRules = () => LegacyRelay, UtcNow = () => Now
                };
                Guard = new AppGuardEngine(Hosting.Persistent, Rules, Store, Sockets, Proxy, Options);
            }
            internal void Restart()
            {
                Guard.Dispose();
                True(!Rules.LeaseActive, "dispose dropped temporary permits");
                Guard = new AppGuardEngine(Hosting.Persistent, Rules, Store, Sockets, new TestSupervisor(Sockets), Options);
                Guard.Start(false);
            }
            internal void AssertState(string expected, bool granted)
            {
                var state = Guard.BuildStatus();
                Equal(expected, (string)state["StrictState"], "state, reason=" + state["StrictReason"] + " err=" + state["LastError"]);
                Equal(granted, Rules.LeaseActive, "actual simulated filters");
                if (expected != "Ready") True(!(bool)state["LaunchPathVerified"], "no stale launch approval");
                if (expected == "Isolated") True((bool)state["StrictIsolated"], "complete persistent block");
            }
            internal void Open()
            {
                Observer.Verdict = EgressVerdict.Match;
                Guard.RunEgressCheck();
                AssertState("Checking", false);
                Guard.RunEgressCheck();
                AssertState("Ready", true);
                True((bool)Guard.BuildStatus()["LaunchPathVerified"], "paired live tunnel approved");
            }
            public void Dispose() { Guard.Dispose(); }
        }

        private static void StrictPolicyAndScope()
        {
            AppPolicy p = StrictPolicy();
            string json = PolicyJson.Serialize(p);
            True(!PolicyJson.Serialize(Policy(AppA)).Contains("StrictExit"), "unchanged ordinary fingerprint");
            True(PolicyJson.Parse(json).Policy.Verification.StrictExit, "strict opt-in persists");
            Throws<PolicyException>(() => PolicyJson.Parse(json.Replace("\"StrictExit\":true", "\"StrictExit\":\"true\"")), "typed flag");
            foreach (Action<AppPolicy> bad in new Action<AppPolicy>[] {
                x => x.ServiceHosting = false, x => x.Verification.ObserverUrl = null,
                x => x.Verification.ObserverUrl = "http://example.test/ip", x => x.Verification.ExpectedExitIps.Clear(),
                x => x.ProtectedProxy.FirstHops.RemoveAt(0)
            })
            {
                var badPolicy = StrictPolicy();
                bad(badPolicy);
                Throws<PolicyException>(() => PolicyValidator.Validate(badPolicy, Facts()), "unsafe strict policy");
            }
            Throws<PolicyException>(() => RulePlanner.Build(p, Hosting.Session), "no session strict plan");
            p.ProtectSystemDns = true;
            p.Applications.Add(new SelectedIdentity { PackageFamily = ProtectionOwnership.SupportedLaunchFamily });
            var plan = RulePlanner.Build(p, Hosting.Persistent, true);
            RulePlanner.AssertInvariants(plan);
            Equal(10, plan.LeasePermits.Count, "Win32 + SID + package tags + DNS permissions");
            True(plan.LeasePermits.Any(f => f.Conditions.Any(c => c.Field == PlanField.DnsClient)), "DNS is dynamic");
            foreach (PlanFilter f in plan.Filters.Where(f => f.Action == PlanAction.Permit))
                True(f.Conditions.Any(c => c.IdentitySlot == 2), "only independent protected proxy can connect while isolated");
            Equal(SimVerdict.Block, Sim(plan, PlanLayer.ConnectV4, 0, "127.0.0.1", 17890, 6, true, 0), "isolated");
            Equal(SimVerdict.Permit, Sim(plan, PlanLayer.ConnectV4, 2, "203.0.113.10", 443, 6, false, 0), "checker may reverify");
            plan.Filters.AddRange(plan.LeasePermits);
            plan.LeasePermits.Clear();
            Equal(SimVerdict.Permit, Sim(plan, PlanLayer.ConnectV4, 0, "127.0.0.1", 17890, 6, true, 0), "leased proxy");
            Equal(SimVerdict.Block, Sim(plan, PlanLayer.ConnectV4, 0, "198.51.100.1", 443, 6, false, 0), "leased TCP direct blocked");
            Equal(SimVerdict.Block, Sim(plan, PlanLayer.ConnectV6, 0, "2001:db8::1", 443, 17, false, 0), "leased UDP/QUIC direct blocked");
        }

        private static void StrictNativeReadback()
        {
            WfpRuleExecutor.TestStrictReadback(RulePlanner.Build(StrictPolicy(), Hosting.Persistent));
        }

        private static void StrictDns()
        {
            using (var f = new StrictFixture())
            {
                var policy = StrictPolicy();
                policy.ProtectSystemDns = true;
                f.Options.InstallRoot = null;
                f.Options.ConfigureSystemDns = enabled => { };
                f.Options.VerifySystemDns = () => { };
                f.Guard.Apply(policy);
                foreach (SocketProtocol protocol in new[] { SocketProtocol.Tcp, SocketProtocol.Udp })
                    f.Sockets.Rows.Add(new SocketRow { Pid = 42, Protocol = protocol, State = SocketRow.StateListen,
                        LocalAddress = IPAddress.Loopback, LocalPort = 53 });
                f.AssertState("Isolated", false);
                True(((string)f.Guard.BuildStatus()["Dns"]).StartsWith("SYSTEM_DNS_CLOSED:"), "no DNS while isolated");
                f.Open();
                True(((string)f.Guard.BuildStatus()["Dns"]).StartsWith("SYSTEM_DNS_RESTRICTED:"), "verified route");
                f.Options.VerifySystemDns = () => { throw new IOException("route removed"); };
                f.Guard.RunEgressCheck();
                f.AssertState("Isolated", false);
                True(!(bool)f.Guard.BuildStatus()["SystemDnsRouteVerified"], "stale DNS route invalidated");
                f.Options.VerifySystemDns = () => { };
                f.Guard.SelfHeal();
                f.Open();
                f.Sockets.Rows.RemoveAt(f.Sockets.Rows.Count - 1);
                f.Guard.StrictTick();
                f.AssertState("Isolated", false);
            }
        }

        private static void OptionalExit()
        {
            using (var f = new StrictFixture())
            {
                int calls = 0;
                f.Options.ObserverFactory = (port, timeout, url) => { calls++; return f.Observer; };
                AppPolicy p = Policy(AppA);
                string original = PolicyJson.Serialize(p);
                True(!original.Contains("PeriodicExit"), "unchanged legacy fingerprint");
                f.Guard.Apply(PolicyJson.Parse(original).Policy);
                f.Now = f.Now.AddHours(1);
                f.Guard.RunScheduledEgressCheck();
                f.Guard.StrictTick();
                Equal(0, calls, "saved observer alone does not schedule probes");
                True(!(bool)f.Guard.BuildStatus()["PeriodicExit"], "off by default");
                f.Guard.RunEgressCheck();
                Equal(1, calls, "manual probe still works");
                p.Verification.PeriodicExit = true;
                p.Verification.IntervalSeconds = 90;
                string json = PolicyJson.Serialize(p);
                Throws<PolicyException>(() => PolicyJson.Parse(json.Replace("\"PeriodicExit\":true", "\"PeriodicExit\":1")), "boolean opt-in only");
                f.Guard.Apply(PolicyJson.Parse(json).Policy);
                f.Observer.Verdict = EgressVerdict.Mismatch;
                f.Now = f.Now.AddSeconds(20);
                f.Guard.RunScheduledEgressCheck();
                Equal(2, calls, "opt-in schedules probe");
                True((bool)f.Guard.BuildStatus()["RulesActive"] && f.Proxy.Stops == 0, "advisory mismatch keeps protection");
                f.Now = f.Now.AddSeconds(89);
                f.Guard.RunScheduledEgressCheck();
                Equal(2, calls, "honor configured interval");
                f.Now = f.Now.AddSeconds(1);
                f.Guard.RunScheduledEgressCheck();
                Equal(3, calls, "next check");
                f.Guard.Apply(StrictPolicy());
                f.Now = f.Now.AddHours(1);
                f.Guard.RunScheduledEgressCheck();
                Equal(3, calls, "strict uses its own timer");
                True((bool)f.Guard.BuildStatus()["PeriodicExit"], "strict always monitored");
            }
        }

        private static void StrictObserverAmbiguity()
        {
            foreach (string body in new[] {
                "{\"ip\":\"198.51.100.7\",\"ip\":\"203.0.113.12\"}",
                "{\"ip\":\"198.51.100.7\",\"Origin\":\"203.0.113.12\"}",
                "{\"ip\":\"198.51.100.7\",\"\\u0069p\":\"203.0.113.12\"}",
                "{\"ip\":\"198.51.100.7\",not-json}",
                "{\"ip\":\"198.51.100.7\",}",
                "fl=1\nip=198.51.100.7\nip=\n", "<html>\nip=198.51.100.7\n</html>",
                "198.51.100.007", "3325256711", "0xc6336407", "198.51.100.7\0", "[2001:db8::1]"
            }) True(EgressObserver.ParseObservedAddress(body) == null, "invalid or ambiguous observer body accepted");
            foreach (string body in new[] {
                "{\"ip\":\"198.51.100.7\",\"country\":\"ZZ\",\"count\":3,\"active\":true}",
                "{\"origin\":\"198.51.100.7\"}", "fl=1\r\nip=198.51.100.7\r\nts=1\r\n", "198.51.100.7\n"
            }) Equal("198.51.100.7", EgressObserver.ParseObservedAddress(body).ToString(), "supported observer body");
            Equal("2001:db8::1", EgressObserver.ParseObservedAddress("2001:db8::1").ToString(), "bare IPv6");
        }

        private static void StrictHttpOutcomes()
        {
            var expected = new List<string> { "198.51.100.7" };
            using (var fx = new FixtureProxy())
            {
                foreach (string status in new[] { "429 Too Many Requests", "503 Unavailable", "200-invalid", "200.1", "200\tOK" })
                {
                    fx.ObserverReply = "HTTP/1.1 " + status + "\r\n\r\n198.51.100.7";
                    Equal(EgressVerdict.HttpError, Observe(fx, expected, 3000).Verdict, "invalid status or rate limit");
                }
                fx.ObserverReply = "HTTP/1.1 200 OK\r\n\r\n{\"ip\":\"198.51.100.7\",\"ip\":\"203.0.113.12\"}";
                Equal(EgressVerdict.Malformed, Observe(fx, expected, 3000).Verdict, "multiple addresses");
                fx.ObserverReply = "HTTP/1.1 200 OK\r\n\r\n198.51.100.7";
                fx.ConnectReply = "HTTP/1.1 200-invalid 200 response\r\n\r\n";
                Equal(EgressVerdict.ProxyRefused, Observe(fx, expected, 3000).Verdict, "malformed CONNECT status");
            }
        }

        private static void StrictFreshPair()
        {
            using (var f = new StrictFixture())
            {
                var policy = StrictPolicy();
                policy.Verification.ExpectedExitIps.Add("203.0.113.12");
                f.Guard.Apply(policy);
                f.Guard.RunEgressCheck();
                f.Observer.ExpectedIndex = 1;
                f.Guard.RunEgressCheck();
                f.AssertState("Checking", false);
                Equal(1, (int)f.Guard.BuildStatus()["StrictSuccesses"], "new exit starts its own pair");
                f.Guard.RunEgressCheck();
                f.AssertState("Ready", true);
                f.Observer.ExpectedIndex = -1;
                f.Guard.RunEgressCheck();
                f.AssertState("Isolated", false);
                var trace = (Dictionary<string, object>)f.Guard.BuildStatus()["StrictTiming"];
                long previous = 0;
                foreach (string item in new [] { "Match1", "Match2", "Granted", "Detected", "RevokeStart", "Revoked", "Stopped" })
                {
                    long tick = (long)trace[item];
                    True(tick > 0 && tick >= previous, "ordered strict timing " + item);
                    previous = tick;
                }
                f.Observer.ExpectedIndex = 0;
                foreach (EgressVerdict failure in new[] { EgressVerdict.Timeout, EgressVerdict.HttpError,
                    EgressVerdict.Malformed, EgressVerdict.Mismatch, EgressVerdict.TlsFailure, EgressVerdict.Error })
                {
                    f.Guard.RunEgressCheck();
                    f.AssertState("Checking", false);
                    f.Observer.Verdict = failure;
                    f.Guard.RunEgressCheck();
                    f.AssertState("Isolated", false);
                    Equal(0, (int)f.Guard.BuildStatus()["StrictSuccesses"], "ineligible result erases recovery");
                    f.Observer.Verdict = EgressVerdict.Match;
                }
                f.Open();
                f.Observer.Verdict = EgressVerdict.HttpError;
                f.Guard.RunEgressCheck();
                f.AssertState("Isolated", false);
                f.Open();
                f.Observer.Verdict = EgressVerdict.Malformed;
                f.Guard.RunEgressCheck();
                f.AssertState("Isolated", false);
            }
        }

        private static void StrictLateReply()
        {
            using (var f = new StrictFixture())
            {
                f.Guard.Apply(StrictPolicy());
                f.Observer.During = () => f.Now = f.Now.AddSeconds(8);
                f.Guard.RunEgressCheck();
                f.AssertState("Isolated", false);
                f.Observer.During = () => f.Now = f.Now.AddSeconds(-1);
                f.Guard.RunEgressCheck();
                f.AssertState("Isolated", false);
                f.Observer.During = null;
                f.Guard.RunEgressCheck();
                f.AssertState("Checking", false);
                f.Now = f.Now.AddSeconds(-2);
                f.Guard.RunEgressCheck();
                f.AssertState("Isolated", false);
                f.Open();
                f.Observer.During = () => f.Now = f.Now.AddMilliseconds(3001);
                f.Guard.RunEgressCheck();
                f.AssertState("Isolated", false);
                f.Observer.During = null;
                f.Open();
            }
        }

        private static void StrictStopFailure()
        {
            using (var f = new StrictFixture())
            {
                f.Guard.Apply(StrictPolicy());
                f.Open();
                f.Proxy.FailStop = true;
                f.Observer.Verdict = EgressVerdict.Mismatch;
                f.Guard.RunEgressCheck();
                f.AssertState("IsolationFailed", false);
                True(!(bool)f.Guard.BuildStatus()["StrictIsolated"], "old proxy stop not confirmed");
                f.Observer.Verdict = EgressVerdict.Match;
                f.Guard.RunEgressCheck();
                f.Guard.RunEgressCheck();
                f.AssertState("IsolationFailed", false);
                f.Proxy.FailStop = false;
                f.Proxy.IgnoreStop = true;
                f.Guard.StrictTick();
                f.AssertState("IsolationFailed", false);
                f.Proxy.IgnoreStop = false;
                f.Guard.StrictTick();
                f.AssertState("Isolated", false);
                f.Open();
            }
        }

        private static void StrictPermitReadback()
        {
            foreach (bool stale in new[] { true, false })
            using (var f = new StrictFixture())
            {
                f.Guard.Apply(StrictPolicy());
                f.Open();
                f.Rules.LeaveOnePermit = stale;
                f.Rules.FailPermitRead = !stale;
                f.Observer.Verdict = EgressVerdict.Mismatch;
                f.Guard.RunEgressCheck();
                Equal(0, f.Proxy.Pid, "no new proxy before exact lease-key readback");
                f.AssertState("IsolationFailed", false);
                var pending = (Dictionary<string, object>)f.Guard.BuildStatus()["StrictTiming"];
                Equal("PermitReadbackFailed", (string)f.Guard.BuildStatus()["StrictReason"], "reason survives inspection");
                Equal(0L, (long)pending["IsolationConfirmed"], "failed readback left no confirmation");
                True((long)pending["Stopped"] > 0 && f.Rules.PermitReads > 0, "readback cannot prevent stopping");
                int replaces = f.Rules.ReplaceCount;
                Throws<PolicyException>(() => f.Guard.Disable(), "cannot disable on an uncertain readback");
                Throws<PolicyException>(() => f.Guard.Apply(StrictPolicy()), "cannot replace an uncertain lease");
                Equal(replaces, f.Rules.ReplaceCount, "no policy mutation on uncertainty");
                Equal(0, f.Proxy.Pid, "retry remains closed");
                f.Rules.LeaveOnePermit = f.Rules.FailPermitRead = false;
                f.Guard.StrictTick();
                f.AssertState("Isolated", false);
                var retry = (Dictionary<string, object>)f.Guard.BuildStatus()["StrictTiming"];
                True((long)retry["IsolationConfirmed"] >= (long)pending["Stopped"], "readback after stop");
                Equal(pending["Detected"], retry["Detected"], "preserved original detection");
                f.Open();
            }
        }

        private static void StrictMutationOnRevokeFailure()
        {
            using (var f = new StrictFixture())
            {
                f.Guard.Apply(StrictPolicy());
                f.Open();
                int original = f.Rules.ReplaceCount;
                try
                {
                    f.Rules.FailRevoke = true;
                    Throws<PolicyException>(() => f.Guard.Apply(StrictPolicy()), "reapply must confirm revocation");
                    Equal(original, f.Rules.ReplaceCount, "failed revocation retains base filters");
                    f.AssertState("IsolationFailed", true);
                    Throws<PolicyException>(() => f.Guard.Disable(), "disable interrupted on uncertain revocation");
                    f.AssertState("IsolationFailed", true);
                    Equal(0, f.Proxy.Pid, "no restart with uncertain lease removal");
                }
                finally { f.Rules.FailRevoke = false; }
                f.Guard.Apply(StrictPolicy());
                f.Open();
                try
                {
                    f.Proxy.FailStop = true;
                    Throws<PolicyException>(() => f.Guard.Disable(), "disable interrupted on uncertain stop");
                    f.AssertState("IsolationFailed", false);
                }
                finally { f.Proxy.FailStop = false; }
                f.Guard.Disable();
                f.AssertState("Off", false);
            }
        }

        private static void StrictBlockedObserver()
        {
            using (var f = new StrictFixture())
            {
                f.Guard.Apply(StrictPolicy());
                f.Open();
                int calls = 0;
                bool openBefore = false, closedAtDeadline = false;
                f.Observer.During = delegate {
                    calls++;
                    f.Now = f.Now.AddMilliseconds(2999);
                    f.Guard.StrictTick();
                    openBefore = f.Rules.LeaseActive && (string)f.Guard.BuildStatus()["StrictState"] == "Checking";
                    f.Now = f.Now.AddMilliseconds(1);
                    f.Guard.StrictTick();
                    var blocked = f.Guard.BuildStatus();
                    closedAtDeadline = !f.Rules.LeaseActive && (bool)blocked["StrictIsolated"] &&
                        (string)blocked["StrictState"] == "Isolated" && (string)blocked["StrictReason"] == "Timeout";
                    f.Guard.RunEgressCheck();
                };
                f.Guard.RunEgressCheck();
                True(openBefore && closedAtDeadline, "watchdog deadline while observer is still blocked");
                Equal(1, calls, "no competing probe");
                f.AssertState("Isolated", false);
                Equal(1, f.Proxy.Stops, "old streams closed before late match");
                Equal("Timeout", (string)((Dictionary<string, object>)f.Guard.BuildStatus()["EgressCheck"])["Verdict"],
                    "late match cannot overwrite timeout");
                var trace = (Dictionary<string, object>)f.Guard.BuildStatus()["StrictTiming"];
                True((long)trace["ProbeStart"] > 0 && (long)trace["ProbeReturn"] == 0, "no reply recorded before isolation");
                f.Observer.During = null;
                f.Open();
            }
        }

        private static void StrictStatusAcrossProbeCompletion()
        {
            using (var f = new StrictFixture())
            using (var inFlight = new ManualResetEvent(false))
            using (var resume = new ManualResetEvent(false))
            {
                f.Guard.Apply(StrictPolicy());
                f.Open();
                f.Observer.During = delegate { inFlight.Set(); resume.WaitOne(5000); };
                var probe = new Thread(new ThreadStart(f.Guard.RunEgressCheck));
                bool completedDuringRead = false;
                Thread reader = Thread.CurrentThread;
                probe.Start();
                try
                {
                    True(inFlight.WaitOne(3000), "verification started");
                    // Finish the check between the paired proof read and the strict status read.
                    f.Options.DesktopPorts = delegate {
                        if (Thread.CurrentThread == reader)
                        {
                            resume.Set();
                            completedDuringRead = probe.Join(3000);
                        }
                        return f.Ports;
                    };
                    var status = f.Guard.BuildStatus();
                    True(completedDuringRead, "probe completed during status assembly");
                    Equal("Pending", (string)status["StrictState"], "mixed snapshot must not report readiness");
                    Equal("VerificationRequired", (string)status["StrictReason"], "missing proof must not be labelled verified");
                    True(!(bool)status["LaunchPathVerified"] && !(bool)status["ProxyPathVerified"],
                        "mixed snapshot gives no launch or path proof");
                    True(f.Rules.LeaseActive && !(bool)status["StrictIsolated"], "status read must not change the lease");
                }
                finally
                {
                    resume.Set();
                    probe.Join(5000);
                    f.Options.DesktopPorts = () => f.Ports;
                    f.Observer.During = null;
                }
                var fresh = f.Guard.BuildStatus();
                True((string)fresh["StrictState"] == "Ready" && (bool)fresh["LaunchPathVerified"],
                    "fresh status read reflects the matching probe");
            }
        }

        private static void StrictScheduledProbe()
        {
            using (var f = new StrictFixture())
            {
                f.Guard.Apply(StrictPolicy());
                int calls = 0;
                f.Observer.During = delegate { calls++; f.Guard.StrictTick(); };
                f.Guard.StrictTick();
                f.Guard.StrictTick();
                Equal(1, calls, "scheduled requests do not overlap or run early");
                f.AssertState("Checking", false);
                f.Guard.RunEgressCheck();
                f.AssertState("Ready", true);
                f.Observer.Verdict = EgressVerdict.Mismatch;
                f.Guard.RunEgressCheck();
                f.AssertState("Isolated", false);
                var trace = (Dictionary<string, object>)f.Guard.BuildStatus()["StrictTiming"];
                long previous = 0;
                string[] sequence = { "PriorMatchStart", "ProbeStart", "ProbeReturn", "Detected", "RevokeStart", "Revoked", "Stopped" };
                foreach (string key in sequence)
                {
                    long tick = (long)trace[key];
                    True(tick > 0 && tick >= previous, "ordered probe and isolation " + key);
                    previous = tick;
                }
                f.Open();
                var restored = (Dictionary<string, object>)f.Guard.BuildStatus()["StrictTiming"];
                foreach (string key in sequence) Equal(trace[key], restored[key], "recovery preserves " + key);
            }
        }

        private static void StrictDeadlineDuringRecovery()
        {
            using (var f = new StrictFixture())
            {
                f.Options.EgressTimeoutMs = 500;
                f.Guard.Apply(StrictPolicy());
                f.Guard.RunEgressCheck();
                f.AssertState("Checking", false);
                f.Observer.During = delegate { f.Now = f.Now.AddMilliseconds(500); f.Guard.StrictTick(); };
                f.Guard.RunEgressCheck();
                f.AssertState("Isolated", false);
                Equal(0, (int)f.Guard.BuildStatus()["StrictSuccesses"], "late second match discarded");
                f.Observer.During = null;
                f.Open();
                f.Rules.FailRevoke = true;
                f.Observer.During = delegate { f.Now = f.Now.AddMilliseconds(500); f.Guard.StrictTick(); };
                f.Guard.RunEgressCheck();
                f.AssertState("IsolationFailed", true);
                Equal(0, f.Proxy.Pid, "no restart after unconfirmed timeout revocation");
                f.Rules.FailRevoke = false;
                f.Guard.StrictTick();
                f.AssertState("Isolated", false);
                f.Observer.During = null;
                f.Open();
            }
        }

        private static void StrictObserverScope()
        {
            using (var f = new StrictFixture())
            {
                f.Guard.Apply(StrictPolicy());
                f.Open();
                var status = f.Guard.BuildStatus();
                Equal("ObserverRequestOnly", (string)status["ExitVerificationScope"], "no claim about other destinations");
                True((bool)status["LaunchPathVerified"], "paired check remains a launch prerequisite");
            }
        }

        // The fixture models the proxy's accepted loopback endpoint in the
        // owner table. The CONNECT and the stalled read use a real TCP socket.
        private sealed class LoopbackObserver : EgressObserver
        {
            private readonly FakeSockets sockets;
            internal LoopbackObserver(int port, FakeSockets sockets, Uri url, int timeout)
                : base(port, url, timeout, (stream, host) => stream) { this.sockets = sockets; }
            internal LoopbackObserver(int port, FakeSockets sockets)
                : base(port, new Uri("https://observer.invalid/ip"), 5000, null) { this.sockets = sockets; }

            public override EgressResult Check(IList<string> ips, Func<IPEndPoint, bool> peer, Action tunnel)
            {
                return base.Check(ips, delegate(IPEndPoint ep) {
                    int original = sockets.Rows[1].RemotePort;
                    try
                    {
                        sockets.Rows[1].RemotePort = ep.Port;
                        return peer(ep);
                    }
                    finally { sockets.Rows[1].RemotePort = original; }
                }, tunnel);
            }
        }

        private static void DisableDuringConnect()
        {
            using (var f = new StrictFixture())
            using (var proxy = new FixtureProxy { Silent = true })
            {
                f.Guard.Apply(StrictPolicy());
                f.Open();
                f.Options.ObserverFactory = (port, timeout, url) => new LoopbackObserver(proxy.Port, f.Sockets);
                var worker = new Thread(new ThreadStart(f.Guard.RunEgressCheck)) { IsBackground = true };
                worker.Start();
                True(SpinWait.SpinUntil(() => proxy.LastConnectLine != null, 3000), "CONNECT reached loopback proxy");
                f.Guard.Disable();
                True(worker.Join(1000), "disable left a strict probe waiting for CONNECT");
                f.AssertState("Off", false);
                Equal(0, f.Proxy.Pid, "disabled proxy still running");
                Equal(0, f.Rules.InstalledKeys.Count, "old rules reappeared");

                f.Options.ObserverFactory = (port, timeout, url) => f.Observer;
                f.Guard.Apply(StrictPolicy());
                f.Open();
            }
        }

        private static void StrictTunnelContinuity()
        {
            foreach (var fault in new[] { "noHop", "restart", "drift", "late", "cancelled" })
            using (var f = new StrictFixture())
            {
                f.Guard.Apply(StrictPolicy());
                f.Open();
                bool sent = false;
                f.Observer.BeforeTunnel = delegate {
                    if (fault == "noHop") f.Sockets.Rows.RemoveAt(2);
                    if (fault == "restart") f.Proxy.RestartCount++;
                    if (fault == "drift") f.Proxy.ConfigDrift = true;
                    if (fault == "late" || fault == "cancelled") f.Now = f.Now.AddSeconds(3);
                    if (fault == "cancelled") f.Guard.StrictTick();
                };
                f.Observer.During = () => sent = true;
                f.Guard.RunEgressCheck();
                f.AssertState("Isolated", false);
                True(!sent, "unexpected GET after " + fault);
                Equal(1, f.Proxy.Stops, "single revocation for " + fault);
                string expected = fault == "noHop" ? "FirstHopUnverified" :
                    fault == "restart" ? "ProxyChanged" : fault == "drift" ? "ProxyConfigChanged" : "Timeout";
                Equal(expected, (string)f.Guard.BuildStatus()["StrictReason"], "tunnel " + fault);
            }
        }

        private static void StrictRejectedHeaders()
        {
            var observer = new EgressObserver(0, null, 1000, null);
            foreach (string status in new[] { "429 Too Many Requests", "503 Unavailable", "200-invalid" })
            foreach (string framing in new[] { "", "Content-Length: 4096\r\n", "Transfer-Encoding: chunked\r\n" })
            {
                string header = "HTTP/1.1 " + status + "\r\n" + framing + "\r\n";
                using (var stream = new ObserverStream(header, 2, true))
                    Equal(header, Encoding.ASCII.GetString(observer.ReadResponse(stream, Stopwatch.StartNew())),
                        "reject without waiting for an error body");
            }
        }

        private static void StrictCrossCheck()
        {
            AppPolicy policy = StrictPolicy();
            const string other = "https://second.example/egress";
            foreach (string invalid in new[] { "https://OBSERVER.example.:443/other", "http://second.example/ip", "" })
            {
                policy.Verification.CrossCheckUrl = invalid;
                Throws<PolicyException>(() => PolicyValidator.Validate(policy, Facts()), "second observer validation");
            }
            policy.Verification.CrossCheckUrl = other;
            Throws<PolicyException>(() => PolicyValidator.Validate(policy, Facts()), "different business target");
            policy.Verification.BusinessHost = "second.example";
            policy.Verification.StrictExit = false;
            Throws<PolicyException>(() => PolicyValidator.Validate(policy, Facts()), "no advisory second host");
            policy.Verification.StrictExit = true;
            policy.Verification.ExpectedExitIps.Add("198.51.100.8");
            Equal(other, PolicyJson.Parse(PolicyJson.Serialize(policy)).Policy.Verification.CrossCheckUrl, "second observer persists");
            // One loopback proxy routes by CONNECT host. Both IPs are allowed,
            // but the business tunnel must agree with the primary in each round.
            using (var f = new StrictFixture())
            using (var proxy = new FixtureProxy())
            {
                var split = StrictPolicy();
                split.Verification.ExpectedExitIps.Add("198.51.100.8");
                f.Options.ObserverFactory = (port, timeout, url) => new LoopbackObserver(proxy.Port, f.Sockets, url, timeout);
                f.Guard.Apply(split);
                f.Open();
                proxy.BusinessReply = "HTTP/1.1 200 OK\r\n\r\nip=198.51.100.8\n";
                f.Guard.RunEgressCheck();
                f.AssertState("Isolated", false);
                Equal("ExitMismatch", (string)f.Guard.BuildStatus()["StrictReason"], "split across CONNECT hosts");
                var events = (string[])f.Guard.BuildStatus()["StrictTransitions"];
                True(events.Length == 1 && events[0].EndsWith(" ExitMismatch"), "one redacted revocation trigger");
                proxy.BusinessReply = null;
                f.Open();
                Equal(events[0], ((string[])f.Guard.BuildStatus()["StrictTransitions"])[0], "reason survives recovery");
            }
            var single = StrictPolicy();
            single.Verification.BusinessHost = null;
            using (var f = new StrictFixture())
            {
                f.Guard.Apply(single);
                f.Guard.RunEgressCheck();
                f.Guard.RunEgressCheck();
                f.AssertState("Isolated", false);
            }
            single.Verification.CrossCheckUrl = null;
            using (var f = new StrictFixture())
            {
                f.Guard.Apply(PolicyJson.Parse(PolicyJson.Serialize(single)).Policy);
                f.Restart();
                f.Guard.StrictTick();
                f.Guard.RunEgressCheck();
                f.AssertState("Isolated", false);
                Equal("BusinessCheckRequired", (string)f.Guard.BuildStatus()["StrictReason"], "legacy policy stays fenced");
                f.Guard.Apply(policy);
                f.Open();
            }
            using (var f = new StrictFixture())
            {
                int first = 0, second = 0, budget = 0;
                var peer = new TestObserver();
                f.Options.ObserverFactory = delegate(int port, int timeout, Uri url) {
                    if (url.Host == "second.example") { second++; budget = timeout; return peer; }
                    first++;
                    return f.Observer;
                };
                f.Guard.Apply(policy);
                f.Open();
                Equal(2, first, "primary twice");
                Equal(2, second, "secondary twice");
                Equal(2, (int)f.Guard.BuildStatus()["StrictObserverCount"], "two configured");
                Throws<PolicyException>(() => f.Guard.Apply(single), "cannot silently downgrade");
                peer.ExpectedIndex = 1; // Both addresses allowed, routes disagree.
                f.Guard.RunEgressCheck();
                f.AssertState("Isolated", false);
                Equal("ExitMismatch", (string)f.Guard.BuildStatus()["StrictReason"], "split result");
                peer.ExpectedIndex = 0;
                f.Guard.RunEgressCheck();
                f.AssertState("Checking", false);
                peer.Verdict = EgressVerdict.HttpError;
                f.Guard.RunEgressCheck();
                f.AssertState("Isolated", false);
                peer.Verdict = EgressVerdict.Match;
                f.Open();
                int before = second;
                f.Observer.Verdict = EgressVerdict.Mismatch;
                f.Guard.RunEgressCheck();
                Equal(before, second, "no cross-check after first rejection");
                f.AssertState("Isolated", false);
                f.Observer.Verdict = EgressVerdict.Match;
                f.Observer.During = delegate { f.Now = f.Now.AddMilliseconds(2000); };
                peer.During = delegate { f.Now = f.Now.AddMilliseconds(1000); };
                f.Guard.RunEgressCheck();
                True(budget > 0 && budget <= 1000, "shared deadline");
                f.AssertState("Isolated", false);
                f.Observer.During = delegate { f.Now = f.Now.AddMilliseconds(3000); };
                before = second;
                f.Guard.RunEgressCheck();
                Equal(before, second, "late first response must not launch another request");
            }
        }

        private static void StrictLeaseDeadline()
        {
            using (var f = new StrictFixture())
            {
                f.Guard.Apply(StrictPolicy());
                f.Open();
                f.Now = f.Now.AddMilliseconds(2999);
                f.AssertState("Ready", true);
                f.Now = f.Now.AddMilliseconds(1);
                f.Guard.StrictTick();
                f.AssertState("Isolated", false);
                Equal("VerificationExpired", (string)f.Guard.BuildStatus()["StrictReason"], "no old six-second lease");
                f.Open();
                f.Now = f.Now.AddSeconds(1);
                f.Observer.During = delegate { f.Now = f.Now.AddSeconds(2); };
                f.Guard.RunEgressCheck();
                f.AssertState("Isolated", false);
            }
        }

        private static void StrictCleanupFallback()
        {
            using (var f = new StrictFixture())
            {
                f.Guard.Apply(StrictPolicy());
                f.Open();
                bool stopped = false;
                f.Rules.FailRevoke = true;
                f.Rules.CleanupAction = delegate {
                    stopped = f.Proxy.Pid == 0;
                    throw new IOException("second path unavailable");
                };
                f.Observer.Verdict = EgressVerdict.Mismatch;
                f.Guard.RunEgressCheck();
                True(stopped && f.Rules.CleanupCalls == 1, "stop before fallback");
                f.AssertState("IsolationFailed", true);
                f.Rules.CleanupAction = delegate {
                    foreach (var permit in f.Rules.Installed.LeasePermits) f.Rules.InstalledKeys.Remove(permit.Key);
                    f.Rules.LeaseActive = false;
                };
                f.Guard.StrictTick();
                f.AssertState("IsolationFailed", false);
                Equal(0, f.Proxy.Pid, "no restart on fallback alone");
                f.Rules.FailRevoke = false;
                f.Guard.StrictTick();
                f.AssertState("Isolated", false);
                f.Open();
            }
        }

        private static void StrictLifecycle()
        {
            Run("strict: two destinations must agree within one budget", StrictCrossCheck);
            Run("strict: active permits expire at three seconds", StrictLeaseDeadline);
            Run("strict: secondary cleanup cannot restore access", StrictCleanupFallback);
            Run("strict: no GET on a cancelled or unverified tunnel", StrictTunnelContinuity);
            Run("strict: disable interrupts a stalled CONNECT and allows fresh recovery", DisableDuringConnect);
            Run("strict: rejected headers never wait for the response body", StrictRejectedHeaders);
            Run("strict: watchdog revokes before a blocked observer returns", StrictBlockedObserver);
            Run("strict status across probe completion", StrictStatusAcrossProbeCompletion);
            Run("strict: serialized schedule and retained observation timeline", StrictScheduledProbe);
            Run("strict: deadline interrupts recovery and unconfirmed removal", StrictDeadlineDuringRecovery);
            Run("strict: exit evidence is limited to the observer request", StrictObserverScope);
            Run("strict: ambiguous observer address rejected", StrictObserverAmbiguity);
            Run("strict: malformed HTTP and rate limiting", StrictHttpOutcomes);
            Run("strict: two fresh matching checks for one exit", StrictFreshPair);
            Run("strict: late results and clock rollback", StrictLateReply);
            Run("strict: process stop requires confirmation", StrictStopFailure);
            Run("strict: verify permit disappearance before restarting", StrictPermitReadback);
            Run("strict: proxy restart requires intact persistent filters", StrictRestartNeedsBase);
            Run("strict: crash before watchdog never starts on the old lease", StrictSupervisionOrder);
            Run("strict: failed revocation blocks policy mutations", StrictMutationOnRevokeFailure);
            using (var f = new StrictFixture())
            {
                int scans = 0;
                f.Options.RequireClosed = targets => {
                    if (++scans == 2) throw new PolicyException("launch during apply");
                };
                Throws<PolicyException>(() => f.Guard.Apply(StrictPolicy()), "racing launch refused");
                Equal(2, scans, "checks bracket rule installation");
                f.Guard.Apply(StrictPolicy());
                f.Open();
                f.Now = f.Now.AddSeconds(6);
                f.Guard.StrictTick();
                f.AssertState("Isolated", false);
            }
            using (var f = new StrictFixture())
            {
                f.Guard.Apply(StrictPolicy());
                f.AssertState("Isolated", false);
                Equal(3, (int)f.Guard.BuildStatus()["StrictValiditySeconds"], "active validity");
                Equal(1, (int)f.Guard.BuildStatus()["StrictIntervalSeconds"], "active probe period");
                Equal(2, (int)f.Guard.BuildStatus()["StrictRecoveryIntervalSeconds"], "isolated period");
                f.Open();
                f.Observer.Verdict = EgressVerdict.Timeout;
                f.Guard.RunEgressCheck();
                f.AssertState("Isolated", false);
                Equal(1, f.Proxy.Stops, "timeout immediately closes proxy sessions");
                f.Open();
                f.Observer.Verdict = EgressVerdict.Mismatch;
                f.Guard.RunEgressCheck();
                f.AssertState("Isolated", false);
                Equal(2, f.Proxy.Stops, "exit mismatch closes established streams");
                f.Open();
                f.Sockets.Rows[2].RemotePort++;
                f.Guard.StrictTick();
                f.AssertState("Isolated", false);
                f.Sockets.Rows[2].RemotePort--;
                f.Open();
                f.Proxy.CurrentPid = 0;
                f.Guard.StrictTick();
                f.AssertState("Isolated", false);
                f.Open();
                f.Proxy.ConfigDrift = true;
                f.Guard.StrictTick();
                f.AssertState("Isolated", false);
                Equal(0, f.Proxy.Pid, "no automatic restart with altered config");
            }
        }

        private static void StrictSupervisionOrder()
        {
            using (var f = new StrictFixture())
            {
                f.Guard.Apply(StrictPolicy());
                f.Open();
                f.Proxy.CurrentPid = 0;
                f.Rules.FailRevoke = true;
                f.Guard.Tick();
                f.AssertState("IsolationFailed", true);
                Equal(0, f.Proxy.Pid, "crashed proxy stays stopped before confirmed revocation");
                f.Rules.FailRevoke = false;
                f.Guard.StrictTick();
                f.AssertState("Isolated", false);

                // Even if the 30-second self-heal has not run, inspect the
                // persistent filters before supervision attempts a fresh start.
                f.Proxy.CurrentPid = 0;
                f.Rules.InstalledKeys.Remove(f.Rules.Installed.Filters.First(x => x.Action == PlanAction.Block).Key);
                f.Guard.Tick();
                Equal("BaseReadbackFailed", (string)f.Guard.BuildStatus()["StrictReason"], "base checked on startup tick");
                Equal(0, f.Proxy.Pid, "no restart without persistent filters");
                f.Guard.SelfHeal();
                f.Open();
            }
        }

        private static void StrictRestartNeedsBase()
        {
            foreach (bool opened in new[] { true, false })
            using (var f = new StrictFixture())
            {
                f.Guard.Apply(StrictPolicy());
                if (opened) f.Open();
                f.Rules.InstalledKeys.Remove(f.Rules.Installed.Filters.First(x => x.Action == PlanAction.Block).Key);
                f.Guard.StrictTick();
                Equal(0, f.Proxy.Pid, "no proxy without the persistent block, leased=" + opened);
                f.AssertState("IsolationFailed", false);
                f.Rules.FailReplace = true;
                f.Guard.SelfHeal();
                f.Guard.StrictTick();
                Equal(0, f.Proxy.Pid, "failed repair never starts a proxy");
                f.Rules.FailReplace = false;
                f.Guard.SelfHeal();
                f.AssertState("Isolated", false);
                True(f.Proxy.Pid > 0, "verified repair can restart the supervised proxy");
                f.Open();
            }
        }

        private static void StrictFailures()
        {
            using (var f = new StrictFixture())
            {
                f.Guard.Apply(StrictPolicy());
                f.Open();
                f.Rules.InstalledKeys.Remove(f.Rules.Installed.Filters.First().Key);
                f.Guard.StrictTick();
                f.AssertState("IsolationFailed", false);
                f.Guard.SelfHeal();
                f.AssertState("Isolated", false);
                f.Open();
                f.Rules.FailRevoke = true;
                f.Observer.Verdict = EgressVerdict.Mismatch;
                f.Guard.RunEgressCheck();
                f.AssertState("IsolationFailed", true);
                Equal(0, f.Proxy.Pid, "failed revoke stops the proxy");
                f.Rules.FailRevoke = false;
                f.Guard.StrictTick();
                f.AssertState("Isolated", false);
                f.Rules.FailGrant = true;
                f.Observer.Verdict = EgressVerdict.Match;
                f.Guard.RunEgressCheck();
                f.Guard.RunEgressCheck();
                f.AssertState("Isolated", false);
                f.Rules.FailGrant = false;
                f.Open();
                f.Sockets.Rows[1].RemotePort++;
                f.Guard.RunEgressCheck();
                f.AssertState("Isolated", false);
                f.Sockets.Rows[1].RemotePort--;
                f.Open();
                f.Proxy.RestartCount++;
                f.Guard.StrictTick();
                f.AssertState("Isolated", false);
                f.Open();
                f.Rules.InstalledIds[0] = new byte[] { 0 };
                f.Guard.StrictTick();
                f.AssertState("IsolationFailed", false);
                f.Guard.SelfHeal();
                f.AssertState("Isolated", false);
                f.Sockets.Rows.RemoveAt(2);
                f.Guard.RunEgressCheck();
                f.AssertState("Isolated", false);
            }
        }

        private static void StrictRestart()
        {
            using (var f = new StrictFixture())
            {
                f.Guard.Apply(StrictPolicy());
                f.Open();
                Throws<PolicyException>(() => f.Guard.Apply(Policy(AppA)), "downgrade requires explicit disable");
                using (var session = Engine(Hosting.Session, new FakeExecutor(Hosting.Session), f.Store, f.Sockets, 0))
                {
                    session.Start(false);
                    Throws<PolicyException>(() => session.Apply(Policy(AppB)), "session cannot overwrite");
                    Throws<PolicyException>(() => session.Disable(), "session cannot silently disable service");
                }
                f.AssertState("Ready", true);
                f.Restart();
                f.AssertState("Isolated", false);
                f.Open();
                f.Observer.During = delegate {
                    f.Now = f.Now.AddSeconds(46);
                    f.Guard.StrictTick();
                    f.AssertState("Isolated", false);
                };
                f.Guard.RunEgressCheck();
                f.AssertState("Isolated", false);
                f.Observer.During = null;
                f.Open();
                f.Store.FailSave = true;
                Throws<PolicyException>(() => f.Guard.Apply(StrictPolicy()), "rollback after failed update");
                f.Store.FailSave = false;
                f.AssertState("Isolated", false);
                f.Open();
                f.Guard.Disable();
                f.AssertState("Off", false);
                f.Guard.Apply(Policy(AppB));
                f.AssertState("Off", false);
            }
        }

        private static void ReservedDesktop()
        {
            foreach (string path in new[] {
                @"C:\custom\Claude.exe", @"C:\custom\CoworkVMService.exe",
                @"C:\x\NativeClaudeGuard\Browser\plugin-container.exe",
                @"C:\x\Mihomo-Kill-Switch\protected\ClaudeFirefox\firefox.exe",
                @"C:\x\ClaudeDesktopProtection\Browser\helper.exe",
                @"C:\Apps\Claude\resources\cowork-svc.exe",
                @"C:\Apps\Claude Desktop\resources\chrome-native-host.exe",
                @"C:\Apps\ClaudeDesktop\resources\claude-ssh-proxy.exe",
                @"C:\Program Files\WindowsApps\Claude_1.0_neutral__pzs8sxrjxfjjc\app\resources\github-mcp-server.exe"
            }) True(ProtectionOwnership.ReservedImage(path), "reserved " + path);
            True(!ProtectionOwnership.ReservedImage(@"C:\Program Files\Mozilla Firefox\firefox.exe"), "ordinary browser");
            True(!ProtectionOwnership.ReservedImage(@"C:\work\github-mcp-server.exe") &&
                !ProtectionOwnership.ReservedImage(@"C:\work\chrome-native-host.exe"), "shared names outside reserved directory");
            string marker = Path.Combine(tempRoot, "cdp-test.installed");
            string settings = Path.Combine(tempRoot, "cdp-test.json");
            File.WriteAllText(settings, "{\"RelayPort\":18447,\"CagePort\":17896}");
            True(ProtectionOwnership.InstalledPorts(marker, settings) == null, "uninstall keeps data, releases ports");
            File.WriteAllText(marker, "");
            var ports = ProtectionOwnership.InstalledPorts(marker, settings);
            Equal(18447, ports.Relay, "installed relay");
            Equal(17896, ports.Cage, "installed Cage");
            foreach (string invalid in new[] { "{\"RelayPort\":18447}", "{\"RelayPort\":\"18447\",\"CagePort\":17896}",
                "{\"RelayPort\":18447,\"CagePort\":80}", "{\"RelayPort\":18447,\"CagePort\":18447}",
                "{\"RelayPort\":65536,\"CagePort\":17896}", "{\"RelayPort\":18447,\"CagePort\":\"17896\"}" })
            {
                File.WriteAllText(settings, invalid);
                Throws<PolicyException>(() => ProtectionOwnership.InstalledPorts(marker, settings), "ambiguous ports are not trusted");
            }
            using (var f = new StrictFixture())
            {
                var old = Policy(AppA);
                old.Applications.Add(new SelectedIdentity { PackageFamily = ProtectionOwnership.LegacyFamily });
                Throws<PolicyException>(() => f.Guard.Apply(old), "no new specialized package policy");
                f.Store.Json = PolicyJson.Serialize(old);
                Guid leftover = Guid.NewGuid();
                f.Rules.InstalledKeys.Add(leftover);
                f.Guard.Start(false);
                var status = f.Guard.BuildStatus();
                True((bool)status["LegacySpecializedPolicy"] && (bool)status["Inconsistent"], "migration reported");
                Equal(0, f.Rules.ReplaceCount, "legacy filters not redeployed");
                True(f.Rules.InstalledKeys.Contains(leftover), "legacy rules retained");
                Throws<PolicyException>(() => f.Guard.Apply(Policy(AppB)), "legacy overwrite rejected");
                f.Guard.Disable();
                Equal(0, f.Rules.InstalledKeys.Count, "explicit disable cleans old rules");
                f.Ports = new ProtectionOwnership.DesktopPorts { Relay = 17890, Cage = 17896 };
                Throws<PolicyException>(() => f.Guard.Apply(Policy(AppA)), "configured relay conflict");
                f.Ports = null;
                var other = Policy(AppA);
                other.ProtectedProxy.Port = 18447;
                f.Guard.Apply(other);
                f.Sockets.Images[99] = @"C:\NativeClaudeGuard\Launcher\ClaudeDesktopProtect.exe";
                f.Sockets.Rows.Add(new SocketRow { Pid = 99, LocalPort = 18447, Protocol = SocketProtocol.Tcp, State = SocketRow.StateListen });
                Throws<PolicyException>(() => f.Guard.Apply(other), "real reserved listener");
                True(((string[])f.Guard.BuildStatus()["OwnershipConflicts"]).Length > 0, "conflict reported");
            }
        }

        private static void DesktopPortConflicts()
        {
            WfpRuleExecutor.TestLegacyOwnership(RulePlanner.Build(Policy(AppA), Hosting.Persistent));
            using (var f = new StrictFixture())
            {
                var other = Policy(AppA);
                f.Ports = new ProtectionOwnership.DesktopPorts { Relay = 17777, Cage = 17890 };
                Throws<PolicyException>(() => f.Guard.Apply(other), "configured Cage port must be reserved even when stopped");
                other.ProtectedProxy.Port = 18447;
                f.LegacyRelay = true;
                Throws<PolicyException>(() => f.Guard.Apply(other), "legacy WFP rules reserve port even when stopped");
                f.LegacyRelay = false;
                f.Guard.Apply(other);
                int writes = f.Rules.ReplaceCount;
                var row = new SocketRow { Pid = 100, LocalPort = 18447, Protocol = SocketProtocol.Tcp, State = SocketRow.StateListen };
                f.Sockets.Rows.Add(row);
                foreach (string image in new[] { @"C:\tools\node.exe", @"C:\tools\mihomo.exe", null, ProxyExe })
                {
                    f.Sockets.Images[100] = image;
                    Throws<PolicyException>(() => f.Guard.Apply(other), "foreign or unknown listener: " + image);
                    Equal(writes, f.Rules.ReplaceCount, "no port takeover");
                }
                row.Pid = 42;
                f.Guard.Apply(other);
                Equal(0, ((string[])f.Guard.BuildStatus()["OwnershipConflicts"]).Length, "current supervised listener allowed");
                f.LegacyRelay = true;
                True(((string[])f.Guard.BuildStatus()["OwnershipConflicts"]).Length > 0, "new legacy conflict reported");
                other.ProtectedProxy.Port = 17778;
                f.Guard.Apply(other);
                Equal(0, ((string[])f.Guard.BuildStatus()["OwnershipConflicts"]).Length, "legacy rule leaves other ports available");
            }
        }

        private static void RetainedRuleRepair()
        {
            using (var f = new StrictFixture())
            {
                f.Guard.Apply(StrictPolicy());
                f.Open();
                f.Ports = new ProtectionOwnership.DesktopPorts { Relay = 18447, Cage = 17890 };
                f.Restart();
                True((bool)f.Guard.BuildStatus()["Inconsistent"], "startup conflict retained");
                int writes = f.Rules.ReplaceCount, removes = f.Rules.RemoveCount;
                var keys = new HashSet<Guid>(f.Rules.InstalledKeys);
                var next = StrictPolicy();
                next.ProtectedProxy.Port = 17900;
                f.Store.FailSave = true;
                Throws<PolicyException>(() => f.Guard.Apply(next), "untracked base must not be replaced");
                Equal(writes, f.Rules.ReplaceCount, "no destructive replacement");
                Equal(removes, f.Rules.RemoveCount, "no destructive rollback");
                True(keys.Count != 0 && keys.SetEquals(f.Rules.InstalledKeys), "retained rules untouched");
                f.Store.FailSave = false;
                f.Ports = null;
                f.Restart();
                f.AssertState("Isolated", false);
                f.Open();
            }
        }

        private static void EarlyHopRejection()
        {
            using (var f = new StrictFixture())
            {
                f.Guard.Apply(StrictPolicy());
                f.Open();
                bool sent = false;
                f.Observer.BeforeTunnel = () => f.Sockets.Rows[2].RemotePort++;
                f.Observer.During = () => sent = true;
                f.Guard.RunEgressCheck();
                f.AssertState("Isolated", false);
                True(!sent, "no request follows the first-hop mismatch");
                Equal(1, f.Proxy.Stops, "established connections ended");
                var state = f.Guard.BuildStatus();
                Equal("FirstHopMismatch", (string)state["StrictReason"], "rejection recorded");
                Equal("Mismatch", (string)((Dictionary<string, object>)state["FirstHopCheck"])["Verdict"], "hop evidence retained");
                f.Sockets.Rows[2].RemotePort--;
                f.Observer.BeforeTunnel = f.Observer.During = null;
                f.Open();
            }
        }

        private sealed class ObserverStream : MemoryStream
        {
            private readonly int split;
            private readonly bool heldOpen;
            public ObserverStream(string text, int split, bool heldOpen) : base(Encoding.UTF8.GetBytes(text))
            {
                this.split = split;
                this.heldOpen = heldOpen;
            }
            public override int Read(byte[] data, int offset, int count)
            {
                if (heldOpen && Position == Length) throw new TimeoutException("would have waited for EOF");
                return base.Read(data, offset, Math.Min(split, count));
            }
        }

        private static void ObserverFraming()
        {
            const string status = "HTTP/1.1 200 OK\r\n";
            var observer = new EgressObserver(0, null, 1000, null);
            string body = "{\"ip\":\"198.51.100.7\",\"name\":\"测试\"}";
            string reply = status + "cOnTeNt-LeNgTh:\t" + Encoding.UTF8.GetByteCount(body) + "\r\n\r\n" + body;
            foreach (int step in new[] { 1, 3, 7, 4096 })
            {
                using (var stream = new ObserverStream(reply, step, true))
                    Equal(reply, Encoding.UTF8.GetString(observer.ReadResponse(stream, Stopwatch.StartNew())), "complete response without EOF");
            }
            foreach (string invalid in new[] {
                "Content-Length: 4\r\n\r\n12", "Content-Length: 2\r\n\r\n123",
                "Content-Length: +2\r\n\r\n12", "Content-Length: -1\r\n\r\n",
                "Content-Length: 20000\r\n\r\n", "Content-Length: 9999999999999999999\r\n\r\n",
                "Content-Length: 2\r\nContent-Length: 2\r\n\r\n12", "Content-Length: 2, 2\r\n\r\n12",
                "Content-Length: 2\r\nTransfer-Encoding: identity\r\n\r\n12",
                "Content-Length: 2\0\r\n\r\n12",
                "Transfer-Encoding: chunked\r\n\r\n", "Content-Length : 2\r\n\r\n12" })
            {
                using (var stream = new ObserverStream(status + invalid, 4096, false))
                    Throws<InvalidDataException>(() => observer.ReadResponse(stream, Stopwatch.StartNew()), "invalid framing");
            }
            string closed = status + "\r\n198.51.100.7";
            using (var stream = new ObserverStream(closed, 2, false))
                Equal(closed, Encoding.UTF8.GetString(observer.ReadResponse(stream, Stopwatch.StartNew())), "close-delimited fallback");
        }

        private static void ModeReadiness()
        {
            var policy = new Dictionary<string, object> { { "claudeHosts", new string[0] } };
            True(!ProtectionOwnership.HasLegacyHosts(policy), "empty compatible host list");
            policy["claudeHosts"] = new[] { "old.example" };
            True(ProtectionOwnership.HasLegacyHosts(policy), "legacy host list");
            True(ProtectionOwnership.Ready("global", false, false, true, false), "global verified");
            True(ProtectionOwnership.Ready("rule", false, false, false, true), "rule verified");
            True(!ProtectionOwnership.Ready("global", true, false, true, false), "old mode");
            True(!ProtectionOwnership.Ready("global", false, true, true, false), "held");
            True(!ProtectionOwnership.Ready("rule", false, false, true, false), "mode mismatch");
            True(!ProtectionOwnership.Ready("rule", false, false, true, true), "overlapping modes");
            True(!ProtectionOwnership.Ready("off", false, false, false, false), "off");
        }
    }
}
