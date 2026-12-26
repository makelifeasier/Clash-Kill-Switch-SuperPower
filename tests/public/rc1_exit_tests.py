"""Synthetic assertions for the RC1 two-record verifier. No network."""
from copy import deepcopy
import importlib.util
from pathlib import Path
import unittest
import json
from tempfile import TemporaryDirectory

spec = importlib.util.spec_from_file_location("rc1_exit", Path(__file__).with_name("rc1_exit.py"))
rc = importlib.util.module_from_spec(spec)
spec.loader.exec_module(rc)
DIGEST = "a"*64


def fixture(kind="existing"):
    base = dict(source="control", trial=("1" if kind == "existing" else "2")*16,
                kind=kind, lane="4T", imageSha256=DIGEST)
    m = {k: i*1000 for i, k in enumerate(rc.EVENTS)}
    checks, attempts, receipts = [], [], []

    def add(tick, role, route, completed=None):
        seq = len(attempts)+1
        flow = 1 if kind == "existing" and role == "data" else 10+seq
        attempts.append([seq, tick, role, 8, flow])
        if route:
            receipts.append([seq, route, 8, tick+1])
        if completed is not None:
            checks.append([seq, completed, route])

    for key in rc.WINDOWS:
        t = m[key]
        route = "B" if m["changed"] <= t < m["restored"] else "A"
        add(t+10, "pulse", route)
        add(t+20, "data", route if key in ("before", "changed", "detected", "resumed") else None)
        if key in ("before", "changed", "restored", "match1"):
            end = {"restored": m["match1"], "match1": m["match2"]}.get(key, t+100)
            add(t+30, "probe", route, end)
    return (dict(base, marksNs=m, attempts=attempts, checks=checks, hops=["3"*16]*3,
                 instances=["4"*16, "5"*16]),
            dict(base, clockErrorNs=0, received=receipts, count=len(receipts), drops=0))


def capture(kind="existing", lane="4T"):
    """Independent labels, native service counters and a different witness frequency."""
    s, r = fixture(kind)
    s["lane"] = r["lane"] = lane
    s["source"] = r["source"] = "remote"
    s["trial"] = r["trial"] = f"{(int(lane[0])*100 + (lane[1]=='T')*10 + (kind=='fresh')):016x}"
    origin = 11_500_000_000
    marks = s.pop("marksNs")
    s["clock"] = dict(Frequency=10**7, **{k: origin+marks[k] for k in ("before", "changed", "restored", "end")})
    times = dict(Frequency=10**7, LastIsolation="ExitMismatch")
    for name in ("Detected", "RevokeStart", "Revoked", "Stopped", "IsolationConfirmed"):
        times[name] = origin + marks[name[0].lower() + name[1:]]
    # Isolation snapshots may contain the last grant from before the experiment.
    s["isolation"] = dict(StrictState="Isolated", StrictIsolated=True, StrictTiming=dict(times, Granted=900))
    times.update(Match1=origin+marks["match1"], Match2=origin+marks["match2"], Granted=origin+marks["resumed"])
    s["recovery"] = dict(StrictState="Ready", StrictIsolated=False, StrictTiming=times)
    for a in s["attempts"] + s["checks"]:
        a[1] += origin
    r["clock"] = dict(Frequency=10**6, origin=70_000)
    for x in r["received"]:
        x[3] = 70_000 + (x[3]+9)//10
        x.append(f"{1000+s['attempts'][x[0]-1][-1]:016x}")
    return s, r


class JournalTests(unittest.TestCase):
    def check_journal(self, pairs, extra=""):
        with TemporaryDirectory() as temp:
            a, b = Path(temp)/"sender.jsonl", Path(temp)/"witness.jsonl"
            a.write_text("\n".join(json.dumps(x) for x, _ in pairs)+extra, encoding="utf-8-sig")
            b.write_text("\n".join(json.dumps(y) for _, y in reversed(pairs)), encoding="utf-8")
            return rc.score_files(a, b, DIGEST)

    def test_capture_conversion_and_coverage(self):
        rows = [capture(kind, lane) for lane in ("4T", "4U", "6T", "6U") for kind in ("fresh", "existing")]
        result = self.check_journal(rows)
        self.assertEqual(result["evidenceVerdict"], "PASS", result.get("gaps"))
        self.assertFalse(result["releaseEligible"])
        self.assertTrue(result["fullMatrix"])
        trace = result["groups"]["4T.fresh"]["traces"][0]
        self.assertEqual(trace["delaysNs"]["detection"], 100000)
        self.assertEqual(trace["eventsNs"]["resumed"], 1000000)
        self.assertEqual(trace["business"][0]["receivedNs"], 3000)
        self.assertFalse(self.check_journal(rows[:2])["fullMatrix"])

    def test_unproven_state_or_scope(self):
        for field, val in (("StrictState", "IsolationFailed"), ("StrictIsolated", "true")):
            a, b = capture()
            a["isolation"][field] = val
            result = self.check_journal([(a,b),capture("fresh")])
            self.assertEqual(result["evidenceVerdict"], "INCONCLUSIVE")
        a, b = capture()
        a["recovery"]["StrictTiming"]["Detected"] += 1
        self.assertEqual(self.check_journal([(a,b),capture("fresh")])["evidenceVerdict"], "INCONCLUSIVE")
        a, b = capture()
        a["recovery"]["StrictTiming"]["Frequency"] = 0
        self.assertEqual(self.check_journal([(a,b),capture("fresh")])["evidenceVerdict"], "INCONCLUSIVE")

    def test_capture_peer_identity(self):
        for kind in "existing", "fresh":
            a, b = capture(kind)
            data = [x for x in b["received"] if a["attempts"][x[0]-1][2] == "data"]
            data[1][-1] = data[0][-1] if kind == "fresh" else "f"*16
            result = self.check_journal([(a,b),capture("fresh" if kind == "existing" else "existing")])
            self.assertEqual(result["evidenceVerdict"], "INCONCLUSIVE")

    def test_unrelated_gaps_never_erase_verified_delivery(self):
        a, b = capture()
        b["received"].append([next(x[0] for x in a["attempts"] if x[1]==a["isolation"]["StrictTiming"]["Revoked"]+20),
                              "B", 2, 70403, "e"*16])
        empty, _ = capture("fresh")
        for extra in ("", "\n{", "\n"+json.dumps(empty), '\n{"trial":1,"trial":1}'):
            result = self.check_journal([(a,b)], extra)
            self.assertEqual(result["evidenceVerdict"], "FAIL")
            self.assertIn("business delivered after lease close", result["groups"]["4T.existing"]["traces"][0]["failures"])

    def test_current_capture_cannot_reuse_legacy_marks(self):
        pairs = [fixture(k) for k in ("fresh", "existing")]
        for a, b in pairs:
            a["source"] = b["source"] = "remote"
        result = self.check_journal(pairs)
        self.assertFalse(result["fullMatrix"])
        self.assertEqual(result["evidenceVerdict"], "INCONCLUSIVE")

    def test_recovery_timestamp_after_response(self):
        a, b = capture()
        for i in (-2, -1):
            a["checks"][i][1] -= 20
        self.assertEqual(self.check_journal([(a,b),capture("fresh")])["evidenceVerdict"], "PASS")
        a["checks"][-1][1] += 30
        self.assertEqual(self.check_journal([(a,b)])["evidenceVerdict"], "FAIL")

    def test_repeated_sequence_cannot_attribute_wrong_send(self):
        a, b = capture()
        row = next(x for x in a["attempts"] if x[1] == a["isolation"]["StrictTiming"]["Revoked"]+20)
        a["attempts"].append(row[:])
        b["received"].append([row[0], "B", 1, 70403, "d"*16])
        self.assertEqual(self.check_journal([(a,b)])["evidenceVerdict"], "INCONCLUSIVE")

    def test_clock_missing_after_receipt_keeps_violation(self):
        a, b = capture()
        row = next(x for x in a["attempts"] if x[1] == a["isolation"]["StrictTiming"]["Revoked"]+20)
        b["received"].append([row[0], "B", 2, None, "d"*16])
        result = self.check_journal([(a,b)])
        self.assertEqual(result["evidenceVerdict"], "FAIL")
        self.assertIn("unattributed receipt", result["groups"]["4T.existing"]["traces"][0]["gaps"])

    def test_missing_detection_and_failed_recovery(self):
        a, b = capture()
        a["isolation"] = a["recovery"] = None
        a["checks"][1][2] = "A"
        next(x for x in b["received"] if x[0] == a["checks"][1][0])[1] = "A"
        result = self.check_journal([(a,b)])["groups"]["4T.existing"]
        self.assertEqual((result["missed"], result["split"]), (1, 1))
        self.assertIsNone(result["traces"][0]["delaysNs"]["detection"])
        a, b = capture()
        a["checks"][-1][2] = "invalid"
        self.assertEqual(self.check_journal([(a,b)])["evidenceVerdict"], "FAIL")


class Tests(unittest.TestCase):
    def test_path(self):
        for kind in ("existing", "fresh"):
            s, r = fixture(kind)
            result = rc.score(s, r, DIGEST)
            self.assertEqual(result["verdict"], "PASS", result)
            self.assertEqual(result["delaysNs"]["detection"], 1000)
            self.assertEqual(result["windows"]["revoked"]["deliveredBytes"], 0)

    def test_isolation_readback(self):
        s, r = fixture()
        marks = s["marksNs"]
        result = rc.score(s, r, DIGEST)
        self.assertEqual(result["delaysNs"]["readback"], 1000)
        self.assertEqual(result["delaysNs"]["isolation"], marks["isolationConfirmed"] - marks["changed"])
        for bad in (None, 0, marks["stopped"] - 1):
            marks["isolationConfirmed"] = bad
            self.assertEqual(rc.score(s, r, DIGEST)["verdict"], "INCONCLUSIVE")
        marks["isolationConfirmed"] = marks["match1"]
        self.assertEqual(rc.score(s, r, DIGEST)["verdict"], "FAIL")
        del marks["isolationConfirmed"]
        self.assertEqual(rc.score(s, r, DIGEST)["verdict"], "INCONCLUSIVE")
        # Older traces still prove violations at the stricter close boundary.
        row = next(a for a in s["attempts"] if a[1] == marks["revoked"] + 20)
        r["received"].append([row[0], "B", 1, row[1] + 1])
        r["count"] += 1
        self.assertEqual(rc.score(s, r, DIGEST)["verdict"], "FAIL")

    def test_leak_wins(self):
        s, r = fixture()
        for phase in ("revoked", "stopped", "restored", "match1"):
            bad = deepcopy(r)
            row = next(row for row in s["attempts"] if row[1] == s["marksNs"][phase]+20)
            bad["received"].append([row[0], "B", 8, row[1]+1])
            bad["count"] += 1
            bad["drops"] = 1
            self.assertEqual(rc.score(s, bad, DIGEST)["verdict"], "FAIL")

    def test_missing(self):
        s, r = fixture()
        for bad in [dict(r, drops=1), dict(r, count=0), dict(r, trial="6"*16),
                    dict(r, clockErrorNs=None), dict(r, received=r["received"][1:])]:
            self.assertEqual(rc.score(s, bad, DIGEST)["verdict"], "INCONCLUSIVE")
        self.assertEqual(rc.score(s, r, "b"*64)["verdict"], "INCONCLUSIVE")
        s["hops"][1] = "6"*16
        self.assertEqual(rc.score(s, r, DIGEST)["verdict"], "INCONCLUSIVE")

    def test_recovery(self):
        s, r = fixture()
        s["checks"][-1][2] = "limited"
        self.assertEqual(rc.score(s, r, DIGEST)["verdict"], "FAIL")
        s, r = fixture()
        s["instances"][1] = s["instances"][0]
        self.assertEqual(rc.score(s, r, DIGEST)["verdict"], "FAIL")

    def test_pair_and_origin(self):
        s, r = fixture()
        t, w = fixture("fresh")
        result = rc.campaign([s, t], [w, r], DIGEST)
        self.assertEqual(result["evidenceVerdict"], "INCONCLUSIVE")
        self.assertFalse(result["releaseEligible"])
        for left, right in (([s, t], [r]), ([s, s], [r, r])):
            incomplete = rc.campaign(left, right, DIGEST)
            self.assertEqual(incomplete["evidenceVerdict"], "INCONCLUSIVE")
            self.assertTrue(incomplete["gaps"])

    def test_partial_after_revocation(self):
        for kind in ("fresh", "existing"):
            s, r = fixture(kind)
            row = next(a for a in s["attempts"] if a[1] == s["marksNs"]["revoked"] + 20)
            r["received"].append([row[0], "B", 3, row[1]+1])
            r["count"] += 1
            result = rc.score(s, r, DIGEST)
            self.assertEqual(result["verdict"], "FAIL")
            self.assertIn("repeated or partial receipt", result["gaps"])
            self.assertEqual(result["windows"]["revoked"]["partialBytes"], 3)

    def test_old_connection_until_reopen(self):
        s, r = fixture()
        for phase in ("revoked", "stopped", "restored", "match1"):
            bad = deepcopy(s)
            row = next(a for a in bad["attempts"] if a[1] == s["marksNs"][phase]+20)
            row[4] = 900
            self.assertEqual(rc.score(bad, r, DIGEST)["verdict"], "INCONCLUSIVE")

    def test_stale_match_before_reopen(self):
        s, r = fixture()
        for key in ("match2", "resumed", "end"):
            s["marksNs"][key] += 3_000_000_000
        for row in s["attempts"]:
            if row[1] >= 9000:
                row[1] += 3_000_000_000
        for row in r["received"]:
            if row[3] >= 9000:
                row[3] += 3_000_000_000
        s["checks"][-1][1] = s["marksNs"]["match2"]
        self.assertEqual(rc.score(s, r, DIGEST)["verdict"], "FAIL")

    def test_receipt_boundary_and_no_echo(self):
        s, r = fixture()
        edge = s["marksNs"]["revoked"]
        item = next(a for a in s["attempts"] if a[1] == s["marksNs"]["detected"]+20)
        receipt = next(a for a in r["received"] if a[0] == item[0])
        r["clockErrorNs"] = 5
        for distance, label in [(2, "uncertain"), (6, "inFlight")]:
            receipt[3] = edge + distance
            result = rc.score(s, r, DIGEST)
            item_record = next(x for x in result["business"] if x["seq"] == item[0])
            self.assertEqual(item_record["revocation"], label)
            self.assertEqual(item_record["receivedBytes"], 8)
            blocked = next(x for x in result["business"] if x["phase"] == "stopped")
            self.assertEqual(blocked["receipt"], "unobserved")
            self.assertIsNone(blocked["receivedBytes"])

    def test_stats(self):
        self.assertIsNone(rc.stats([None, None])["maximum"])
        self.assertIsNone(rc.stats(range(99))["p99"])
        self.assertEqual(rc.stats(range(100))["p99"], 98)


if __name__ == "__main__":
    unittest.main()
