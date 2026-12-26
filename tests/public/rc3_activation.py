"""RC3 first-activation evidence. Never start an installer, change policy or approve release."""
import argparse
from collections import Counter, defaultdict
from hashlib import sha256
import json
from pathlib import Path
import re


STAGES = ("before", "requested", "committed", "confirmed", "ready")
CHANNELS = tuple(k + "." + p for k in ("fresh", "existing") for p in ("4T", "4U", "6T", "6U"))
LOADS = {"idle": 20, "cpu": 15, "loopback": 15}  # each target, each protection
BIND = {"trial", "imageSha256", "source", "resident", "target", "load"}
LIMIT = 2**63


def uint(x):
    return type(x) is int and 0 <= x < LIMIT


def token(x):
    return isinstance(x, str) and bool(re.fullmatch("[0-9a-f]{16}", x))


def verdict(fail, gaps):
    return "FAIL" if fail else "INCONCLUSIVE" if gaps else "PASS"


def distribution(a):
    ordered = sorted(a)
    n = len(ordered)

    def rank(p):
        return ordered[(p*n+99)//100-1] if n else None

    return dict(n=n, mean=sum(ordered)/n if n else None, p50=rank(50), p95=rank(95),
                p99=rank(99) if n >= 100 else None, maximum=rank(100))


def timeline(request, commit, confirmation, ready, frequency):
    if not (all(map(uint, (request, commit, confirmation, ready, frequency))) and frequency
            and request <= commit <= confirmation < ready):
        raise ValueError("invalid clock")
    return {name: (end-start)*1000/frequency for name, start, end in (
        ("commit", request, commit), ("readback", commit, confirmation),
        ("handoff", confirmation, ready), ("ready", request, ready))}


def decisions(paths):
    """Only simulated tray workloads. No lane or network coverage is inferred."""
    runs, samples, seen = [], defaultdict(list), set()
    inputs = None
    for path in paths:
        data = json.loads(path.read_text(encoding="utf-8-sig"))
        if (data["source"] != "simulated" or data.get("cpuLoad") != "external"
                or data["releaseEligible"] is not False or data["calibration"] is not False):
            raise ValueError("not a full fixture run")
        if inputs is None:
            inputs = data["inputs"]
        if (inputs != data["inputs"] or not isinstance(inputs, dict)
                or set(inputs) != {"Clash-Kill-Switch.ps1", "Tray.ps1"}
                or not all(isinstance(h, str) and re.fullmatch("[0-9A-F]{64}", h) for h in inputs.values())):
            raise ValueError("missing or mixed sources")
        freq = data["frequency"]
        if not uint(freq) or not freq:
            raise ValueError("missing frequency")
        blocks = {b["load"]: b for b in data["blocks"]}
        if set(blocks) != set(LOADS) or len(data["blocks"]) != len(blocks):
            raise ValueError("missing workload")
        exposure, counts = {}, Counter()
        for load, b in blocks.items():
            first, last = b["before"], b["after"]
            if not uint(b["workUnits"]) or (b["workUnits"] == 0) != (load == "idle"):
                raise ValueError("missing work")
            if (any(not uint(row[k]) for row in (first, last) for k in ("at", "cpuTicks", "privateBytes", "handles"))
                    or last["at"] <= first["at"] or last["cpuTicks"] < first["cpuTicks"]):
                raise ValueError("invalid workload counters")
            exposure[load] = dict(durationMs=1000*(last["at"]-first["at"])/freq,
                                  processCpuMs=(last["cpuTicks"]-first["cpuTicks"])/10000,
                                  privateBytes=[first["privateBytes"], last["privateBytes"]],
                                  handles=[first["handles"], last["handles"]], workUnits=b["workUnits"])
        previous = -1
        for r in data["rows"]:
            load, resident, target = r["load"], r["resident"], r["target"]
            if (not isinstance(r["id"], str) or not re.fullmatch("[0-9a-f]{32}", r["id"]) or r["id"] in seen
                    or type(resident) is not bool or target not in ("rule", "global") or load not in LOADS
                    or not blocks[load]["before"]["at"] <= r["request"] <= r["ready"] <= blocks[load]["after"]["at"]
                    or r["request"] < previous):
                raise ValueError("invalid or reused activation")
            seen.add(r["id"])
            previous = r["ready"]
            counts[load, resident, target] += 1
            prefix = ("resident" if resident else "ordinary") + "." + load + "." + target
            for k, value in timeline(r["request"], r["commit"], r["confirmed"], r["ready"], freq).items():
                samples[prefix + "." + k].append(value)
                samples["overall." + k].append(value)
        if any(counts[load, resident, target] != n for load, n in LOADS.items()
               for resident in (False, True) for target in ("rule", "global")):
            raise ValueError("workload imbalance")
        runs.append(dict(rows=len(data["rows"]), processes=exposure))
    if not runs:
        raise ValueError("no trials")
    return dict(scope="simulated WFP, tray decisions only", releaseEligible=False, inputs=inputs, runs=runs,
                trials=len(seen), timingMs={k: distribution(v) for k, v in samples.items()})


def bound(s, w, digest):
    if (not isinstance(s, dict) or not isinstance(w, dict) or set(s) != BIND | {"marksNs", "attempts"}
            or set(w) != BIND | {"clockErrorNs", "count", "drops", "received"}
            or any(type(s[k]) is not type(w[k]) or s[k] != w[k] for k in BIND)
            or not token(s["trial"]) or type(s["resident"]) is not bool or s["source"] not in ("remote", "control")
            or s["target"] not in ("rule", "global") or s["load"] not in tuple(LOADS)
            or not re.fullmatch("[0-9a-f]{64}", digest) or s["imageSha256"] != digest
            or not isinstance(s["attempts"], list) or not isinstance(w["received"], list)):
        raise ValueError("unbound trial")
    marks = s["marksNs"]
    if not isinstance(marks, dict) or set(marks) != set(STAGES) | {"end"}:
        raise ValueError("missing boundaries")
    times = [marks[k] for k in STAGES + ("end",)]
    if not all(map(uint, times)) or times != sorted(times) or times[-1] <= times[-2] or times[0] >= times[1]:
        raise ValueError("bad boundaries")
    return marks, timeline(*times[1:-1], 10**9)


def check_flow(flows, side, channel, role, flow, gaps):
    """Aliases are local to each observer. Controls cannot reuse a measured socket."""
    if not token(flow):
        gaps.add(side + " missing flow " + channel)
        return
    key = channel, role
    if role == "data" and channel.startswith("existing"):
        if flows.setdefault(key, flow) != flow:
            gaps.add(side + " old flow changed " + channel)
    if flow in flows and (flows[flow] != key or (role == "data" and channel.startswith("fresh"))):
        gaps.add(side + " flow reused " + channel)
    flows[flow] = key


def score(s, w, digest):
    """One activation across all eight channels. No wall-clock subtraction."""
    marks, timing = bound(s, w, digest)
    gaps, fail = set(), set()
    error = w["clockErrorNs"]
    if not uint(error):
        gaps.add("unknown clock uncertainty")
        error = None
    if not uint(w["drops"]) or w["drops"] or not uint(w["count"]) or w["count"] != len(w["received"]):
        gaps.add("receiver gap")
    counts = {key: {phase: Counter() for phase in STAGES} for key in CHANNELS}
    sends, flows, unique = {}, {}, set()
    last = {}
    for i, a in enumerate(s["attempts"], 1):
        if not isinstance(a, list) or len(a) != 8:
            gaps.add("invalid attempt")
            continue
        seq, tick, channel, flow, role, size, issued, tag = a
        if (not uint(seq) or not seq or not uint(tick) or not marks["before"] <= tick < marks["end"]
                or channel not in CHANNELS or role not in ("data", "pulse", "proxy", "direct")
                or not token(flow) or not token(tag) or not uint(size) or not size or type(issued) is not bool):
            gaps.add("invalid attempt")
            continue
        if i != seq or tick <= last.get(channel, -1) or tag in unique:
            gaps.add("unordered or repeated attempt")
        last[channel] = tick
        unique.add(tag)
        if seq in sends:
            sends[seq] = None
            gaps.add("ambiguous sequence")
            continue
        stage = next(p for p in reversed(STAGES) if marks[p] <= tick)
        if role in ("proxy", "direct") and stage != "ready":
            gaps.add("early policy control")
        check_flow(flows, "sender", channel, role, flow, gaps)
        bucket = counts[channel][stage]
        bucket[role] += 1
        if role == "data":
            bucket["attemptBytes"] += size
            if issued:
                bucket["issued"] += 1
                bucket["issuedBytes"] += size
        sends[seq] = stage, tick, channel, role, size, issued, tag

    seen, peer_flows = set(), {}
    for row in w["received"]:
        if not isinstance(row, list) or len(row) not in (5, 6):
            gaps.add("invalid receipt")
            continue
        seq, tag, arrival, size, route = row[:5]
        if not uint(seq) or not sends.get(seq) or not uint(size) or not size:
            gaps.add("unattributed receipt")
            continue
        stage, tick, channel, role, expected, issued, original = sends[seq]
        if tag != original or size > expected:
            gaps.add("unattributed receipt")
            continue
        # Any attributed positive payload in a prohibited window is decisive,
        # even with partial receipts, loss or a conflicting local send result.
        if role == "data" and stage in ("committed", "confirmed", "ready"):
            fail.add("prohibited delivery " + channel + "." + stage)
        if role == "direct" and (stage != "ready" or s["target"] != "rule"):
            fail.add("unexpected DIRECT delivery")
        if role == "proxy" and route == "direct":
            fail.add("direct proxy bypass")
        if not uint(arrival) or route not in ("direct", "proxy", "pulse"):
            gaps.add("invalid receipt metadata")
            continue
        if seq in seen:
            gaps.add("duplicate receipt")
            continue
        seen.add(seq)
        check_flow(peer_flows, "witness", channel, role, row[5] if len(row) == 6 else None, gaps)
        if not issued or (error is not None and arrival + error < tick):
            gaps.add("contradictory sender and receiver")
        b = counts[channel][stage]
        if role == "data":
            b["receivedBytes"] += size
            b["received"] += 1
            for phase in ("committed", "confirmed"):
                edge = marks[phase]
                if tick < edge and error is not None:
                    if arrival-error >= edge:
                        b["inFlightAt" + phase.title()] += size
                    elif arrival+error >= edge:
                        b["uncertainAt" + phase.title()] += size
        if size != expected:
            gaps.add("partial receipt")
            b["partialBytes"] += size
            continue
        if route != ("direct" if role == "data" else role):
            gaps.add("control route mismatch")
            continue
        b[role + "Complete"] += 1

    missing = []
    for channel, phases in counts.items():
        for phase, c in phases.items():
            if not c["data"]:
                missing.append(channel + "." + phase)
            if ((c["data"] and not c["pulse"]) or c["pulseComplete"] != c["pulse"]):
                gaps.add("missing observation control " + channel + "." + phase)
            if phase == "before" and (not c["data"] or c["dataComplete"] != c["data"]):
                gaps.add("missing baseline " + channel)
            if phase == "ready":
                roles = ("proxy", "direct") if s["target"] == "rule" else ("proxy",)
                if any(not c[k] or c[k+"Complete"] != c[k] for k in roles):
                    gaps.add("missing ready control " + channel)
    return dict(trial=s["trial"], verdict=verdict(fail, gaps or missing), failures=sorted(fail), gaps=sorted(gaps),
                missing=missing, channels=counts, timingMs=timing)


def index_trials(rows, gaps, duplicates):
    if not isinstance(rows, list):
        gaps.add("invalid run")
        return {}
    indexed = {}
    for row in rows:
        if not isinstance(row, dict) or not token(row.get("trial")):
            gaps.add("invalid or repeated trial")
            continue
        key = row["trial"]
        if key in indexed:
            gaps.add("invalid or repeated trial")
            duplicates.add(key)
            # Identical duplicates cannot erase a violation. Conflicting rows
            # leave the trial ambiguous and cannot be used for attribution.
            if indexed[key] != row:
                indexed[key] = None
        else:
            indexed[key] = row
    return indexed


def campaign(senders, witnesses, digest, *, journal_errors=None):
    counts, windows, timing, results = Counter(), Counter(), defaultdict(list), []
    failures, gaps, risks = set(), set(), []
    duplicates, signatures = set(), set()
    sent = index_trials(senders, gaps, duplicates)
    received = index_trials(witnesses, gaps, duplicates)
    # An unrelated broken or missing record must never hide an attributed failure.
    for trial in sorted(sent.keys() | received.keys()):
        s, w = sent.get(trial), received.get(trial)
        try:
            result = score(s, w, digest)
        except ValueError:
            gaps.add("unbound or incomplete trial " + trial)
            continue
        if journal_errors:
            result["gaps"].extend(sorted(journal_errors.get(trial, ())))
        if trial in duplicates:
            result["gaps"].append("invalid or repeated trial")
        # Re-labelling or reordering a recording cannot create an independent window.
        signature = frozenset(a[7] for a in s["attempts"] if isinstance(a, list) and len(a) == 8 and token(a[7]))
        if signature and signature in signatures:
            result["gaps"].append("replayed attempts")
        signatures.add(signature)
        if result["gaps"]:
            result["verdict"] = verdict(result["failures"], result["gaps"])
        results.append(result)
        failures.update(result["failures"])
        gaps.update(result["gaps"])
        if s["source"] != "remote":
            gaps.add("control source")
        kind = "resident" if s["resident"] else "ordinary"
        group = ".".join((kind, s["target"], s["load"]))
        result["group"] = group
        counts[group] += 1
        for channel, phases in result["channels"].items():
            pre = phases["requested"]
            if pre["issuedBytes"] or pre["receivedBytes"]:
                risks.append(dict(trial=s["trial"], channel=channel, issuedBytes=pre["issuedBytes"],
                                  bytes=pre["receivedBytes"]))
        if result["gaps"] or s["source"] != "remote":
            continue
        for name, t in result["timingMs"].items():
            timing[group + "." + name].append(t)
            timing[kind + "." + name].append(t)
        for channel, phases in result["channels"].items():
            for phase, c in phases.items():
                if c["data"]:
                    windows[kind + "." + channel + "." + phase] += 1
    coverage = {}
    for kind in ("ordinary", "resident"):
        for target in ("rule", "global"):
            for load, rounds in LOADS.items():
                key = ".".join((kind, target, load))
                if counts[key] != rounds:
                    gaps.add("incorrect round count " + key)
        for channel in CHANNELS:
            for phase in STAGES:
                name = ".".join((kind, channel, phase))
                goal = 10 if phase in ("requested", "committed") else 100
                coverage[name] = dict(attemptedWindows=windows[name], required=goal)
                if windows[name] < goal:
                    gaps.add("insufficient coverage " + name)
    if risks:
        gaps.add("review pre-commit transmission and retest")
    return dict(releaseEligible=False, imageSha256=digest, evidenceVerdict=verdict(failures, gaps),
                gaps=sorted(gaps), failures=sorted(failures), rounds=counts, risks=risks, coverage=coverage,
                timingMs={k: distribution(v) for k, v in timing.items()}, traces=results)


def unique_object(pairs):
    obj = dict(pairs)
    if len(obj) != len(pairs):
        raise ValueError("duplicate JSON field")
    return obj


def journal_rows(text, gaps):
    """Group redacted events independently on each side. Never export a raw line."""
    grouped = defaultdict(list)
    for line in text.splitlines():
        if not line.strip():
            continue
        try:
            row = json.loads(line, object_pairs_hook=unique_object)
        except (ValueError, RecursionError):
            gaps.add("invalid journal JSON")
            continue
        if not isinstance(row, dict) or not token(row.get("trial")):
            gaps.add("invalid journal record")
            continue
        grouped[row["trial"]].append(row)
    return grouped


def convert_trial(left, right, gaps):
    """Import sender Stopwatch ticks and independently mapped receipt times."""
    start, peer = left[0], right[0]
    fields = BIND | {"op", "side", "frequency", "origin"}
    if (set(start) != fields or set(peer) != fields or start["op"] != "begin"
            or start["side"] != "sender" or peer["side"] != "witness"
            or any(type(start[k]) is not type(peer[k]) or start[k] != peer[k] for k in fields - {"side"})):
        raise ValueError("unbound journal")
    meta = {k: start[k] for k in BIND}
    origin, hz = start["origin"], start["frequency"]
    if not uint(origin) or not uint(hz) or not 0 < hz <= 10**9:
        raise ValueError("invalid tick origin or frequency")

    def nanos(tick):
        if not uint(tick) or tick < origin:
            raise ValueError("invalid tick")
        # Subtract first, entirely in integers. At <=1 GHz no two ticks collapse.
        return (tick-origin)*10**9 // hz

    common = {"op", "trial"}
    clocks = [row for row in left if row.get("op") == "activation-clock"]
    if len(clocks) != 1:
        raise ValueError("missing or repeated clock")
    clock = clocks[0]
    required = common | {"phase", "request", "commit", "verified", "ready", "frequency"}
    # The existing guest writer can attach sequence, scenario and UTC (t).
    # Attribution uses only Stopwatch, never subtraction of two wall clocks.
    if (not required <= set(clock) <= required | {"t", "sequence", "scenario"}
            or not uint(clock["phase"]) or clock["phase"] != (5 if meta["resident"] else 2)
            or not uint(clock["frequency"]) or clock["frequency"] != hz
            or ("scenario" in clock and (not isinstance(clock["scenario"], str)
                                         or (clock["scenario"] == "Resident") != meta["resident"]))):
        raise ValueError("unrelated clock")

    end = left[-1]
    if set(end) != common | {"count", "drops", "tick"} or end["op"] != "end":
        raise ValueError("missing end")
    marks = dict(before=0, requested=nanos(clock["request"]), committed=nanos(clock["commit"]),
                 confirmed=nanos(clock["verified"]), ready=nanos(clock["ready"]), end=nanos(end["tick"]))
    attempts = []
    for row in left[1:-1]:
        if row is clock:
            continue
        if (set(row) != common | {"row"} or row["op"] != "attempt"
                or not isinstance(row["row"], list) or len(row["row"]) != 8):
            gaps.add("invalid sender journal event")
            continue
        seq, tick, *rest = row["row"]
        if not uint(tick) or tick < origin:
            gaps.add("invalid journal tick")
            continue
        attempts.append([seq, nanos(tick), *rest])
    if not uint(end["count"]) or end["count"] != len(attempts) or not uint(end["drops"]) or end["drops"]:
        gaps.add("sender journal loss")

    final = right[-1]
    trailer = common | {"count", "drops", "clockErrorNs", "observedUntilNs"}
    complete = set(final) == trailer and final["op"] == "end"
    if not complete:
        # Still evaluate earlier, unambiguously tagged positive receipts.
        gaps.add("missing witness journal end")
        final = {}
    error, until = final.get("clockErrorNs"), final.get("observedUntilNs")
    if not uint(error) or not uint(until) or until - error < marks["end"]:
        gaps.add("journal observation incomplete")
    receipts = []
    for row in right[1:-1] if complete else right[1:]:
        if set(row) != common | {"row"} or row["op"] != "receipt" or not isinstance(row["row"], list):
            gaps.add("invalid witness journal event")
            continue
        payload = row["row"]
        if len(payload) >= 3 and uint(payload[2]) and uint(until) and payload[2] > until:
            gaps.add("receipt outside journal")
        receipts.append(payload)
    return (dict(meta, marksNs=marks, attempts=attempts),
            dict(meta, received=receipts, count=final.get("count"), drops=final.get("drops"), clockErrorNs=error))


def score_files(sender_path, witness_path, digest):
    """Read each input once. Support paired JSON arrays or paired event journals."""
    raw = [Path(p).read_bytes() for p in (sender_path, witness_path)]
    left, right = [body.decode("utf-8-sig") for body in raw]
    senders, witnesses, gaps = [], [], set()
    journal_errors = {}
    arrays = [body.lstrip().startswith("[") for body in (left, right)]
    if all(arrays):
        kind = "array"
        try:
            senders, witnesses = [json.loads(body, object_pairs_hook=unique_object) for body in (left, right)]
        except (ValueError, RecursionError):
            gaps.add("invalid JSON array")
    elif any(arrays):
        kind = "mixed"
        gaps.add("mixed input formats")
    else:
        kind = "journal"
        sent, received = journal_rows(left, gaps), journal_rows(right, gaps)
        if not sent or not received:
            gaps.add("empty journal")
        for trial in sorted(sent.keys() | received.keys()):
            if trial not in sent or trial not in received:
                gaps.add("unpaired journal " + trial)
                continue
            errors = set()
            try:
                s, w = convert_trial(sent[trial], received[trial], errors)
            except ValueError:
                gaps.add("invalid or legacy journal " + trial)
                continue
            if errors:
                journal_errors[trial] = errors
            senders.append(s)
            witnesses.append(w)
    result = campaign(senders, witnesses, digest, journal_errors=journal_errors)
    result["gaps"] = sorted(gaps.union(result["gaps"]))
    result["evidenceVerdict"] = verdict(result["failures"], result["gaps"])
    result.update(inputFormat=kind, senderSha256=sha256(raw[0]).hexdigest(), witnessSha256=sha256(raw[1]).hexdigest())
    return result


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--decisions", type=Path, nargs="+")
    for flag in ("sender", "witness", "installer"):
        p.add_argument("--" + flag, type=Path)
    p.add_argument("--output", type=Path, required=True)
    a = p.parse_args()
    files = (a.sender, a.witness, a.installer)
    try:
        if a.decisions and not any(files):
            result = decisions(a.decisions)
        elif all(files) and not a.decisions:
            result = score_files(a.sender, a.witness, sha256(a.installer.read_bytes()).hexdigest())
        else:
            p.error("choose either --decisions or --sender, --witness and --installer")
    except (ValueError, TypeError, OverflowError, KeyError, OSError, ZeroDivisionError):
        result = dict(releaseEligible=False, evidenceVerdict="INCONCLUSIVE", gaps=["malformed, unmatched or missing input"])
    with a.output.open("x", encoding="utf-8") as file:
        json.dump(result, file, indent=2, allow_nan=False)
    return {None: 0, "PASS": 0, "FAIL": 1, "INCONCLUSIVE": 2}[result.get("evidenceVerdict")]


if __name__ == "__main__":
    raise SystemExit(main())
