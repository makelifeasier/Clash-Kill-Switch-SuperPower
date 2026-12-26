"""Offline unit tests of attribution. No live evidence is produced or accepted here."""
import importlib.util
import json
import tempfile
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


_rc = importlib.util.spec_from_file_location("rc3", Path(__file__).resolve().with_name("rc3_activation.py"))
rc = importlib.util.module_from_spec(_rc)
_rc.loader.exec_module(rc)


# In-memory shape of the two records. The remote label is simulated only
# to exercise the qualified branch. No synthetic row is exported as evidence.
def event(i=1, resident=False, target="rule", load="idle", short=True):
    meta = dict(trial=f"{i:016x}", source="remote", resident=resident, load=load, target=target, imageSha256="a"*64)
    marks = {k: n*1000 for n, k in enumerate(rc.STAGES + ("end",))}
    attempts, receipts = [], []
    for n, channel in enumerate(rc.CHANNELS):
        for phase in rc.STAGES:
            if not short and phase in ("requested", "committed"):
                continue
            roles = ["data", "pulse"]
            if phase == "ready":
                roles.append("proxy")
                if target == "rule":
                    roles.append("direct")
            for j, role in enumerate(roles):
                seq = len(attempts) + 1
                tick = marks[phase]+j
                flow = f"{(n+1 if role == 'data' and channel.startswith('existing') else 100+seq):016x}"
                tag = f"{i:08x}{seq:08x}"
                delivered = role != "data" or phase == "before"
                attempts.append([seq, tick, channel, flow, role, 16, delivered, tag])
                if delivered:
                    receipts.append([seq, tag, tick+10, 16, role if role != "data" else "direct", flow])
    return dict(meta, marksNs=marks, attempts=attempts), dict(meta, drops=0, clockErrorNs=1,
                                                            received=receipts, count=len(receipts))


def series(short=10):
    cases = []
    for resident in False, True:
        for target in "rule", "global":
            for load, n in rc.LOADS.items():
                for _ in range(n):
                    cases.append(event(len(cases)+1, resident, target, load, len(cases) % 100 < short))
    return [p[0] for p in cases], [p[1] for p in reversed(cases)]


def journals(s, w, *, origin=2**54, hz=10**7):
    # Sender Stopwatch ticks and receiver times already mapped to sender nanoseconds.
    meta = {name: s[name] for name in rc.BIND}
    begin = dict(meta, op="begin", origin=origin, frequency=hz)
    sender = [dict(begin, side="sender")]
    witness = [dict(begin, side="witness")]
    sender.append(dict(op="activation-clock", trial=s["trial"], phase=5 if s["resident"] else 2,
                       request=origin+1000, commit=origin+2000, verified=origin+3000,
                       ready=origin+4000, frequency=hz, scenario="Resident" if s["resident"] else "Full"))
    for seq, tick, *args in s["attempts"]:
        sender.append(dict(op="attempt", trial=s["trial"], row=[seq, origin+tick, *args]))
    for seq, tag, tick, *args in w["received"]:
        witness.append(dict(op="receipt", trial=w["trial"], row=[seq, tag, tick*100, *args]))
    sender.append(dict(op="end", trial=s["trial"], count=len(s["attempts"]), drops=0, tick=origin+5000))
    witness.append(dict(op="end", trial=w["trial"], count=w["count"], drops=w["drops"],
                        clockErrorNs=1, observedUntilNs=501000))
    return sender, witness


class JournalTest(unittest.TestCase):
    digest = "a"*64

    def files(self, left, right):
        with tempfile.TemporaryDirectory() as folder:
            paths = [Path(folder)/name for name in ("sender.jsonl", "witness.jsonl")]
            for path, rows in zip(paths, (left, right)):
                body = rows if isinstance(rows, str) else "\n".join(json.dumps(r) for r in rows)
                path.write_text(body, encoding="utf-8-sig")
            return rc.score_files(*paths, self.digest)

    def test_live_journal_coverage(self):
        send, witness = series()
        left, right = [], []
        for s, w in zip(send, reversed(witness)):
            a, b = journals(s, w)
            left.extend(a)
            right.extend(b)
        result = self.files(left, right)
        self.assertEqual(result["evidenceVerdict"], "PASS")
        self.assertFalse(result["releaseEligible"])
        self.assertEqual(result["inputFormat"], "journal")
        self.assertEqual(len(result["senderSha256"]), 64)
        self.assertEqual(result["timingMs"]["ordinary.ready"]["p50"], .3)
        self.assertEqual(result["traces"][0]["channels"]["existing.4T"]["before"]["dataComplete"], 1)
        self.assertEqual(result["coverage"]["ordinary.fresh.4T.committed"]["attemptedWindows"], 10)

    def test_reject_unbound_and_legacy(self):
        a, b = journals(*event())
        for left, right in ((a[:2], b), (a[:-1], b), (a, b[:-1]), (a, b+b),
                            (a, json.dumps([event()[1]])), ([a[1]], [dict(op="activation-attempts")])):
            result = self.files(left, right)
            self.assertEqual(result["evidenceVerdict"], "INCONCLUSIVE")
            self.assertTrue(any("journal" in g or "format" in g or "legacy" in g for g in result["gaps"]))
        for index, key, bad in ((1, "phase", 5), (1, "verified", True), (1, "frequency", 999),
                                (-1, "count", 1), (-1, "drops", 1)):
            a, b = journals(*event())
            a[index][key] = bad
            self.assertIn("journal", " ".join(self.files(a, b)["gaps"]))
        for index, key, bad in ((0, "origin", 1), (0, "frequency", 1), (-1, "observedUntilNs", 500000)):
            a, b = journals(*event())
            b[index][key] = bad
            self.assertIn("journal", " ".join(self.files(a, b)["gaps"]))

    def test_failure_over_holes(self):
        s, w = event()
        a = next(a for a in s["attempts"] if a[1] == 2000)
        w["received"].append([a[0], a[-1], 2000, 7, "direct", a[3]])
        left, right = journals(s, w)
        for suffix in ('{"op":"end","op":"begin"}', '[]', '{'):
            result = self.files(left, "\n".join(map(json.dumps, right))+"\n"+suffix)
            self.assertEqual(result["evidenceVerdict"], "FAIL")
            self.assertIn("prohibited delivery fresh.4T.committed", result["failures"])
        result = self.files(left, right[:-1])
        self.assertEqual(result["evidenceVerdict"], "FAIL")
        self.assertIn("journal", " ".join(result["gaps"]))

    def test_array_reject_duplicate_keys_and_replay(self):
        s, w = event()
        result = self.files(json.dumps([s]).replace('"resident":', '"resident":true,"resident":'),
                            json.dumps([w]))
        self.assertEqual(result["evidenceVerdict"], "INCONCLUSIVE")
        self.assertIn("invalid JSON array", result["gaps"])
        result = rc.campaign([s, dict(s, trial="f"*16)], [w, dict(w, trial="f"*16)], self.digest)
        self.assertIn("replayed attempts", result["gaps"])


class CampaignTest(unittest.TestCase):
    digest = "a"*64

    def test_segment_counts(self):
        send, witness = series()
        result = rc.campaign(send, witness, self.digest)
        self.assertEqual(result["evidenceVerdict"], "PASS")
        self.assertFalse(result["releaseEligible"])
        self.assertEqual(len(result["coverage"]), 80)
        self.assertEqual(result["coverage"]["ordinary.existing.6U.committed"]["attemptedWindows"], 10)
        self.assertEqual(result["coverage"]["resident.fresh.4T.confirmed"]["attemptedWindows"], 100)
        self.assertIsNotNone(result["timingMs"]["resident.ready"]["p99"])
        self.assertIsNone(result["timingMs"]["resident.rule.idle.ready"]["p99"])
        self.assertEqual(result["traces"][15]["verdict"], "INCONCLUSIVE")

    def test_nine_short_windows_are_not_ten(self):
        send, witness = series(9)
        result = rc.campaign(send, witness, self.digest)
        self.assertEqual(result["evidenceVerdict"], "INCONCLUSIVE")
        self.assertEqual(len(result["gaps"]), 32)
        send[0]["trial"] = send[1]["trial"]
        self.assertIn("invalid or repeated trial", rc.campaign(send, witness, self.digest)["gaps"])

    def test_control_not_remote(self):
        s, w = event()
        s["source"] = w["source"] = "control"
        result = rc.campaign([s], [w], self.digest)
        self.assertIn("control source", result["gaps"])
        self.assertEqual(result["evidenceVerdict"], "INCONCLUSIVE")
        self.assertFalse(result["releaseEligible"])
        with self.assertRaises(ValueError):
            rc.score(s, w, "b"*64)

    def test_partial_and_clock_error(self):
        for phase in ("committed", "confirmed", "ready"):
            s, w = event()
            a = next(a for a in s["attempts"] if a[1] == s["marksNs"][phase])
            w["received"].append([a[0], a[7], a[1]+1, 4, "direct", a[3]])
            result = rc.score(s, w, self.digest)
            self.assertEqual(result["verdict"], "FAIL")
            self.assertIn("receiver gap", result["gaps"])
            self.assertEqual(result["channels"][a[2]][phase]["partialBytes"], 4)

    def test_before_commit_is_visible_even_on_loss(self):
        s, w = event()
        a = next(a for a in s["attempts"] if a[1] == s["marksNs"]["requested"])
        a[6] = True
        w["received"].append([a[0], a[-1], s["marksNs"]["committed"]+2, 16, "direct", a[3]])
        result = rc.campaign([s], [w], self.digest)
        self.assertEqual(result["risks"][0]["bytes"], 16)
        self.assertEqual(result["traces"][0]["channels"][a[2]]["requested"]["inFlightAtCommitted"], 16)
        self.assertFalse(result["failures"])

    def test_old_new_stream_and_positive_control(self):
        for kind in ("existing", "fresh"):
            s, w = event()
            a, b = [a for a in s["attempts"] if a[2] == kind+".4T" and a[4] == "data"][:2]
            b[3] = a[3] if kind == "fresh" else "f"*16
            self.assertEqual(rc.score(s, w, self.digest)["verdict"], "INCONCLUSIVE")
        s, w = event()
        w["received"].pop()
        w["count"] -= 1
        self.assertIn("missing ready control existing.6U", rc.score(s, w, self.digest)["gaps"])

    def test_bypass_and_unbound_tags(self):
        s, w = event(target="global")
        w["received"][-1][4] = "direct"
        self.assertIn("direct proxy bypass", rc.score(s, w, self.digest)["failures"])
        w["received"][-1][1] = "f"*16
        self.assertEqual(rc.score(s, w, self.digest)["verdict"], "INCONCLUSIVE")

    def test_witness_flow_and_risk(self):
        s, w = event()
        a = next(a for a in s["attempts"] if a[1] == 1000 and a[2] == "existing.4T")
        a[6] = True
        result = rc.campaign([s], [w], self.digest)
        self.assertEqual(result["risks"][0]["issuedBytes"], 16)
        self.assertEqual(result["risks"][0]["bytes"], 0)
        w["received"].append([a[0], a[7], 2000, 16, "direct", "e"*16])
        w["count"] += 1
        result = rc.score(s, w, self.digest)
        self.assertIn("witness old flow changed existing.4T", result["gaps"])
        self.assertEqual(result["channels"][a[2]]["requested"]["uncertainAtCommitted"], 16)
        s, w = event()
        w["received"][1][5] = w["received"][0][5]
        self.assertIn("witness flow reused fresh.4T", rc.score(s, w, self.digest)["gaps"])

    def test_missing_or_invalid_other_trial_does_not_clear_failure(self):
        s, w = event()
        a = next(a for a in s["attempts"] if a[1] == 3000)
        w["received"].append([a[0], a[7], 3000, 1, "direct", a[3]])
        b, c = event(2)
        c["imageSha256"] = "b"*64
        for peers in ([w, c], [w], [c, c, w]):
            result = rc.campaign([s, b], peers, self.digest)
            self.assertEqual(result["evidenceVerdict"], "FAIL")
            self.assertIn("prohibited delivery fresh.4T.confirmed", result["failures"])

    def test_identical_duplicate_never_disproves_delivery(self):
        s, w = event()
        a = next(a for a in s["attempts"] if a[1] == 4000)
        w["received"].append([a[0], a[-1], 4000, 1, "direct", a[3]])
        w["count"] += 1
        result = rc.campaign([s], [w, w], self.digest)
        self.assertIn("invalid or repeated trial", result["gaps"])
        self.assertEqual(result["evidenceVerdict"], "FAIL")
        self.assertEqual(result["coverage"]["ordinary.existing.6U.before"]["attemptedWindows"], 0)

    def test_control_does_not_contribute_coverage(self):
        s, w = event()
        s["source"] = w["source"] = "control"
        result = rc.campaign([s], [w], self.digest)
        self.assertTrue(all(not c["attemptedWindows"] for c in result["coverage"].values()))
        self.assertFalse(result["timingMs"])

    def test_bad_receiver_metadata_cannot_hide_positive_payload(self):
        s, w = event()
        a = next(a for a in s["attempts"] if a[1] == 2000)
        for arrival, route in ((None, "direct"), (2010, "bad")):
            w["received"].append([a[0], a[-1], arrival, 3, route, a[3]])
            result = rc.score(s, w, self.digest)
            self.assertIn("invalid receipt metadata", result["gaps"])
            self.assertIn("prohibited delivery fresh.4T.committed", result["failures"])
            w["received"].pop()

    def test_malformed_or_stale(self):
        for name in ("clockErrorNs", "count", "drops"):
            s, w = event()
            w[name] = False
            self.assertEqual(rc.score(s, w, self.digest)["verdict"], "INCONCLUSIVE")
        s, w = event()
        w["resident"] = 0
        with self.assertRaises(ValueError):
            rc.score(s, w, self.digest)
        s, w = event()
        s["marksNs"]["committed"] = -1
        with self.assertRaises(ValueError):
            rc.score(s, w, self.digest)


if __name__ == "__main__":
    unittest.main(testRunner=unittest.TextTestRunner(stream=sys.stdout))
