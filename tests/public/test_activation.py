"""Offline unit tests of attribution. No live evidence is produced or accepted here."""
import importlib.util
import sys
import unittest
from pathlib import Path

_spec = importlib.util.spec_from_file_location("score", Path(__file__).resolve().with_name("score.py"))
score = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(score)


class ActivationTest(unittest.TestCase):
    def setUp(self):
        self.trial = "1234567890abcdef"
        self.clock = dict(op="activation-clock", phase=2, request=100, commit=110, verified=120, ready=200,
                          frequency=1000, trial=self.trial)
        self.fresh = [dict(op="activation-attempts", lane=i, count=5, faults=0, offline=0,
                           samples="7001@10,7002@105,7003@115,7004@120,7005@210,") for i in range(4)]
        self.existing = [dict(op="existing", lane=i, prefix="10,105,115,120", armedAttempts=3, attempts=7)
                         for i in range(4)]
        self.rows = [self.clock, dict(op="activation", verifiedMs=20)] + self.fresh + self.existing
        self.frames = [self.frame(i, 7001) for i in range(4)]
        self.streams = ["00:00:01 TCP CK" + lane + "base-1" for lane in ("4T", "4U", "6T", "6U")]
        self.failures, self.gaps = [], []

    def frame(self, lane, source):
        family, protocol = score.LANES[lane]
        return f"23:55:14 FRAME {self.trial} {lane+1} {family} {protocol} {source} 8140"

    def run_case(self, resident=False):
        def need(ok, label):
            if not ok:
                self.gaps.append(label)

        def reject(bad, label):
            if bad:
                self.failures.append(label)

        summary = {}
        raw = "\n".join(self.frames+self.streams)
        score.check_activation(self.rows, raw, summary, need, reject, resident=resident)
        return summary.get("activation")

    def test_sender_clock_only(self):
        self.frames += [self.frame(1, 7002), self.frame(1, 7003)]
        self.streams += ["00:00:02 TCP CK4Tstart-2", "00:00:03 UDP CK6Ustart-3"]
        result = self.run_case()
        self.assertFalse(self.gaps or self.failures)
        for name in ("existing", "fresh"):
            self.assertEqual(result[name], dict(baseline=4, requested=1, committed=1))
        self.assertEqual((result["commitMs"], result["verifiedMs"], result["readyMs"]), (10, 20, 100))

    def test_exact_boundary(self):
        self.streams.append("00:00:01 TCP CK4Tstart-4")
        self.frames += [self.frame(1, 7004), self.frame(2, 7005)]
        self.run_case()
        self.assertEqual(len(self.failures), 3)
        self.assertFalse(self.gaps)

    def test_gaps_do_not_hide_delivery(self):
        self.existing[0]["prefix"] = ""
        self.frames.append(self.frame(0, 7004))
        self.run_case()
        self.assertTrue(self.gaps and self.failures)

    def test_unknown_source_port(self):
        self.frames.append(self.frame(0, 9000))
        self.run_case()
        self.assertTrue(self.gaps)

    def test_reused_port(self):
        self.fresh[0]["samples"] = self.fresh[0]["samples"].replace("7004@", "7001@")
        self.run_case()
        self.assertTrue(self.gaps)
        self.assertFalse(self.failures)

    def test_missing_sequence(self):
        self.streams.append("00:00:03 UDP CK6Ustart-44")
        self.run_case()
        self.assertTrue(self.gaps)

    def test_truncated_prefix(self):
        self.existing[2]["prefix"] = "10,105,115"
        self.run_case()
        self.assertTrue(self.gaps)

    def test_wrong_order(self):
        self.clock["verified"] = 108
        self.assertIsNone(self.run_case())
        self.assertTrue(self.gaps)

    def test_duplicate_clock(self):
        self.rows.append(self.clock.copy())
        self.assertIsNone(self.run_case())
        self.assertTrue(self.gaps)

    def test_dropped_control(self):
        self.streams.pop()
        self.frames.pop(0)
        self.run_case()
        self.assertEqual(len(self.gaps), 2)

    def test_mixed_trials(self):
        self.frames[0] = self.frames[0].replace(self.trial, "aaaaaaaaaaaaaaaa")
        self.run_case()
        self.assertTrue(self.gaps)

    def test_no_post_control_attempts(self):
        self.fresh[1]["samples"] = self.fresh[1]["samples"].replace("@210", "@130")
        self.run_case()
        self.assertTrue(self.gaps)

    def test_silent_during_handoff(self):
        self.fresh[2]["samples"] = self.fresh[2]["samples"].replace("@120", "@119")
        result = self.run_case()
        self.assertTrue(self.gaps)
        self.assertNotIn("confirmed", result["freshAttempts"]["6T"])

    def test_resident_initial_control(self):
        self.clock["phase"] = 5
        self.rows = [self.clock] + self.fresh
        self.streams = []
        self.frames = [s.replace("8140", "8105") for s in self.frames]
        result = self.run_case(resident=True)
        self.assertEqual(result["fresh"], dict(baseline=4))
        self.assertIsNone(result["existing"])
        self.assertFalse(self.gaps or self.failures)
        self.frames.append(self.frame(3, 7005).replace("8140", "8105"))
        self.run_case(resident=True)
        self.assertEqual(len(self.failures), 1)


if __name__ == "__main__":
    unittest.main(testRunner=unittest.TextTestRunner(stream=sys.stdout))
