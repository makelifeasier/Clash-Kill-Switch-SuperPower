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

    def test_stats(self):
        self.assertIsNone(rc.stats([None, None])["maximum"])
        self.assertIsNone(rc.stats(range(99))["p99"])
        self.assertEqual(rc.stats(range(100))["p99"], 98)


if __name__ == "__main__":
    unittest.main()
