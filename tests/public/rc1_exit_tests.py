"""Synthetic assertions for the RC1 two-record verifier. No network."""
from copy import deepcopy
import importlib.util
from pathlib import Path
import unittest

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
        with self.assertRaises(ValueError):
            rc.campaign([s, t], [r], DIGEST)
        with self.assertRaises(ValueError):
            rc.campaign([s, s], [r, r], DIGEST)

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
