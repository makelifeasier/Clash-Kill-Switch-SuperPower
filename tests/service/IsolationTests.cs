using System;
using System.Collections.Generic;
using System.Linq;
using System.Net;
using System.Security.AccessControl;

namespace MihomoAppGuard
{
    public sealed partial class AppGuardEngine
    {
        internal static RulePlan TestInitialIsolation(RulePlan plan)
        {
            return InitialBlock(plan, 1);
        }
    }
}

namespace MihomoAppGuard.Tests
{
    internal static partial class TestProgram
    {
        // Synthetic SIDs only. No account lookup, process launch or filter installation.
        private const string IsolatedSid = "S-1-5-21-1234-5678-9012-1001";
        private const string OtherSid = "S-1-5-21-1234-5678-9012-1002";

        private static AppPolicy IsolatedPolicy()
        {
            var p = StrictPolicy();
            p.Isolation = new IsolationPolicy { AccountSid = IsolatedSid, ImageSha256 = new string('A', 64) };
            return p;
        }

        private static void IsolationRestore()
        {
            using (var f = new StrictFixture())
            {
                var plan = RulePlanner.Build(IsolatedPolicy(), Hosting.Persistent);
                var ids = plan.Identities.Select(id => f.Rules.ResolveAppId(id.Path)).ToList();
                f.Rules.Replace(plan, ids);
                var keys = f.Rules.InstalledKeys.ToArray();
                Equal(4, keys.Count(IsolationPolicy.IsFence), "recognizable v2 keys");
                f.Store.Json = PolicyJson.Serialize(StrictPolicy());
                f.Restart();
                f.Guard.SelfHeal();
                True((bool)f.Guard.BuildStatus()["Inconsistent"], "report conflicting stored policy");
                True(f.Rules.InstalledKeys.SetEquals(keys), "no legacy reconciliation over v2 block");
                True(!f.Rules.LeaseActive, "no grant under different policy");
                Equal(1, f.Rules.ReplaceCount, "unchanged WFP plan");
            }
        }

        private static void IsolationLaunchWait()
        {
            var fingerprint = IsolatedPolicy().Fingerprint();
            var status = new Dictionary<string, object> {
                { "IsolationLaunchRecheck", true }, { "StrictState", "Checking" },
                { "PolicyFingerprint", fingerprint }, { "IsolationImageVerified", true },
                { "IdentityVerified", true }, { "RulesActive", true },
                { "ProxyListenerVerified", true }, { "Inconsistent", false }
            };
            foreach (var state in new[] { "Checking", "Pending" })
            {
                status["StrictState"] = state;
                True(IsolationPolicy.CanWaitForLaunch(status, fingerprint, 0), state + " initial wait");
                True(IsolationPolicy.CanWaitForLaunch(status, fingerprint, 2999), state + " last millisecond");
                True(!IsolationPolicy.CanWaitForLaunch(status, fingerprint, 3000), state + " deadline");
                True(!IsolationPolicy.CanWaitForLaunch(status, fingerprint, long.MaxValue), state + " expired");
            }
            foreach (var entry in status)
            {
                var changed = new Dictionary<string, object>(status);
                changed.Remove(entry.Key);
                True(!IsolationPolicy.CanWaitForLaunch(changed, fingerprint, 1), "missing " + entry.Key);
                if (entry.Value is bool)
                {
                    changed[entry.Key] = !(bool)entry.Value;
                    True(!IsolationPolicy.CanWaitForLaunch(changed, fingerprint, 1), "unsafe " + entry.Key);
                }
            }
            foreach (var state in new[] { "Ready", "Blocked", "Unknown", "", null })
            {
                status["StrictState"] = state;
                True(!IsolationPolicy.CanWaitForLaunch(status, fingerprint, 1), "no wait in " + state);
            }
            status["StrictState"] = "Checking";
            foreach (var invalid in new[] { "", null, StrictPolicy().Fingerprint() })
            {
                status["PolicyFingerprint"] = fingerprint;
                // The first read has no prior fingerprint. The caller pins the
                // nonempty service fingerprint before any subsequent read.
                Equal(invalid == null, IsolationPolicy.CanWaitForLaunch(status, invalid, 1), "initial or mismatched fingerprint");
                status["PolicyFingerprint"] = invalid;
                True(!IsolationPolicy.CanWaitForLaunch(status, fingerprint, 1), "invalid observed fingerprint");
                if (string.IsNullOrEmpty(invalid))
                    True(!IsolationPolicy.CanWaitForLaunch(status, invalid, 1), "empty fingerprints cannot match");
            }
        }

        private static void IsolationFormat()
        {
            IsolationLaunchWait();
            var p = IsolatedPolicy();
            PolicyValidator.Validate(p, Facts());
            var json = PolicyJson.Serialize(p);
            var copy = PolicyJson.Parse(json).Policy;
            Equal(IsolatedSid, copy.Isolation.AccountSid, "account round trip");
            Equal(p.Isolation.ImageSha256, copy.Isolation.ImageSha256, "image round trip");
            Equal(p.Fingerprint(), copy.Fingerprint(), "stable fingerprint");
            True(!PolicyJson.Serialize(StrictPolicy()).Contains("Isolation"), "existing policies stay opt-in");
            True(StrictPolicy().Fingerprint() != p.Fingerprint(), "isolation changes identity");
            copy.Isolation.AccountSid = OtherSid;
            True(copy.Fingerprint() != p.Fingerprint(), "different account");
            copy = p.Clone();
            copy.Isolation.ImageSha256 = new string('b', 64);
            True(copy.Fingerprint() != p.Fingerprint(), "different executable");
            Throws<PolicyException>(() => PolicyJson.Parse(json.Replace("\"AccountSid\"", "\"UnknownSid\"")), "unknown key");
            Throws<PolicyException>(() => PolicyJson.Parse(json.Replace("\"" + IsolatedSid + "\"", "42")), "SID type");
            foreach (var sid in new[] { null, "", "S-1-5-18", "S-1-5-21-1-2-3-999", "S-1-5-21-1-2-3-4294967296",
                "S-1-5-21-1-2-3-01000", IsolatedSid + "-1", IsolatedSid + " " })
            {
                var bad = IsolatedPolicy();
                bad.Isolation.AccountSid = sid;
                Throws<PolicyException>(() => PolicyValidator.Validate(bad, Facts()), "invalid SID " + sid);
                Throws<PolicyException>(() => IsolationPolicy.Descriptor(sid), "invalid ACL trustee");
            }
            foreach (var digest in new[] { null, "", new string('a', 63), new string('0', 65), new string('g', 64) })
            {
                var bad = IsolatedPolicy();
                bad.Isolation.ImageSha256 = digest;
                Throws<PolicyException>(() => PolicyValidator.Validate(bad, Facts()), "invalid image digest");
            }
            foreach (Action<AppPolicy> change in new Action<AppPolicy>[] {
                x => x.ServiceHosting = false, x => x.Verification.StrictExit = false,
                x => x.Verification.BusinessHost = null, x => x.Verification.CrossCheckUrl = null,
                x => x.Applications.Clear(), x => x.Applications[0].Role = IdentityRole.Helper,
                x => x.Applications[0].PackageFamily = ProtectionOwnership.SupportedLaunchFamily,
                x => x.Applications.Add(new SelectedIdentity { Path = AppB, Role = IdentityRole.Application })
            })
            {
                var bad = IsolatedPolicy();
                change(bad);
                Throws<PolicyException>(() => PolicyValidator.Validate(bad, Facts()), "invalid isolation policy");
                Throws<PolicyException>(() => RulePlanner.Build(bad, Hosting.Persistent), "planner rejects unsafe scope");
            }
            var acl = new RawSecurityDescriptor(IsolationPolicy.Descriptor(IsolatedSid), 0).DiscretionaryAcl;
            Equal(1, acl.Count, "one trustee");
            var ace = (CommonAce)acl[0];
            Equal(IsolatedSid, ace.SecurityIdentifier.Value, "exact trustee");
            Equal(AceQualifier.AccessAllowed, ace.AceQualifier, "authorize matching only");
            Equal(1, ace.AccessMask, "FWP_ACTRL_MATCH_FILTER");
        }

        private static SimVerdict IsolatedProxy(RulePlan plan, int slot, string sid, int protocol = 6)
        {
            return PlanSimulator.Classify(plan, new SimRequest {
                IdentitySlot = slot, AccountSid = sid, Layer = PlanLayer.ConnectV4,
                Remote = IPAddress.Loopback, RemotePort = 17890, Protocol = protocol, Loopback = true
            });
        }

        private static void CheckAccountFence(RulePlan plan)
        {
            foreach (var layer in new[] { PlanLayer.ConnectV4, PlanLayer.ConnectV6, PlanLayer.RecvAcceptV4, PlanLayer.RecvAcceptV6 })
            {
                Equal(1, plan.Filters.Count(f => f.Layer == layer && f.Action == PlanAction.Block &&
                    f.Conditions.Count == 1 && f.Conditions[0].Field == PlanField.AccountSid &&
                    f.Conditions[0].Tag == IsolatedSid), "unconditional SID block " + layer);
                foreach (var protocol in new[] { 6, 17 })
                {
                    var request = new SimRequest { Layer = layer, AccountSid = IsolatedSid, Protocol = protocol,
                        Remote = IPAddress.Parse(RulePlanner.IsV6Layer(layer) ? "2001:db8::1" : "192.0.2.245"),
                        RemotePort = 31561, LocalPort = 53210 };
                    Equal(SimVerdict.Block, PlanSimulator.Classify(plan, request), "unknown descendant " + layer);
                    request.AccountSid = OtherSid;
                    Equal(SimVerdict.NoMatch, PlanSimulator.Classify(plan, request), "unrelated process " + layer);
                    request.IdentitySlot = 0;
                    Equal(SimVerdict.Block, PlanSimulator.Classify(plan, request), "same image other SID " + layer);
                    request.AccountSid = IsolatedSid;
                    Equal(SimVerdict.Block, PlanSimulator.Classify(plan, request), "root direct " + layer);
                }
            }
        }

        private static void DedicatedMachineRules()
        {
            var p = IsolatedPolicy();
            var old = p.Fingerprint();
            True(!PolicyJson.Serialize(p).Contains("DedicatedMachine"), "preserve account only format");
            p.Isolation.DedicatedMachine = true;
            var json = PolicyJson.Serialize(p);
            var copy = PolicyJson.Parse(json).Policy;
            True(copy.Isolation.DedicatedMachine && copy.Fingerprint() != old && copy.Fingerprint() == p.Fingerprint(), "dedicated identity");
            Throws<PolicyException>(() => PolicyJson.Parse(json.Replace("\"DedicatedMachine\":true", "\"DedicatedMachine\":1")), "scope cannot be numeric");
            copy.ProtectSystemDns = true;
            Throws<PolicyException>(() => RulePlanner.Build(copy, Hosting.Persistent), "no shared resolver");
            var plan = RulePlanner.Build(p, Hosting.Persistent);
            var initial = AppGuardEngine.TestInitialIsolation(plan);
            foreach (var stage in new[] { initial, plan })
            {
                RulePlanner.AssertInvariants(stage);
                Equal(4, stage.Filters.Count(f => RulePlanner.IsMachineBlock(stage, f)), "machine default denies");
                foreach (string sid in new[] { null, IsolatedSid, OtherSid, IsolationPolicy.SystemSid, "S-1-5-20" })
                {
                    foreach (PlanLayer layer in new[] { PlanLayer.ConnectV4, PlanLayer.ConnectV6, PlanLayer.RecvAcceptV4, PlanLayer.RecvAcceptV6 })
                    foreach (int proto in new[] { 6, 17, 1 })
                        Equal(SimVerdict.Block, PlanSimulator.Classify(stage, new SimRequest { IdentitySlot = -1,
                            AccountSid = sid, Layer = layer, Protocol = proto, RemotePort = 53 }), "unattributed service or broker");
                    Equal(SimVerdict.Block, IsolatedProxy(stage, -1, sid), "broker cannot reuse local proxy");
                }
            }
            Equal(SimVerdict.Block, IsolatedProxy(initial, 2, IsolationPolicy.SystemSid), "no initial verifier permit");
            Equal(SimVerdict.Permit, IsolatedProxy(plan, 2, IsolationPolicy.SystemSid), "only verifier image and token");
            Equal(SimVerdict.Block, IsolatedProxy(plan, 2, OtherSid), "verifier CLI under other account");
            Equal(SimVerdict.Block, IsolatedProxy(plan, 2, IsolationPolicy.SystemSid, 17), "no verifier UDP");
            Equal(SimVerdict.Block, IsolatedProxy(plan, 0, IsolatedSid), "no root until lease");
            plan.Filters.AddRange(plan.LeasePermits);
            Equal(SimVerdict.Permit, IsolatedProxy(plan, 0, IsolatedSid), "leased root");
            Equal(SimVerdict.Block, IsolatedProxy(plan, 0, OtherSid), "broker cannot impersonate root");
            Equal(SimVerdict.Block, IsolatedProxy(plan, -1, IsolationPolicy.SystemSid), "other system processes");
            plan = RulePlanner.Build(p, Hosting.Persistent);
            plan.Filters.Remove(plan.Filters.First(f => RulePlanner.IsMachineBlock(plan, f)));
            Throws<InvalidOperationException>(() => RulePlanner.AssertInvariants(plan), "missing machine block");
            plan = RulePlanner.Build(p, Hosting.Persistent);
            plan.Filters.First(f => f.Conditions.Any(c => c.Field == PlanField.VerifierSid)).Conditions.RemoveAll(c => c.Field == PlanField.VerifierSid);
            Throws<InvalidOperationException>(() => RulePlanner.AssertInvariants(plan), "no verifier permit without system");
            plan = RulePlanner.Build(p, Hosting.Persistent);
            plan.DedicatedMachine = false;
            Throws<InvalidOperationException>(() => RulePlanner.AssertInvariants(plan), "no unrequested machine block");
        }

        private static void IsolationBlocks()
        {
            var p = IsolatedPolicy();
            Throws<PolicyException>(() => RulePlanner.Build(p, Hosting.Session), "persistent only");
            var plan = RulePlanner.Build(p, Hosting.Persistent);
            var initial = AppGuardEngine.TestInitialIsolation(plan);
            True(initial.Filters.All(f => f.Action == PlanAction.Block) && initial.LeasePermits.Count == 0, "initial deny only");
            foreach (var stage in new[] { initial, plan })
            {
                RulePlanner.AssertInvariants(stage);
                CheckAccountFence(stage);
                Equal(SimVerdict.Block, IsolatedProxy(stage, 0, IsolatedSid), "no lease for root");
                Equal(SimVerdict.Block, IsolatedProxy(stage, -1, IsolatedSid), "no lease for child");
            }
        }

        private static void IsolationLease()
        {
            var plan = RulePlanner.Build(IsolatedPolicy(), Hosting.Persistent);
            Equal(AppA, plan.Identities[0].Path, "selected full path");
            True(plan.LeasePermits.Count > 0 && plan.LeasePermits.All(f =>
                f.Conditions.Any(c => c.Field == PlanField.AppId && c.IdentitySlot == 0) &&
                f.Conditions.Any(c => c.Field == PlanField.AccountSid && c.Tag == IsolatedSid)), "all permits require both");
            plan.Filters.AddRange(plan.LeasePermits);
            CheckAccountFence(plan);
            Equal(SimVerdict.Permit, IsolatedProxy(plan, 0, IsolatedSid), "leased TCP proxy");
            Equal(SimVerdict.Block, IsolatedProxy(plan, 0, IsolatedSid, 17), "UDP proxy");
            Equal(SimVerdict.Block, IsolatedProxy(plan, 0, OtherSid), "other SID");
            Equal(SimVerdict.Block, IsolatedProxy(plan, 0, null), "missing SID");
            // Slot -1 also models a same-name executable copied outside the selected path.
            Equal(SimVerdict.Block, IsolatedProxy(plan, -1, IsolatedSid), "unselected child or copy");
            plan.Filters.RemoveAll(plan.LeasePermits.Contains);
            Equal(SimVerdict.Block, IsolatedProxy(plan, 0, IsolatedSid), "revoked");
        }
    }
}
