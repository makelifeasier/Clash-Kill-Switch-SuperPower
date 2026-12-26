"""Offline cross-check of RC evidence. This program never authorizes release or runs the installer."""
import argparse
from collections import Counter
from hashlib import sha256
import importlib.util
import json
from pathlib import Path
import re


def adjacent(name):
    path = Path(__file__).resolve().with_name(name + ".py")
    spec = importlib.util.spec_from_file_location(name, path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


exit_score = adjacent("rc1_exit")
activation = adjacent("rc3_activation")
transition = adjacent("transition_score")
metrics = adjacent("rc_metrics")
require = metrics.require
PASS, FAIL, GAP = "PASS", "FAIL", "INCONCLUSIVE"
INVALID = (ValueError, OSError, TypeError, KeyError, IndexError, OverflowError, RecursionError, AttributeError)
# Raw files are read again here, never trust a submitted PASS summary.
PAIRS = ("exit", "activation", "upgrade")
FIELDS = {
    "identity": "token access cache first-hop boot crash port revoke repair uninstall",
    "strict": "split timeout rate-limit invalid expiry recovery-drift revoke-failure",
    "recovery": "double-fault offline cancel repeat tray-unavailable explicit-release",
    "upgrade": "pause standby app off locked pending crash rollback retry core settings",
    "hardware": "wake wired-to-wifi wifi-to-wired reconnect multiple-nics usb dhcp ipv6 dual-stack",
    "network": "dns clock-forward clock-back verge-update http3-new http3-existing",
    "stability": "72h workloads leaks switching tun-repair observer-24h download",
}
MINIMUM = {"wake": 20, "wired-to-wifi": 15, "wifi-to-wired": 15}


def fingerprint(path):
    h = sha256()
    with path.open("rb") as f:
        for block in iter(lambda: f.read(1024*1024), b""):
            h.update(block)
    return h.hexdigest()


def strict_json(data):
    def unique(pairs):
        obj = dict(pairs)
        require(len(obj) == len(pairs), "duplicate key")
        return obj

    def invalid(_):
        raise ValueError("nonfinite")

    return json.loads(data, object_pairs_hook=unique, parse_constant=invalid)


def read(path):
    return strict_json(path.read_text(encoding="utf-8-sig"))


def verdict(rows):
    return FAIL if FAIL in rows else GAP if not rows or any(v != PASS for v in rows) else PASS


def paired_upgrade(senders, witnesses, digest):
    """Join by trial, never by file order. Preserve failures from intact pairs."""
    outcomes, coverage, traces = [], Counter(), []
    indices = []
    for records in senders, witnesses:
        require(isinstance(records, list), "expected array")
        rows = {}
        for item in records:
            if not isinstance(item, dict) or not exit_score.alias(item.get("trial")):
                outcomes.append(GAP)
                continue
            key = item["trial"]
            if key in rows:
                outcomes.append(GAP)
                rows[key] = None
            else:
                rows[key] = item
        indices.append(rows)
    left, right = indices
    for key in sorted(left.keys() | right.keys()):
        s, w = left.get(key), right.get(key)
        try:
            require(s and w and s["imageSha256"] == w["imageSha256"] == digest
                    and s["component"] == w["component"] and s["component"] in ("app", "core")
                    and s["source"] == w["source"] == "remote"
                    and s["state"] == w["state"] and s["state"] in ("active", "app", "standby", "off"),
                    "unbound maintenance")
            # A paused application upgrade must observe refusal and cancellation.
            allowed = {"active": ("upgrade-active",), "app": ("upgrade-active", "upgrade-app"),
                       "standby": ("upgrade-standby",), "off": ("upgrade-off",)}
            require(s["profile"] in allowed[s["state"]], "unexpected maintenance profile")
            meta = {"component", "state", "source", "imageSha256"}
            data = [{k: v for k, v in rec.items() if k not in meta} for rec in (s, w)]
            result = transition.score_transition(s["profile"], *data, protected_edges=True)
            outcome = result["verdict"]
            traces.append(dict(trial=key, verdict=outcome, failures=result["failures"], gaps=result["gaps"]))
            if outcome == PASS:
                coverage[".".join(s[k] for k in ("component", "state", "lane", "kind"))] += 1
            outcomes.append(outcome)
        except INVALID:
            outcomes.append(GAP)
    expected = {".".join((component, state, lane, kind)) for component in ("app", "core")
                for state in ("active", "app", "standby", "off")
                for lane in transition.LANES for kind in ("existing", "fresh")}
    missing = sorted(expected - coverage.keys())
    return dict(verdict=verdict(outcomes + ([GAP] if missing else [])), missing=missing,
                validGroups=len(coverage), traces=traces)


def field_review(folder, digest, warnings):
    """Check reviewed field reports and raw-log bindings. Human review of each finding remains necessary."""
    checks = {}
    inputs = {}
    for name, required in FIELDS.items():
        try:
            path = folder / (name + ".json")
            blob = path.read_bytes()
            inputs[name] = sha256(blob).hexdigest()
            doc = strict_json(blob.decode("utf-8-sig"))
            require(doc["imageSha256"] == digest and doc["source"] == "field"
                    and exit_score.alias(doc["trial"]), "wrong review")
            cases = set(required.split())
            if name == "stability" and warnings:
                cases.add("budget-retest")
            results = doc["checks"]
            require(isinstance(results, dict), "missing cases")
            if any(isinstance(value, dict) and value.get("verdict") == FAIL for value in results.values()):
                checks[name] = FAIL
                continue
            require(cases <= results.keys() and results, "incomplete field review")
            expected = set()
            seen = set()
            for case, value in results.items():
                ids = value["events"]
                require(value["verdict"] == PASS and isinstance(ids, list)
                        and len(ids) >= MINIMUM.get(case, 1) and all(map(exit_score.alias, ids))
                        and len(set(ids)) == len(ids) and not seen.intersection(ids), "event count")
                seen.update(ids)
                expected.update((case, uid) for uid in ids)
            raw = folder / (name + ".log")
            data = raw.read_bytes()
            require(sha256(data).hexdigest() == doc["logSha256"], "changed supporting log")
            inputs[name+".log"] = doc["logSha256"]
            # Match counts to the event journal. The observations themselves
            # still require manual review against the original system logs.
            pending = expected.copy()
            incomplete = False
            checks[name] = GAP
            for line in data.decode("utf-8-sig").splitlines():
                try:
                    event = strict_json(line)
                    require(event["trial"] == doc["trial"] and event["imageSha256"] == digest, "mixed events")
                    if event["verdict"] == FAIL:
                        checks[name] = FAIL
                        break
                    require(event["verdict"] == PASS and isinstance(event["observation"], dict)
                            and event["observation"], "empty observation")
                    pending.remove((event["case"], event["event"]))
                except INVALID:
                    incomplete = True
            else:
                if not pending and not incomplete:
                    checks[name] = PASS
        except INVALID:
            checks[name] = GAP
    return dict(verdict=verdict(list(checks.values())), checks=checks, files=inputs)


def analyze(root, digest, service):
    results, inputs = {}, {}

    def evaluate(name, files, run):
        try:
            paths = [root / file for file in files]
            hashes = {p.name: fingerprint(p) for p in paths}
            inputs.update(hashes)
            result = run(*paths)
            if hashes != {p.name: fingerprint(p) for p in paths}:
                result = dict(verdict=GAP, reason="input changed")
            results[name] = result
        except INVALID:
            results[name] = dict(verdict=GAP, reason="missing or invalid input")

    def score_pair(name, s, w):
        if name == "upgrade":
            return paired_upgrade(read(s), read(w), digest)
        module = exit_score if name == "exit" else activation
        report = module.score_files(s, w, digest)
        status = report["evidenceVerdict"]
        if status == PASS and (report["imageSha256"] != digest or
                               (name == "exit" and report.get("fullMatrix") is not True) or
                               (name == "activation" and report.get("inputFormat") != "journal")):
            status = GAP
        return dict(verdict=status, details=report)

    for name in PAIRS:
        evaluate(name, [name+"-sender.json", name+"-witness.json"], lambda s, w: score_pair(name, s, w))

    def samples(path):
        with path.open(encoding="utf-8-sig") as f:
            return metrics.service_trace(map(strict_json, f), digest, service)

    evaluate("service", ["service.jsonl"], samples)
    evaluate("performance", ["performance.json"], lambda path: metrics.performance(read(path), digest))
    results["field"] = field_review(root / "field", digest, results["performance"].get("review"))
    return dict(imageSha256=digest, serviceSha256=service, files=inputs, sections=results,
                evidenceVerdict=verdict([r["verdict"] for r in results.values()]), releaseEligible=False)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for key in ("installer", "service", "evidence", "output"):
        parser.add_argument("--"+key, type=Path, required=True)
    args = parser.parse_args()
    digest, service = fingerprint(args.installer), fingerprint(args.service)
    report = analyze(args.evidence, digest, service)
    require((digest, service) == (fingerprint(args.installer), fingerprint(args.service)), "binaries changed")
    data = json.dumps(report, indent=2, allow_nan=False)
    with args.output.open("x", encoding="utf-8") as f:
        f.write(data + "\n")
    print(report["evidenceVerdict"])
    return {PASS: 0, FAIL: 1, GAP: 2}[report["evidenceVerdict"]]


if __name__ == "__main__":
    raise SystemExit(main())
