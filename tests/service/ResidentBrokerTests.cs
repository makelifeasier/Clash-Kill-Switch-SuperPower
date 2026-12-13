// Offline service tests. No live WFP, installed service or machine policy store.
using System;
using System.Collections.Generic;

namespace MihomoAppGuard.Tests
{
    internal static partial class TestProgram
    {
        private sealed class MemoryModeFilters : ModeFilters
        {
            public bool Present, Verified, Active, Global, Held, Rule, FailWrite, FailRead;
            public int Writes;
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
            internal override bool RuleBoundaryHasObjects() { return Rule; }
            internal override bool RuleBoundaryVerified() { return Rule; }
            internal override void InstallRuleBoundary(Dictionary<string, object> request) { Rule = true; }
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
            Equal("resident_enabled", (string)ModeCommand(broker, "stage", "rule")["Code"], "resident rejects Rule");
            Equal(0, store.Saves, "rejected transition not persisted");

            ModeCommand(broker, "stage", "global");
            filters.Global = true;
            string generation = (string)((Dictionary<string, object>)PolicyJson.ParseValue(store.Json))["generation"];
            var pending = ModeCommand(broker, "confirm", "global", generation);
            True((bool)pending["AwaitingGlobal"] && filters.Held, "missing dynamic permits retain hold");
            filters.Active = true;
            ModeCommand(broker, "confirm", "global", generation);
            True(!filters.Held && (bool)ModeCommand(broker, "status")["ProtectionReady"], "verified global takeover");
            filters.Active = false;
            True(!(bool)ModeCommand(broker, "status")["ProtectionReady"], "lost permits cancel readiness");
            broker.ProtectServiceTransition(false);
            True(filters.Held && filters.Present, "startup cannot release an incomplete global transition");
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
