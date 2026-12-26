// Offline service tests. No live WFP, installed service or machine policy store.
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;

// Verify the installer's allow-list against the actual runtime key factories.
// A named TUN key is only one member of the dynamic Global mirror.
public sealed partial class ClashKillSwitch
{
    internal static void TestApplicationFilters()
    {
        Guid owner = MihomoAppGuard.ProductKeys.PersistentProvider;
        IntPtr provider = Marshal.AllocHGlobal(16);
        try
        {
            Marshal.StructureToPtr(owner, provider, false);
            bool blocked = false;
            var keys = new HashSet<string>();
            var f = new Filter { Key = Guid.NewGuid(), Provider = provider, Layer = Guid.NewGuid(),
                Action = new Action { Type = Permit } };
            if (!RecordApplicationFilter(f, owner, false, keys, ref blocked) || keys.Count != 0 ||
                RecordApplicationFilter(f, owner, true, keys, ref blocked)) throw new Exception("Stale dynamic permit");
            foreach (uint flags in new[] { FilterDisabledFlag | 1u, BootTimeFilterFlag, ClearActionRightFlag | 1u })
            {
                f.Flags = flags;
                if (RecordApplicationFilter(f, owner, false, keys, ref blocked)) throw new Exception("Invalid permit");
            }
            f.Flags = 1u;
            if (RecordApplicationFilter(f, Guid.NewGuid(), false, keys, ref blocked) ||
                !RecordApplicationFilter(f, owner, true, keys, ref blocked) || blocked || keys.Count != 1)
                throw new Exception("Persistent permit owner or action");
            f.Action.Type = Block;
            if (RecordApplicationFilter(f, owner, true, keys, ref blocked)) throw new Exception("Soft block");
            f.Flags |= ClearActionRightFlag;
            if (!RecordApplicationFilter(f, owner, true, keys, ref blocked) || !blocked || keys.Count != 2 ||
                RecordApplicationFilter(f, owner, true, keys, ref blocked)) throw new Exception("Persistent block or duplicate");
        }
        finally { Marshal.FreeHGlobal(provider); }
    }

    internal static void TestStandbyKeys()
    {
        var keys = ResidentStandbyKeys(true);
        if (ResidentStandbyKeys(false).Count != 0 || keys.Count != 16 ||
            keys.Contains(ResidentTunKey(0)) || keys.Contains(ResidentTunKey(1)) ||
            keys.Contains(Guid.Empty) || keys.Contains(Guid.NewGuid()))
            throw new Exception("Standby accepted a non-floor key");
        for (int i = 0; i < 12; ++i)
            if (!keys.Contains(ResidentKey(i))) throw new Exception("Missing persistent key");
        for (int i = 0; i < 4; ++i)
            if (!keys.Contains(ResidentBootKey(i))) throw new Exception("Missing boot key");
        for (int i = 0; i < 12 + 48 * 3; ++i)
            if (keys.Contains(ResidentRuleKey(i))) throw new Exception("Rule lease accepted as standby");
    }
}

namespace MihomoAppGuard.Tests
{
    internal static partial class TestProgram
    {
        private sealed class MemoryModeFilters : ModeFilters
        {
            public bool Present, Verified, Active, Global, Held, Rule, FailWrite, FailRead;
            public int Writes;
            public bool FailInstall, Lease;
            internal override bool ResidentRuleActive() { return Lease; }
            internal override void RevokeResidentRule() { Lease = false; }
            internal override bool ResidentHasObjects()
            {
                if (FailRead) throw new InvalidOperationException("Simulated BFE read error.");
                return Present;
            }
            internal override bool ResidentVerified() { return Verified; }
            internal override bool ResidentActive() { return Active; }
            internal override void RepairResidentIfPresent() { if (Present) SetResident(true); }
            internal override void SetResident(bool on)
            {
                Writes++;
                if (FailWrite) return;
                Present = Verified = on;
                if (!on) Active = false;
            }
            internal override bool HasGlobalPacketPolicy() { return Global; }
            internal override bool PersistentModeHoldVerified() { return Held; }
            internal override bool ModeInterlockHasObjects() { return Held; }
            internal override void SetPersistentModeHold(bool on) { Held = on; }
            internal override bool TryReleaseToPolicy(string mode, Dictionary<string, object> request)
            {
                if (mode == "rule" ? !Rule || (Present && (!Verified || !Lease)) : !Global || Rule || (Present && (!Verified || !Active))) return false;
                Held = false;
                return true;
            }
            internal override bool RuleBoundaryHasObjects() { return Rule; }
            internal override bool RuleBoundaryVerified() { return Rule; }
            internal override void InstallRuleBoundary(Dictionary<string, object> request)
            {
                if (FailInstall) throw new InvalidOperationException("Simulated boundary install failure.");
                Rule = true; Lease = Present && Verified;
            }
            internal override bool SyncSessionRuleBoundary() { return true; }
            internal override void RemoveRuleBoundary() { Rule = false; }
        }

        private static Dictionary<string, object> ModeCommand(ModeTransitionBroker broker, string verb,
            string mode = null, string generation = null, bool admin = true)
        {
            var request = new Dictionary<string, object> { { "Mode", mode }, { "Generation", generation } };
            return broker.Handle("mode-interlock-" + verb, request, admin, "offline-test");
        }

        private static void ResidentLifecycle()
        {
            var filters = new MemoryModeFilters();
            var store = new MemoryStore();
            var broker = new ModeTransitionBroker(null, store, filters);
            broker.ProtectServiceTransition(false);
            var status = ModeCommand(broker, "status", admin: false);
            Equal("off", (string)status["Mode"], "clean install mode");
            foreach (string key in new[] { "Resident", "ResidentVerified", "ResidentActive" })
                Equal(false, (bool)status[key], "fresh install " + key);
            Equal(0, filters.Writes, "startup cannot silently opt in");

            var enabled = ModeCommand(broker, "resident-on");
            True((bool)enabled["Resident"] && (bool)enabled["ResidentVerified"], "verified resident");
            True(!(bool)enabled["ResidentActive"] && !(bool)enabled["ProtectionReady"], "standby is not online");
            True((bool)ModeCommand(broker, "off")["Resident"], "normal off retains resident block");
            broker.ProtectServiceTransition(true);
            Equal("service_stopping", (string)ModeCommand(broker, "resident-off")["Code"], "no writes while stopping");
            broker = new ModeTransitionBroker(null, store, filters);
            broker.ProtectServiceTransition(false);
            Equal(1, filters.Writes, "restart reuses complete rules");
            filters.Verified = false;
            broker.ProtectServiceTransition(false);
            True(filters.Verified && !filters.Held, "atomic repair does not strand a separate hold");

            filters.Verified = false;
            filters.FailWrite = true;
            broker.ProtectServiceTransition(false);
            True(filters.Held, "failed repair leaves a hold");
            Equal("resident_unverified", (string)ModeCommand(broker, "off")["Code"], "incomplete resident cannot take over");
            Equal("resident_remains", (string)ModeCommand(broker, "resident-off")["Code"], "failed removal detected");
            filters.FailWrite = false;
            True(!(bool)ModeCommand(broker, "resident-off")["Resident"] && filters.Held, "only resident rules released");
            filters.FailRead = true;
            status = ModeCommand(broker, "status");
            True(!(bool)status["Ok"] && !(bool)status["ProtectionReady"], "unreadable state is not ready");
        }

        private static void ResidentModeProtection()
        {
            var filters = new MemoryModeFilters();
            var store = new MemoryStore { Json = "{\"mode\":\"rule\"}" };
            var broker = new ModeTransitionBroker(null, store, filters);
            Equal("rule_active", (string)ModeCommand(broker, "resident-on")["Code"], "Rule selection retained");
            store.Json = null;
            filters.Rule = true;
            Equal("rule_active", (string)ModeCommand(broker, "resident-on")["Code"], "orphan Rule boundary retained");
            Equal(0, filters.Writes, "no partial opt-in");
            filters.Rule = false;
            ModeCommand(broker, "resident-on");
            ModeCommand(broker, "stage", "rule");
            True(filters.Held && !filters.Lease, "stage never opens Rule");
            ModeCommand(broker, "hold");
            ModeCommand(broker, "confirm", "rule", CurrentGeneration(store));
            True(!filters.Held && filters.Lease && (bool)ModeCommand(broker, "status")["ProtectionReady"], "resident Rule lease");
            string id = CurrentGeneration(store);
            Equal("access_denied", (string)ModeCommand(broker, "follow", "global", id, false)["Code"], "follow needs admin");
            Equal("stale_mode", (string)ModeCommand(broker, "follow", "direct", id)["Code"], "no DIRECT");
            Equal("stale_mode", (string)ModeCommand(broker, "follow", "rule", id)["Code"], "no same mode");
            Equal("stale_mode", (string)ModeCommand(broker, "follow", "global", "bad")["Code"], "no stale generation");
            var request = ModeCommand(broker, "follow", "global", id);
            True((bool)request["Held"] && !filters.Lease && (string)request["Requested"] == "global", "reserve Global");
            Equal("mode_pending", (string)ModeCommand(broker, "hold")["Code"], "old core cannot auto-confirm");
            True(filters.Held && !(bool)ModeCommand(broker, "status")["ProtectionReady"], "cannot open before tray readback");

            ModeCommand(broker, "stage", "global");
            filters.Global = true;
            string generation = (string)((Dictionary<string, object>)PolicyJson.ParseValue(store.Json))["generation"];
            ModeCommand(broker, "hold");
            var pending = ModeCommand(broker, "confirm", "global", generation);
            True((bool)pending["AwaitingGlobal"] && filters.Held, "missing dynamic permits retain hold");
            filters.Active = true;
            Equal("stale_mode", (string)ModeCommand(broker, "confirm", "global", generation)["Code"], "pending answer consumed the original receipt");
            True(filters.Held, "late pending answer cannot unlock");
            ModeCommand(broker, "hold");
            ModeCommand(broker, "confirm", "global", CurrentGeneration(store));
            True(!filters.Held && (bool)ModeCommand(broker, "status")["ProtectionReady"], "verified global takeover");
            var follow = ModeCommand(broker, "follow", "rule", CurrentGeneration(store));
            True((bool)follow["Held"] && (string)follow["Requested"] == "rule", "reserve Rule");
            ModeCommand(broker, "stage", "global");
            ModeCommand(broker, "hold");
            ModeCommand(broker, "confirm", "global", CurrentGeneration(store));
            filters.Active = false;
            True(!(bool)ModeCommand(broker, "status")["ProtectionReady"], "lost permits cancel readiness");
            broker.ProtectServiceTransition(false);
            True(filters.Held && filters.Present, "startup cannot release an incomplete global transition");
            filters.Global = false;
            ModeCommand(broker, "stage", "rule");
            ModeCommand(broker, "hold");
            ModeCommand(broker, "confirm", "rule", CurrentGeneration(store));
            broker.ProtectServiceTransition(true);
            True(filters.Held && !filters.Lease && filters.Rule, "Rule lease revoked on shutdown");
            broker.ProtectServiceTransition(false);
            True(filters.Held && !filters.Lease, "no silent release on service restart");
            ModeCommand(broker, "off");
            True(!filters.Rule && filters.Present && !filters.Lease, "disable keeps floor only");
            for (int i = 0; i < 16; i++)
            {
                ModeCommand(broker, "stage", "rule");
                ModeCommand(broker, "off");
            }
            var entries = (string[])ModeCommand(broker, "status")["Events"];
            Equal(24, entries.Length, "bounded diagnostic history");
            foreach (string entry in entries)
                True(entry.EndsWith(" stage-rule") || entry.EndsWith(" standby"), "no arguments or addresses in history");
        }

        private static string CurrentGeneration(MemoryStore store)
        {
            return ModeTransitionBroker.Value((Dictionary<string, object>)PolicyJson.ParseValue(store.Json), "generation");
        }

        private static void ModeReceiptIsolation()
        {
            foreach (string mode in new[] { "rule", "global" })
            {
                var filters = new MemoryModeFilters { Global = mode == "global" };
                var store = new MemoryStore();
                var broker = new ModeTransitionBroker(null, store, filters);
                ModeCommand(broker, "stage", mode);
                string first = CurrentGeneration(store);
                Equal("stale_mode", (string)ModeCommand(broker, "confirm", mode, first)["Code"], "stage is not a core acknowledgment");
                True(filters.Held, "no release without the core hold");
                ModeCommand(broker, "stage", mode);
                Equal("stale_mode", (string)ModeCommand(broker, "confirm", mode, first)["Code"], "two selections of the same mode");
                string second = CurrentGeneration(store);
                ModeCommand(broker, "conflict");
                Equal("stale_mode", (string)ModeCommand(broker, "confirm", mode, second)["Code"], "conflict invalidates earlier selection");
                string third = CurrentGeneration(store);
                True((bool)ModeCommand(broker, "hold")["Held"] && CurrentGeneration(store) == third, "first hold uses core's pre-read generation");
                var overlap = ModeCommand(broker, "hold");
                True(!(bool)overlap["Ok"] && filters.Held, "overlapping holds cannot share one receipt");
                Equal("stale_mode", (string)ModeCommand(broker, "confirm", mode, third)["Code"], "late confirm cannot release overlap");
                string fourth = CurrentGeneration(store);
                ModeCommand(broker, "hold");
                store.FailSave = true;
                Throws<System.IO.IOException>(() => ModeCommand(broker, "conflict"), "simulated write failure");
                store.FailSave = false;
                Equal("stale_mode", (string)ModeCommand(broker, "confirm", mode, fourth)["Code"], "failed renewal cannot revive an old receipt");
                True(filters.Held, "write failure kept the hold");
                ModeCommand(broker, "stage", mode);
                string last = CurrentGeneration(store);
                ModeCommand(broker, "hold");
                ModeCommand(broker, "confirm", mode, last);
                True(!filters.Held && (bool)ModeCommand(broker, "status")["ProtectionReady"], "fresh retry recovers");
                Equal("stale_mode", (string)ModeCommand(broker, "confirm", mode, last)["Code"], "one-shot receipt");
            }
        }

        private static void ModeRestartReceipt()
        {
            foreach (string mode in new[] { "rule", "global" })
            {
                var filters = new MemoryModeFilters { Global = mode == "global" };
                var store = new MemoryStore();
                var broker = new ModeTransitionBroker(null, store, filters);
                ModeCommand(broker, "stage", mode);
                string stale = CurrentGeneration(store);
                ModeCommand(broker, "hold");
                // No orderly shutdown. The previous process can no longer authenticate this reply.
                broker = new ModeTransitionBroker(null, store, filters);
                broker.ProtectServiceTransition(false);
                var reply = ModeCommand(broker, "confirm", mode, stale);
                True(!(bool)reply["Ok"] && filters.Held, "old receipt cannot release on restart");
                ModeCommand(broker, "hold");
                ModeCommand(broker, "confirm", mode, CurrentGeneration(store));
                True(!filters.Held && (bool)ModeCommand(broker, "status")["ProtectionReady"], "restart permits fresh confirmation");

                foreach (string temporary in new[] { null, "[]" })
                {
                    ModeCommand(broker, "hold");
                    string snapshot = store.Json;
                    string late = CurrentGeneration(store);
                    store.Json = temporary;
                    broker = new ModeTransitionBroker(null, store, filters);
                    broker.ProtectServiceTransition(false);
                    store.Json = snapshot;
                    Equal("stale_mode", (string)ModeCommand(broker, "confirm", mode, late)["Code"], "restoring the file cannot restore a previous process's receipt");
                    True(filters.Held, "hold remains after stale file recovery");
                    ModeCommand(broker, "stage", mode);
                    ModeCommand(broker, "hold");
                    ModeCommand(broker, "confirm", mode, CurrentGeneration(store));
                    True(!filters.Held, "normal core handoff after file recovery");
                }
            }
        }

        private static void ModeReleaseBoundary()
        {
            foreach (string mode in new[] { "rule", "global" })
            {
                var filters = new MemoryModeFilters { Global = mode == "global" };
                var store = new MemoryStore();
                var broker = new ModeTransitionBroker(null, store, filters);
                ModeCommand(broker, "stage", mode);
                ModeCommand(broker, "hold");
                string ticket = CurrentGeneration(store);
                store.AfterSave = delegate { filters.Global = filters.Rule = false; };
                var reply = ModeCommand(broker, "confirm", mode, ticket);
                True(!(bool)reply["Ok"] && filters.Held, "replacement disappeared while persisting " + mode);
                True(!(bool)ModeCommand(broker, "status")["ProtectionReady"], "lost policy not reported as ready");
                Equal("stale_mode", (string)ModeCommand(broker, "confirm", mode, ticket)["Code"], "failed release consumes receipt");
                store.AfterSave = null;
                filters.Global = mode == "global";
                ModeCommand(broker, "hold");
                ModeCommand(broker, "confirm", mode, CurrentGeneration(store));
                True(!filters.Held && (bool)ModeCommand(broker, "status")["ProtectionReady"], "fresh verified replacement");
                if (mode == "rule")
                {
                    ModeCommand(broker, "hold");
                    string retry = CurrentGeneration(store);
                    filters.FailInstall = true;
                    Throws<InvalidOperationException>(() => ModeCommand(broker, "confirm", mode, retry), "rule installation fails");
                    filters.FailInstall = false;
                    Equal("stale_mode", (string)ModeCommand(broker, "confirm", mode, retry)["Code"], "failed installation consumes the receipt");
                    True(filters.Held, "failed install keeps the hold");
                    ModeCommand(broker, "stage", mode);
                    ModeCommand(broker, "hold");
                    ModeCommand(broker, "confirm", mode, CurrentGeneration(store));
                    True(!filters.Held, "fresh retry after failed install");
                }
            }
        }

        private static void ResidentAuthorization()
        {
            var auth = new FixedAuthorizer();
            var filters = new MemoryModeFilters();
            var broker = new ModeTransitionBroker(null, new MemoryStore(), filters);
            string pipe = PipeNameFor("resident");
            using (var server = new PipeServer(pipe, broker, auth, 1500))
            {
                server.Start();
                True((bool)Call(pipe, "{\"Command\":\"mode-interlock-status\"}")["Ok"], "ordinary status allowed");
                Equal(0, auth.Calls, "no elevation for status");
                foreach (string verb in new[] { "resident-on", "resident-off" })
                {
                    var reply = Call(pipe, "{\"Command\":\"mode-interlock-" + verb + "\"}");
                    Equal("access_denied", (string)reply["Code"], "pipe rejects " + verb);
                    Equal("access_denied", (string)ModeCommand(broker, verb, admin: false)["Code"], "broker rejects " + verb);
                }
                Equal(2, auth.Calls, "both commands checked");
                Equal(0, filters.Writes, "denied mutations did not touch WFP");
                auth.Allow = true;
                True((bool)Call(pipe, "{\"Command\":\"mode-interlock-resident-on\"}")["Resident"], "admin on");
                True(!(bool)Call(pipe, "{\"Command\":\"mode-interlock-resident-off\"}")["Resident"], "admin off");
                Equal(2, filters.Writes, "only admin mutations persisted");
            }
        }
    }
}
