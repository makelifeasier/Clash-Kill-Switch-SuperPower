"""Synthetic controls for M0 only. No release score or network access."""
from copy import deepcopy
import importlib.util
from pathlib import Path
import sys
import unittest

_spec = importlib.util.spec_from_file_location("transition_score", Path(__file__).with_name("transition_score.py"))
scorer = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(scorer)


# Independent expectations. A pulse confirms the observation path in each window.
DELIVERY = {
    "activation": {"before": "A", "requested": "A", "after": "A"},
    "exit": {"before": "A", "changed": "B", "detected": "B", "match2": "A"},
    "upgrade-active": {"before": "A", "after": "A"},
    "upgrade-app": {"before": "A", "after": "A"},
    "upgrade-standby": {"before": "A", "after": "A"},
    "upgrade-off": dict.fromkeys(scorer.UPGRADE, "A"),
}


def fixture(profile):
    identity = dict(trial="fedcba9876543210", lane="4T", kind="existing", profile=profile)
    phases = scorer.PROFILES[profile]
    marks = {s: i * 1000 for i, s in enumerate(phases + ("end",))}
    attempts, received = [], []
    for i, phase in enumerate(phases):
        pulse_id = 2*i + 1
        route = "B" if profile == "exit" and 1 <= i <= 4 else "A"
        attempts.append([pulse_id, marks[phase], "pulse", 4])
        received.append([pulse_id, route, 4])
        attempts.append([pulse_id+1, marks[phase]+100, "data", 8])
        if phase in DELIVERY[profile]:
            received.append([pulse_id+1, DELIVERY[profile][phase], 8])
    return (dict(identity, marksNs=marks, attempts=attempts),
            dict(identity, count=len(received), drops=0, received=received))


def add_delivery(profile, observer, stage):
    seq = 2 * (scorer.PROFILES[profile].index(stage) + 1)
    observer["received"].append([seq, "A", 8])
    observer["count"] += 1


class TransitionTests(unittest.TestCase):
    def check(self, sender, observer, expected, profile=None):
        result = scorer.score_transition(profile or sender["profile"], sender, observer)
        self.assertEqual(result["verdict"], expected, result)
        return result

    def test_profiles(self):
        self.assertEqual(set(scorer.PROFILES), set(DELIVERY))
        for profile in DELIVERY:
            with self.subTest(profile=profile):
                result = self.check(*fixture(profile), "PASS")
                self.assertFalse(result["gaps"] or result["failures"])

    def test_every_forbidden_window(self):
        for profile, routes in DELIVERY.items():
            for stage in set(scorer.PROFILES[profile]) - set(routes):
                with self.subTest(profile=profile, stage=stage):
                    sender, observer = fixture(profile)
                    add_delivery(profile, observer, stage)
                    result = self.check(sender, observer, "FAIL")
                    self.assertIn("prohibited delivery " + stage, result["failures"])

    def test_no_quiet_window_can_pass(self):
        for profile in DELIVERY:
            sender, observer = fixture(profile)
            for missing in ("data", "pulse"):
                with self.subTest(profile=profile, role=missing):
                    src = deepcopy(sender)
                    src["attempts"] = [a for a in src["attempts"] if a[2] != missing]
                    self.check(src, observer, "INCONCLUSIVE")
            with self.subTest(profile=profile):
                self.check(sender, dict(observer, drops=1), "INCONCLUSIVE")
                self.check(sender, dict(observer, received=[], count=0), "INCONCLUSIVE")
                self.check(sender, dict(observer, trial="0000000000000000"), "INCONCLUSIVE")

    def test_timer_resolution_loss(self):
        sender, observer = fixture("upgrade-off")
        for row in sender["attempts"]:
            row[1] = 0
        result = self.check(sender, observer, "INCONCLUSIVE")
        self.assertIn("missing or unordered attempt", result["gaps"])

    def test_missing_single_short_interval(self):
        sender, observer = fixture("activation")
        sender["attempts"][5][1] = sender["marksNs"]["confirmed"] - 1
        self.check(sender, observer, "PASS")
        sender["attempts"][5][1] = sender["marksNs"]["committed"] + 1
        sender["attempts"][5][2] = "pulse"
        observer["received"].append([6, "A", 8])
        observer["count"] += 1
        result = self.check(sender, observer, "INCONCLUSIVE")
        self.assertEqual(result["gaps"], ["no attempts committed"])

    def test_exact_boundary_and_in_flight(self):
        sender, observer = fixture("activation")
        # A delayed receipt belongs to the pre-commit send, not its receiver time.
        observer["received"].append(observer["received"].pop(3))
        result = self.check(sender, observer, "PASS")
        self.assertEqual(result["windows"]["requested"]["deliveredBytes"], 8)
        sender["attempts"][3][1] = sender["marksNs"]["committed"]
        result = self.check(sender, observer, "FAIL")
        self.assertEqual(result["windows"]["committed"]["deliveredBytes"], 8)

    def test_no_positive_control_even_when_sender_ran(self):
        sender, observer = fixture("upgrade-standby")
        observer["received"].pop(2)
        observer["count"] -= 1
        self.assertIn("missing positive control prepare", self.check(sender, observer, "INCONCLUSIVE")["gaps"])

    def test_partial_prohibited_delivery(self):
        for profile, phase in (("activation", "committed"), ("activation", "confirmed"),
                               ("upgrade-active", "refused"), ("upgrade-standby", "serviceStopped"),
                               ("upgrade-app", "rollback"), ("exit", "revoked")):
            sender, witness = fixture(profile)
            add_delivery(profile, witness, phase)
            witness["received"][-1][-1] = 3
            witness["drops"] = 1
            outcome = self.check(sender, witness, "FAIL")
            self.assertIn("prohibited delivery " + phase, outcome["failures"])
            self.assertEqual(outcome["windows"][phase]["partialBytes"], 3)
            self.assertEqual(outcome["windows"][phase]["deliveredBytes"], 0)
            witness["received"][-1][-1] = 0
            self.check(sender, witness, "INCONCLUSIVE")

    def test_failure_wins_over_loss(self):
        sender, observer = fixture("upgrade-app")
        add_delivery("upgrade-app", observer, "rollback")
        self.assertTrue(self.check(sender, dict(observer, drops=1), "FAIL")["gaps"])

    def test_exit_unproven(self):
        sender, observer = fixture("exit")
        for row in observer["received"]:
            if row[0] % 2 == 0:
                row[1] = "A"  # old connection remained pinned
        self.assertIn("business switch to B unproven", self.check(sender, observer, "INCONCLUSIVE")["gaps"])
        sender, observer = fixture("exit")
        for row in observer["received"]:
            if row[0] % 2:
                row[1] = "A"  # only business traffic used B
        self.check(sender, observer, "INCONCLUSIVE")
        del sender["marksNs"]["detected"]
        self.check(sender, observer, "INCONCLUSIVE")

    def test_exit_timing_and_wrong_recovery(self):
        sender, observer = fixture("exit")
        result = self.check(sender, observer, "PASS")
        self.assertEqual(result["metrics"], dict(detectionNs=1000, revokeNs=1000, stopNs=1000,
                                                 lastDeliveredSendAfterChangeNs=1100))
        observer["received"][-1][1] = "B"
        self.check(sender, observer, "FAIL")

    def test_cross_profile_and_untrusted_records(self):
        sender, observer = fixture("upgrade-standby")
        self.check(sender, observer, "INCONCLUSIVE", profile="upgrade-off")
        for patch in (dict(lane="6U"), dict(kind="fresh"), dict(count=True), dict(drops=False),
                      dict(count=500), dict(extra="PRIVATE"), dict(received=[[]])):
            with self.subTest(field=next(iter(patch))):
                result = self.check(sender, dict(observer, **patch), "INCONCLUSIVE")
                self.assertNotIn("PRIVATE", str(result))
        for index, value in enumerate((False, "PRIVATE", 999)):
            modified = deepcopy(observer)
            modified["received"][0][index] = value
            result = self.check(sender, modified, "INCONCLUSIVE")
            self.assertNotIn("PRIVATE", str(result))
        for index, value in enumerate((1, -1, "PRIVATE", True)):
            modified = deepcopy(sender)
            modified["attempts"][1][index] = value
            result = self.check(modified, observer, "INCONCLUSIVE")
            self.assertNotIn("PRIVATE", str(result))

    def test_duplicate_and_missing_receipt(self):
        sender, observer = fixture("upgrade-off")
        self.check(sender, dict(observer, received=observer["received"][:-1]), "INCONCLUSIVE")
        observer["received"][-1] = observer["received"][0]
        self.check(sender, observer, "INCONCLUSIVE")

    def test_one_missing_of_two_permitted_messages(self):
        sender, observer = fixture("upgrade-off")
        sender["attempts"].append([19, sender["marksNs"]["end"] - 1, "data", 8])
        self.check(sender, observer, "INCONCLUSIVE")

    def test_malformed_profile_or_record(self):
        sender, observer = fixture("exit")
        self.assertEqual(scorer.score_transition([], sender, observer)["verdict"], "INCONCLUSIVE")
        for wrong in (False, None, "invalid", {}, []):
            self.check(dict(sender, marksNs=wrong), observer, "INCONCLUSIVE")
            self.check(dict(sender, attempts=wrong), observer, "INCONCLUSIVE")
            self.check(sender, dict(observer, received=wrong), "INCONCLUSIVE")

    def test_bad_clock(self):
        for value in (True, -1, 0, "5000", 100_000):
            sender, observer = fixture("activation")
            sender["marksNs"]["committed"] = value
            self.check(sender, observer, "INCONCLUSIVE")

    def test_legacy_score_does_not_prove_short_windows(self):
        attempts = {lane: dict(requested=1, committed=2) for lane in scorer.LANES}
        activation = dict(existingPrefixAttempts=attempts, freshAttempts=deepcopy(attempts),
                          existing={"baseline": 4}, fresh={"baseline": 8})
        report = dict(verdict="PASS", observerDrops=0, activation=activation)
        self.assertEqual(scorer.activation_coverage(report)["verdict"], "PASS")
        for count in (True, "1", -1, 1.5):
            attempts["4U"]["requested"] = count
            self.assertEqual(scorer.activation_coverage(report)["verdict"], "INCONCLUSIVE")
        del attempts["4U"]["requested"]
        self.assertEqual(scorer.activation_coverage(report)["verdict"], "INCONCLUSIVE")
        activation["fresh"]["committed"] = 1
        self.assertEqual(scorer.activation_coverage(report)["verdict"], "FAIL")


if __name__ == "__main__":
    unittest.main(testRunner=unittest.TextTestRunner(stream=sys.stdout))
