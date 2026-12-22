// Offline fixtures only. The preflight hooks inspect the simulated WFP state at the
// point where the real engine would inspect the proxy ACL and the DNS socket table.
using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Net;

namespace MihomoAppGuard.Tests
{
    internal static partial class TestProgram
    {
        private sealed class BusyDnsSockets : ISocketTable
        {
            public Action OnSnapshot;
            public List<SocketRow> Snapshot()
            {
                OnSnapshot();
                return new List<SocketRow> {
                    new SocketRow { Protocol = SocketProtocol.Udp, Pid = 99, LocalAddress = IPAddress.Loopback, LocalPort = 53 }
                };
            }
            public string ImageOf(int pid) { return null; }
        }

        private static void CheckInitialBlock(FakeExecutor ex, int count)
        {
            var plan = ex.Installed;
            True(plan != null && !plan.ProtectSystemDns, "an application-only block precedes proxy preflight");
            Equal(count, plan.Identities.Count, "no proxy identity in the initial block");
            Equal(count, ex.InstalledIds.Count, "only selected identities resolved into the block");
            True(plan.Filters.All(f => f.Action == PlanAction.Block && f.Conditions.Count == 1 &&
                f.Conditions[0].Field == PlanField.AppId), "no port reservations, permissions or global filters");
            for (int i = 0; i < count; ++i)
            {
                foreach (var layer in new[] { PlanLayer.ConnectV4, PlanLayer.ConnectV6, PlanLayer.RecvAcceptV4, PlanLayer.RecvAcceptV6 })
                    True(plan.Filters.Any(f => f.Layer == layer && f.Conditions[0].IdentitySlot == i),
                        "both address families and directions blocked for every application");
                Equal(SimVerdict.Block, Sim(plan, PlanLayer.ConnectV4, i, "127.0.0.1", 17890, 6, true, 0),
                    "no access to a proxy before trust checks");
            }
            Equal(SimVerdict.NoMatch, Sim(plan, PlanLayer.ConnectV4, -1, "203.0.113.15", 443, 6, false, 0),
                "unselected traffic unaffected");
        }

        private static void EarlyBlockBeforeProxy()
        {
            foreach (Hosting hosting in new[] { Hosting.Persistent, Hosting.Session })
            {
                var ex = new FakeExecutor(hosting);
                var store = new MemoryStore();
                var sockets = new FakeSockets();
                bool seen = false;
                var opts = new EngineOptions {
                    InstallRoot = Install, PathFacts = Facts(),
                    UntrustedWriter = delegate(string file) {
                        CheckInitialBlock(ex, 2);
                        Equal(0, store.Saves, "temporary block is not saved");
                        seen = true;
                        return null;
                    },
                    UntrustedExecutor = delegate(string file) { return null; }
                };
                using (var engine = new AppGuardEngine(hosting, ex, store, sockets,
                    new ProxySupervisor(sockets, Path.Combine(tempRoot, "early-block")), opts))
                {
                    var request = Policy(AppA, AppB);
                    request.ServiceHosting = hosting == Hosting.Persistent;
                    engine.Apply(request);
                    True(seen, "proxy trust check was exercised");
                    Equal(2, ex.ReplaceCount, "one early block and one complete plan");
                    Equal(0, ex.RemoveCount, "no unblock between commits");
                    Equal(1, store.Saves, "only the full policy is persisted");
                    var full = ex.Installed;
                    True(full.Filters.Any(f => f.Action == PlanAction.Permit), "full policy installed");
                    opts.UntrustedWriter = delegate(string file) { return "unsafe ACL"; };
                    Throws<PolicyException>(() => engine.Apply(request), "failed update rejected");
                    Equal(2, ex.ReplaceCount, "no temporary plan on update");
                    True(ReferenceEquals(full, ex.Installed), "existing plan preserved on failed update");
                    using (var other = new AppGuardEngine(hosting, ex, new MemoryStore(), sockets,
                        new ProxySupervisor(sockets, tempRoot), opts))
                    {
                        other.Start(false);
                        Throws<PolicyException>(() => other.Apply(request), "failed preflight with residual rules");
                        True(ReferenceEquals(full, ex.Installed), "unknown residual filters are not replaced by the initial block");
                        Equal(0, ex.RemoveCount, "residual protection retained");
                    }
                }
            }

            var dns = new BusyDnsSockets();
            var fw = new FakeExecutor(Hosting.Persistent);
            var disk = new MemoryStore();
            var settings = new EngineOptions { PathFacts = Facts(), ConfigureSystemDns = delegate(bool enabled) {
                throw new Exception("DNS route must not change on preflight failure");
            }};
            bool checkedPort = false;
            dns.OnSnapshot = delegate { CheckInitialBlock(fw, 1); checkedPort = true; };
            using (var engine = new AppGuardEngine(Hosting.Persistent, fw, disk, dns,
                new ProxySupervisor(dns, tempRoot), settings))
            {
                var app = Policy(AppA);
                app.ProtectSystemDns = true;
                Throws<PolicyException>(() => engine.Apply(app), "foreign listener rejected");
                True(checkedPort && fw.Installed == null && disk.Saves == 0, "preflight failure rolls back only the temporary block");
            }

            foreach (bool failCleanup in new[] { false, true })
            {
                var ex = new FakeExecutor(Hosting.Persistent) { FailReplaceAfter = 1, FailRemove = failCleanup };
                var store = new MemoryStore();
                using (var engine = Engine(Hosting.Persistent, ex, store, new FakeSockets(), 0))
                {
                    Throws<PolicyException>(() => engine.Apply(Policy(AppA)), "second transaction failure surfaced");
                    Equal(0, store.Saves, "failed plan not saved");
                    Equal(1, ex.RemoveCount, "cleanup attempted once");
                    var status = engine.BuildStatus();
                    Equal(failCleanup ? "UnexpectedRulesPresent" : "Off", (string)status["RulesState"],
                        "a partial block can never be reported as active protection");
                    Equal(failCleanup, (bool)status["Inconsistent"], "cleanup failure is visible");
                    if (failCleanup) CheckInitialBlock(ex, 1);
                }
            }
        }
    }
}
