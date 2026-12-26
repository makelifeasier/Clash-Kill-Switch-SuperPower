"""Offline controls only. All simulated observations live in disposable fixtures."""
import importlib.util
import json
from pathlib import Path
import sys
from tempfile import TemporaryDirectory
import unittest

spec = importlib.util.spec_from_file_location("review", Path(__file__).with_name("rc_review.py"))
rc = importlib.util.module_from_spec(spec)
spec.loader.exec_module(rc)
exit_case = rc.adjacent("rc1_exit_tests")
activation_case = rc.adjacent("test_activation")
upgrade_case = rc.adjacent("test_transitions")
IMAGE = "a"*64
SERVICE = "b"*64


def resources(end=4320):
    run = "1"*32
    yield dict(type="start", run=run, imageSha256=IMAGE, registeredImageSha256=SERVICE,
               durationSeconds=259200, intervalSeconds=60, processors=2, releaseEligible=False)
    for i in range(end+1):
        yield dict(type="sample", run=run, index=i, elapsedSeconds=i*60, kernel100ns=1200000*i,
                   user100ns=0, handles=34, privateBytes=65536, cpuPercent=0.1 if i else None,
                   imagePathVerified=True)
    yield dict(type="end", run=run, samples=end+1, elapsedSeconds=end*60, releaseEligible=False,
               imagePathVerified=True)


def perf():
    rows = []
    for mode in ("rule", "global"):
        for strict in (True, False):
            for i in range(5):
                row = dict(trial=f"{len(rows):016x}", mode=mode, strict=strict)
                for name in ("verge", "v190", "candidate"):
                    row[name] = dict(mbps=100, rttMs=10, idleCpu=0.02, idleSeconds=900, failures=0)
                rows.append(row)
    return dict(imageSha256=IMAGE, source="measured", sets=rows)


def upgrades():
    pairs = []
    for component in ("app", "core"):
        for state in ("active", "standby", "app", "off"):
            for lane in rc.transition.LANES:
                for kind in ("existing", "fresh"):
                    paused = state == "app" and component == "app"
                    profile = "upgrade-active" if paused else "upgrade-"+state
                    s, w = upgrade_case.fixture(profile)
                    for obj in (s, w):
                        obj.update(trial=f"{len(pairs):016x}", component=component, state=state,
                                   lane=lane, kind=kind, imageSha256=IMAGE, source="remote")
                    if state != "off":
                        w["received"] = [r for r in w["received"] if r[0] % 2]
                        w["count"] = len(w["received"])
                    pairs.append((s, w))
    return [s for s, _ in pairs], [w for _, w in reversed(pairs)]


def write(path, data):
    path.write_text(json.dumps(data), encoding="utf-8")


def fields(folder):
    folder.mkdir()
    for i, (name, cases) in enumerate(rc.FIELDS.items()):
        trial = f"{i:016x}"
        raw = folder/(name+".log")
        journal = []
        checks = {}
        for j, case in enumerate(cases.split()):
            ids = [f"{j*100+k:016x}" for k in range(rc.MINIMUM.get(case, 1))]
            checks[case] = dict(verdict="PASS", events=ids)
            journal.extend(json.dumps(dict(trial=trial, case=case, event=uid, imageSha256=IMAGE,
                                           verdict="PASS", observation={"fixture": True})) for uid in ids)
        raw.write_text("\n".join(journal), encoding="utf-8")
        write(folder/(name+".json"), dict(imageSha256=IMAGE, source="field", trial=trial, checks=checks,
                                            logSha256=rc.fingerprint(raw)))


class ReviewTests(unittest.TestCase):
    def setUp(self):
        self.temp = TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)

    def test_end_to_end_and_stale_inputs(self):
        pairs = [exit_case.capture(kind, lane) for lane in rc.transition.LANES for kind in ("fresh", "existing")]
        for i, side in enumerate(("sender", "witness")):
            (self.root/f"exit-{side}.json").write_text("\n".join(json.dumps(pair[i]) for pair in pairs), encoding="utf-8")
        senders, witnesses = activation_case.series()
        journals = [activation_case.journals(s, w) for s, w in zip(senders, reversed(witnesses))]
        for i, side in enumerate(("sender", "witness")):
            lines = (json.dumps(row) for trial in journals for row in trial[i])
            (self.root/f"activation-{side}.json").write_text("\n".join(lines), encoding="utf-8")
        for side, rows in zip(("sender", "witness"), upgrades()):
            write(self.root/f"upgrade-{side}.json", rows)
        (self.root/"service.jsonl").write_text("\n".join(map(json.dumps, resources())), encoding="utf-8")
        write(self.root/"performance.json", perf())
        fields(self.root/"field")
        result = rc.analyze(self.root, IMAGE, SERVICE)
        self.assertEqual(result["evidenceVerdict"], "PASS",
                         {k:v["verdict"] for k,v in result["sections"].items()})
        self.assertIs(result["releaseEligible"], False)
        self.assertEqual(rc.analyze(self.root, "c"*64, SERVICE)["evidenceVerdict"], "INCONCLUSIVE")
        self.assertEqual(rc.analyze(self.root, IMAGE, "c"*64)["evidenceVerdict"], "INCONCLUSIVE")
        write(self.root/"activation-sender.json", senders)
        write(self.root/"activation-witness.json", witnesses)
        self.assertEqual(rc.analyze(self.root, IMAGE, SERVICE)["sections"]["activation"]["verdict"], "INCONCLUSIVE")
        (self.root/"exit-witness.json").unlink()
        self.assertEqual(rc.analyze(self.root, IMAGE, SERVICE)["evidenceVerdict"], "INCONCLUSIVE")

    def test_protected_before_and_after(self):
        for i in (0, 8, 16):
            s, w = upgrades()
            x = w[-1-i]
            x["received"].append([2, "A", 1])
            x["drops"] = 1
            w.pop(0)
            self.assertEqual(rc.paired_upgrade(s, w, IMAGE)["verdict"], "FAIL")
        s, w = upgrades()
        w[-1]["source"] = "control"
        self.assertEqual(rc.paired_upgrade(s, w, IMAGE)["verdict"], "INCONCLUSIVE")

    def test_unpaired_and_repeated(self):
        s, w = upgrades()
        for bad in (s[:-1], s+s[:1], [None]+s):
            self.assertEqual(rc.paired_upgrade(bad, w, IMAGE)["verdict"], "INCONCLUSIVE")
        self.assertEqual(rc.paired_upgrade([], [], IMAGE)["verdict"], "INCONCLUSIVE")

    def test_field_counts_and_bound_logs(self):
        folder = self.root/"field"
        fields(folder)
        self.assertEqual(rc.field_review(folder, IMAGE, ["rule.normal"])["verdict"], "INCONCLUSIVE")
        path = folder/"hardware.json"
        doc = rc.read(path)
        doc["checks"]["wake"]["events"].pop()
        write(path, doc)
        self.assertEqual(rc.field_review(folder, IMAGE, [])["verdict"], "INCONCLUSIVE")
        doc["checks"]["wake"]["events"].append(doc["checks"]["wake"]["events"][0])
        write(path, doc)
        self.assertEqual(rc.field_review(folder, IMAGE, [])["verdict"], "INCONCLUSIVE")
        (folder/"strict.log").write_text("changed", encoding="utf-8")
        self.assertEqual(rc.field_review(folder, IMAGE, [])["checks"]["strict"], "INCONCLUSIVE")
        doc["checks"]["wake"]["verdict"] = "FAIL"
        write(path, doc)
        self.assertEqual(rc.analyze(self.root, IMAGE, SERVICE)["evidenceVerdict"], "FAIL")

    def test_event_journal_disagrees_with_summary(self):
        folder = self.root/"field"
        fields(folder)
        path, log = folder/"network.json", folder/"network.log"
        doc = rc.read(path)
        rows = log.read_text(encoding="utf-8").splitlines()
        failed = json.loads(rows[-1])
        for journal, expected in ((rows[:-1], "INCONCLUSIVE"), (rows + rows[:1], "INCONCLUSIVE"),
                                  (["bad"] + rows + [json.dumps(dict(failed, verdict="FAIL"))], "FAIL")):
            log.write_text("\n".join(journal), encoding="utf-8")
            doc["logSha256"] = rc.fingerprint(log)
            write(path, doc)
            self.assertEqual(rc.field_review(folder, IMAGE, [])["verdict"], expected)

    def test_unverified_real_process(self):
        data = list(resources())
        data[4]["imagePathVerified"] = data[-1]["imagePathVerified"] = False
        result = rc.metrics.service_trace(data, IMAGE, SERVICE)
        self.assertEqual(result["verdict"], "INCONCLUSIVE")
        self.assertEqual(result["cpuPercent"], .1)

    def test_spliced_or_truncated(self):
        self.assertEqual(rc.metrics.service_trace(resources(10), IMAGE, SERVICE)["verdict"], "INCONCLUSIVE")
        for field, bad in (("run", "2"*32), ("cpuPercent", 1), ("elapsedSeconds", 700),
                           ("index", False), ("kernel100ns", 0), ("handles", None)):
            data = list(resources(10))
            data[5][field] = bad
            with self.assertRaises(ValueError):
                rc.metrics.service_trace(data, IMAGE, SERVICE)
        data = list(resources(10))
        for bad in (data[:-1], data+data, data[:4]+data[5:]):
            with self.assertRaises(ValueError):
                rc.metrics.service_trace(bad, IMAGE, SERVICE)

    def test_budget_and_short_series(self):
        data = perf()
        for row in data["sets"][:5]:
            row["candidate"].update(idleCpu=0.52, mbps=95, rttMs=12)
        result = rc.metrics.performance(data, IMAGE)
        self.assertEqual(result["review"], ["rule.strict"])
        self.assertEqual(result["groups"]["rule.strict"]["throughputLossPercent"], 5)
        data["sets"].pop()
        self.assertEqual(rc.metrics.performance(data, IMAGE)["verdict"], "INCONCLUSIVE")
        data["sets"].append(data["sets"][0])
        with self.assertRaises(ValueError):
            rc.metrics.performance(data, IMAGE)

    def test_invalid_json(self):
        for content in ('{"a":true,"a":true}', '[NaN]', '[Infinity]'):
            with self.assertRaises(ValueError):
                rc.strict_json(content)


if __name__ == "__main__":
    unittest.main(testRunner=unittest.TextTestRunner(stream=sys.stdout))
