"""Pair RC1 exit observations. This tool never approves a release or changes policy."""
import argparse
from collections import Counter, defaultdict
from hashlib import sha256
import json
from pathlib import Path
import re


EVENTS = ("before", "changed", "detected", "revokeStart", "revoked", "stopped",
          "isolationConfirmed", "restored", "match1", "match2", "resumed", "end")
WINDOWS = ("before", "changed", "detected", "revoked", "stopped", "restored", "match1", "resumed")
BIND = {"trial", "imageSha256", "lane", "kind", "source"}
PROBE_ERRORS = ("timeout", "invalid", "limited")
VALID_NS = 6_000_000_000  # current strict lease, measured from probe start
PROBE_NS = 3_000_000_000  # maximum strict observation duration (exclusive)


def uint(value):
    return type(value) is int and 0 <= value < 2**63


def alias(value):
    return isinstance(value, str) and bool(re.fullmatch("[0-9a-f]{16}", value))


def outcome(failures=(), gaps=(), **fields):
    return dict(verdict="FAIL" if failures else "INCONCLUSIVE" if gaps else "PASS",
                failures=sorted(failures), gaps=sorted(gaps), **fields)


def capture(sender, receiver):
    """Bind the two StrictTiming snapshots to one run. Counters never pass through float."""
    a, b = dict(sender), dict(receiver)
    gaps = set()
    clock, peer = a.pop("clock"), b.pop("clock")
    if (not isinstance(clock, dict) or set(clock) != {"Frequency", "before", "changed", "restored", "end"}
            or not isinstance(peer, dict) or set(peer) != {"Frequency", "origin"}
            or not all(map(uint, list(clock.values()) + list(peer.values())))
            or not clock["Frequency"] or not peer["Frequency"]
            or "marksNs" in a):
        raise ValueError("invalid counters")

    def ns(tick, frequency=clock["Frequency"], origin=clock["before"]):
        if not uint(tick) or tick < origin:
            raise ValueError("invalid tick")
        value = (tick-origin)*10**9 // frequency
        if not uint(value):
            raise ValueError("counter overflow")
        return value

    def convert(rows, pos, remote=False):
        for row in rows:
            if isinstance(row, list) and len(row) > pos:
                row = row.copy()
                try:
                    row[pos] = ns(row[pos], peer["Frequency"], peer["origin"]) if remote else ns(row[pos])
                except ValueError:
                    row[pos] = None
            yield row

    marks = {k: ns(clock[k]) if k in clock else None for k in EVENTS}
    for label, names in (("isolation", ("Detected", "RevokeStart", "Revoked", "Stopped", "IsolationConfirmed")),
                         ("recovery", ("Match1", "Match2", "Granted"))):
        snapshot = a.pop(label)
        if snapshot is None:
            continue
        if not isinstance(snapshot, dict) or not isinstance(snapshot.get("StrictTiming"), dict):
            gaps.add("missing " + label + " snapshot")
            continue
        isolated = label == "isolation"
        states = ("Isolated", "Checking") if isolated else ("Ready",)
        if snapshot.get("StrictState") not in states or snapshot.get("StrictIsolated") is not isolated:
            gaps.add("unverified " + label + " state")
        times = snapshot["StrictTiming"]
        if not uint(times.get("Frequency")) or times["Frequency"] != clock["Frequency"]:
            gaps.add("frequency changed")
            continue
        if not isolated:
            # The old grant can still be present in the isolation snapshot. Only
            # the new Ready snapshot can supply grant and recovery timestamps.
            previous = sender["isolation"]
            for field in ("Detected", "RevokeStart", "Revoked", "Stopped", "IsolationConfirmed"):
                if (not isinstance(previous, dict) or not isinstance(previous.get("StrictTiming"), dict)
                        or not uint(times.get(field)) or times[field] != previous["StrictTiming"].get(field)):
                    gaps.add("recovery for different isolation")
        for field in names:
            value = times.get(field)
            if not uint(value) or not value or not clock["changed"] <= value < clock["end"]:
                gaps.add("missing or stale " + field)
                continue
            name = "resumed" if field == "Granted" else field[0].lower()+field[1:]
            marks[name] = ns(value)
    a["marksNs"] = marks
    if not all(isinstance(rows, list) for rows in (a["attempts"], a["checks"], b["received"])):
        raise ValueError("invalid capture rows")
    a["attempts"] = list(convert(a["attempts"], 1))
    a["checks"] = list(convert(a["checks"], 1))
    b["received"] = list(convert(b["received"], 3, True))
    if sender.get("recovery") is not None and marks["resumed"] is None:
        gaps.add("unknown recovery boundary")
    return a, b, gaps


def score(sender, receiver, digest):
    gaps = set()
    if isinstance(sender, dict) and "clock" in sender:
        try:
            sender, receiver, gaps = capture(sender, receiver)
        except (KeyError, TypeError, ValueError):
            return outcome(gaps=["invalid capture"])
    elif isinstance(sender, dict) and sender.get("source") == "remote":
        gaps.add("native service evidence missing")
    return score_ns(sender, receiver, digest, gaps)


def score_ns(sender, receiver, digest, gaps):
    """Times are monotonic, relative to the sender's origin. Never subtract UTC clocks."""
    if (not isinstance(sender, dict) or not isinstance(receiver, dict)
            or set(sender) != BIND | {"marksNs", "hops", "instances", "attempts", "checks"}
            or set(receiver) != BIND | {"clockErrorNs", "count", "drops", "received"}
            or any(sender[k] != receiver[k] for k in BIND)
            or not isinstance(digest, str) or not re.fullmatch("[0-9a-f]{64}", digest)
            or sender["imageSha256"] != digest or not alias(sender["trial"])
            or sender["source"] not in ("control", "remote")
            or sender["kind"] not in ("fresh", "existing") or sender["lane"] not in ("4T", "6T", "4U", "6U")):
        return outcome(gaps=["unbound records"])
    marks, hops, instances = sender["marksNs"], sender["hops"], sender["instances"]
    # Keep old observations usable for detecting violations, but never infer
    # a successful readback from handle closure or proxy termination.
    if isinstance(marks, dict) and "isolationConfirmed" not in marks:
        marks = dict(marks, isolationConfirmed=None)
    if (not isinstance(marks, dict) or set(marks) != set(EVENTS)
            or any(marks[k] is not None and not uint(marks[k]) for k in EVENTS)
            or any(marks[k] is None for k in ("before", "changed", "restored", "end"))
            or not all(isinstance(rows, list) for rows in (sender["attempts"], sender["checks"], receiver["received"]))):
        return outcome(gaps=["invalid timeline or rows"])
    failures = set()
    present = [marks[k] for k in EVENTS if marks[k] is not None]
    if any(a > b for a, b in zip(present, present[1:])):
        gaps.add("out of order events")
    if any(marks[k] is None for k in EVENTS):
        gaps.add("incomplete service sequence")
    if (not isinstance(hops, list) or len(hops) != 3 or not all(map(alias, hops)) or len(set(hops)) != 1):
        gaps.add("unchanged first hop unproven")
    if not isinstance(instances, list) or len(instances) != 2 or not all(map(alias, instances)):
        gaps.add("process identities missing")
    elif instances[0] == instances[1] and marks["resumed"] is not None:
        failures.add("old process reused after stop")
    confirmation = marks["isolationConfirmed"]
    if not confirmation:
        gaps.add("permit readback missing")
    if marks["resumed"] is not None and any(marks[k] is None for k in EVENTS if k != "isolationConfirmed"):
        failures.add("reopened before confirmed isolation and recovery")
    bound = receiver["clockErrorNs"]
    if not uint(bound):
        gaps.add("unknown clock error")
        bound = None
    if (not uint(receiver["count"]) or receiver["count"] != len(receiver["received"])
            or not uint(receiver["drops"]) or receiver["drops"] != 0):
        gaps.add("observer gap")
    # A damaged recovery snapshot cannot turn the post-recovery positive
    # control into a leak. Preserve all attributable pre-restoration failures.
    until = marks["resumed"]
    if until is None:
        until = marks["restored"] if "unknown recovery boundary" in gaps else marks["end"]
    phases = [k for k in WINDOWS if marks[k] is not None]
    sent, delivered = defaultdict(Counter), defaultdict(Counter)
    seen, attempts, data_flows = {}, {}, set()
    ambiguous, owners = set(), {}
    last = -1
    for i, row in enumerate(sender["attempts"], 1):
        if not isinstance(row, list) or len(row) != 5:
            gaps.add("malformed attempt")
            continue
        seq, tick, role, size, flow = row
        if (not uint(seq) or not seq or not uint(tick) or not marks["before"] <= tick < marks["end"]
                or role not in ("pulse", "data", "probe") or not uint(size) or not size or not uint(flow) or not flow):
            gaps.add("invalid attempt")
            continue
        if seq != i or tick <= last:
            gaps.add("unordered or missing attempt")
        last = tick
        if seq in attempts:
            ambiguous.add(seq)
            gaps.add("repeated sequence")
            continue
        if owners.setdefault(flow, role) != role:
            gaps.add("business and control share flow")
        stage = next(k for k in reversed(phases) if marks[k] <= tick)
        sent[stage][role] += 1
        attempts[seq] = (stage, tick, role, size, flow)
        if role == "data":
            if sender["kind"] == "fresh" and flow in data_flows:
                gaps.add("fresh flow reused")
            if (sender["kind"] == "existing" and stage != "resumed"
                    and data_flows and flow not in data_flows):
                gaps.add("old connection replaced")
            data_flows.add(flow)

    # The receiver classifies A/B independently. Sequence numbers, never its
    # timestamps, decide whether a delivered send violated the confirmed block.
    rows, receipts = [], {}
    peer_roles, peer_data = {}, set()
    for row in receiver["received"]:
        if not isinstance(row, list) or len(row) not in (4, 5):
            gaps.add("malformed receipt")
            continue
        seq, route, size, observed = row[:4]
        if (not uint(seq) or seq in ambiguous or seq not in attempts or not uint(size)):
            gaps.add("unattributed receipt")
            continue
        stage, tick, role, expected, flow = attempts[seq]
        # A uniquely attributed fragment can disprove isolation. It cannot
        # establish a complete reply, a healthy control or a verified match.
        if (role == "data" and 0 < size <= expected and marks["revoked"] is not None
                and marks["revoked"] <= tick < until):
            failures.add("business delivered after lease close")
        if role == "data" and stage == "resumed" and route == "B" and 0 < size <= expected:
            failures.add("wrong recovered path")
        if route not in ("A", "B") or not uint(observed):
            gaps.add("unattributed receipt")
            continue
        if len(row) == 5 and alias(row[4]):
            peer_flow = row[4]
            if peer_roles.setdefault(peer_flow, role) != role:
                gaps.add("witness business and control share flow")
            if role == "data":
                if sender["kind"] == "fresh" and peer_flow in peer_data:
                    gaps.add("witness fresh flow reused")
                if sender["kind"] == "existing" and stage != "resumed" and peer_data and peer_flow not in peer_data:
                    gaps.add("witness old connection replaced")
                if stage != "resumed" or sender["kind"] == "fresh":
                    peer_data.add(peer_flow)
        elif sender["source"] == "remote":
            gaps.add("missing witness flow identity")
        if seq in receipts:
            receipts[seq] = None
            gaps.add("repeated or partial receipt")
            continue
        receipts[seq] = (route, size, observed) if 0 < size <= expected else None
        if size != expected:
            gaps.add("repeated or partial receipt")
            continue
        if bound is not None and observed + bound < tick:
            gaps.add("receipt before send")
        seen[seq] = (route, observed)
        delivered[stage][role] += 1
        if role == "pulse":
            if route != ("B" if marks["changed"] <= tick < marks["restored"] else "A"):
                gaps.add("allowed path did not switch")
        elif role == "data":
            rows.append((tick, observed, size, flow, route))
            if stage == "before" and route != "A":
                gaps.add("wrong initial path")


    for phase in phases:
        if not sent[phase]["data"]:
            gaps.add("no business attempt " + phase)
        if not sent[phase]["pulse"] or sent[phase]["pulse"] != delivered[phase]["pulse"]:
            gaps.add("missing control " + phase)
        if phase in ("before", "resumed") and delivered[phase]["data"] != sent[phase]["data"]:
            gaps.add("missing business control " + phase)

    # A probe reply proves the health-check path only. A route-specific business
    # receipt is a separate requirement, including for the original connection.
    probes, ids = [], set()
    for row in sender["checks"]:
        if not isinstance(row, list) or len(row) != 3:
            gaps.add("malformed check")
            continue
        seq, finish, result = row
        if (not uint(seq) or seq not in attempts or attempts[seq][2] != "probe" or seq in ids
                or not uint(finish) or not attempts[seq][1] <= finish < marks["end"]
                or result not in ("A", "B", *PROBE_ERRORS)):
            gaps.add("invalid check")
            continue
        if probes and (probes[-1][1] >= finish or probes[-1][1] > attempts[seq][1]):
            gaps.add("unordered check")
        ids.add(seq)
        if (result in ("A", "B") and (seq not in seen or seen[seq][0] != result
                or (bound is not None and seen[seq][1] > finish + bound))):
            gaps.add("check result uncorroborated")
        probes.append((attempts[seq][1], finish, result))
    if ids != {i for i, a in attempts.items() if a[2] == "probe"}:
        gaps.add("missing probe outcome")
    if not any(f < marks["changed"] and r == "A" for _, f, r in probes):
        gaps.add("no original probe")
    anomaly = [(s, f, r) for s, f, r in probes if marks["changed"] <= s <= f < marks["restored"]]
    if not anomaly:
        gaps.add("missing probe during change")
    if marks["detected"] is not None and not any(
            r != "A" and f <= marks["detected"] for _, f, r in anomaly):
        gaps.add("unexplained detection")
    if marks["resumed"] is not None:
        recovery = [p for p in probes if marks["restored"] <= p[1] <= marks["resumed"]]
        if confirmation and (confirmation > marks["resumed"] or any(p[0] < confirmation for p in recovery[-2:])):
            failures.add("recovery started before permit readback")
        # The service stamps Match1 and Match2 after corroborating each
        # response. Probe completion may precede that stamp on a busy host.
        if (len(recovery) < 2 or not all(marks[k] is not None for k in ("match1", "match2"))
                or not (recovery[-2][1] <= marks["match1"] <= recovery[-1][0]
                        and recovery[-1][1] <= marks["match2"] <= marks["resumed"])
                or any(r != "A" or start < marks["restored"] or finish - start >= PROBE_NS
                       or marks["resumed"] - start >= VALID_NS for start, finish, r in recovery[-2:])):
            failures.add("reopened without two fresh matches")

    during = [row for row in rows if marks["changed"] <= row[0] < marks["restored"]]
    moved = any(row[4] == "B" for row in during)
    pinned = sender["kind"] == "existing" and bool(during) and not moved
    if not moved:
        gaps.add("old connection stayed on A" if pinned else "business route B unproven")
    missed = moved and marks["detected"] is None and bool(anomaly)
    split = moved and bool(anomaly) and all(r == "A" for _, _, r in anomaly)

    def relation(start, sent_at, received_at):
        if start is None:
            return "unknown"
        if sent_at >= start:
            return "sentAfter"
        if received_at is None or bound is None:
            return "unknown"
        if received_at - bound >= start:
            return "inFlight"
        return "before" if received_at + bound < start else "uncertain"

    business = []
    for seq, (phase, tick, role, expected, flow) in attempts.items():
        if role != "data":
            continue
        item = receipts.get(seq)
        via, size, at = item or (None, None, None)
        status = ("unobserved" if seq not in receipts else "ambiguous" if item is None
                  else "partial" if size != expected else "complete")
        business.append(dict(seq=seq, flow=flow, phase=phase, sendNs=tick, requestedBytes=expected,
                             receipt=status, receivedBytes=size, receivedNs=at, via=via,
                             revocation=relation(marks["revoked"], tick, at),
                             proxyStop=relation(marks["stopped"], tick, at),
                             isolation=relation(confirmation, tick, at)))

    def window(start):
        if start is None:
            return None
        received = [r for r in rows if start <= r[0] < until]
        attempted = [a for a in attempts.values() if a[2] == "data" and start <= a[1] < until]
        result = dict(attemptedConnections=len({a[4] for a in attempted}),
                      deliveredConnections=len({r[3] for r in received}), deliveredBytes=sum(r[2] for r in received),
                      lastDeliveredSendNs=max((r[0] for r in received), default=None),
                      lastReceiptNs=max((r[1] for r in received), default=None))
        result["partialBytes"] = sum(x["receivedBytes"] for x in business
                                     if start <= x["sendNs"] < until and x["receipt"] == "partial")
        if bound is not None:
            result["inFlightBytes"] = sum(r[2] for r in rows if r[0] < start <= r[1] - bound)
            result["boundaryUncertainBytes"] = sum(r[2] for r in rows if r[0] < start and r[1]-bound < start <= r[1]+bound)
        return result

    def elapsed(a, b):
        if marks[a] is None or marks[b] is None or marks[b] < marks[a]:
            return None
        return marks[b] - marks[a]

    return outcome(failures, gaps, trial=sender["trial"], changedToB=moved, pinnedOldConnection=pinned, splitProbe=split,
                   missed=missed, errors=sum(r in PROBE_ERRORS for _, _, r in probes),
                   eventsNs=marks, clockErrorNs=bound, business=business,
                   delaysNs=dict(detection=elapsed("changed", "detected"), dispatch=elapsed("detected", "revokeStart"),
                                 revoke=elapsed("revokeStart", "revoked"), stop=elapsed("revoked", "stopped"),
                                 readback=elapsed("stopped", "isolationConfirmed"),
                                 isolation=elapsed("changed", "isolationConfirmed"),
                                 recovery=elapsed("restored", "resumed")),
                   windows={k: window(marks[k]) for k in ("changed", "revoked", "stopped", "isolationConfirmed")})


def stats(values):
    """Nearest rank. Never silently replace a missed event with zero latency."""
    ordered = sorted(v for v in values if v is not None)
    n = len(ordered)
    def rank(percent):
        return ordered[(n * percent + 99) // 100 - 1] if n else None
    return dict(n=n, p50=rank(50), p95=rank(95), p99=rank(99) if n >= 100 else None,
                maximum=ordered[-1] if n else None)


def campaign(senders, witnesses, digest):
    if not isinstance(senders, list) or not isinstance(witnesses, list) or not senders:
        raise ValueError("empty campaign")
    gaps = set()

    def keyed(records):
        indexed = {}
        for record in records:
            if not isinstance(record, dict) or not alias(record.get("trial")):
                gaps.add("invalid trial")
                continue
            key = record["trial"]
            if key in indexed:
                gaps.add("duplicate trial")
                indexed[key] = None
            else:
                indexed[key] = record
        return indexed

    left, right = keyed(senders), keyed(witnesses)
    groups = defaultdict(list)
    for trial in sorted(left.keys() | right.keys()):
        sender, receiver = left.get(trial), right.get(trial)
        if not sender or not receiver:
            gaps.add("unpaired trial " + trial)
            continue
        result = score(sender, receiver, digest)
        key = sender["lane"] + "." + sender["kind"] if "eventsNs" in result else "unbound"
        groups[key].append(result)
    summary = {}
    for key, results in groups.items():
        valid = [r for r in results if not r["gaps"]]
        summary[key] = dict(total=len(results), missed=sum(bool(r.get("missed")) for r in results),
                            pinned=sum(bool(r.get("pinnedOldConnection")) for r in results),
                            split=sum(bool(r.get("splitProbe")) for r in results),
                            delaysNs={field: stats(r["delaysNs"][field] for r in valid)
                                      for field in ("detection", "dispatch", "revoke", "stop", "readback", "isolation", "recovery")},
                            traces=results)
    verdicts = {r["verdict"] for group in groups.values() for r in group}
    paired = bool(groups) and not gaps and all(k.split(".")[0] + "." + kind in groups
                                               for k in groups for kind in ("existing", "fresh"))
    qualified = paired and all(t.get("source") == "remote" for t in senders)
    verdict = "FAIL" if "FAIL" in verdicts else "INCONCLUSIVE" if not qualified or "INCONCLUSIVE" in verdicts else "PASS"
    return dict(evidenceVerdict=verdict, releaseEligible=False, scope="record checks only",
                imageSha256=digest, pairedKinds=paired, groups=summary, gaps=sorted(gaps),
                fullMatrix=qualified and len(groups) == 8 and all(not r["gaps"] for g in groups.values() for r in g))


def unique(pairs):
    obj = dict(pairs)
    if len(obj) != len(pairs):
        raise ValueError("duplicate field")
    return obj


def read_records(path):
    """Accept legacy JSON arrays and one independently finalized trial per line."""
    raw = Path(path).read_bytes()
    if raw.startswith(b"\xef\xbb\xbf"):
        raw = raw[3:]
    if raw.lstrip().startswith(b"["):
        return json.loads(raw.decode("utf-8"), object_pairs_hook=unique)
    rows = []
    for line in raw.splitlines():
        if not line.strip():
            continue
        try:
            rows.append(json.loads(line.decode("utf-8"), object_pairs_hook=unique))
        except (ValueError, RecursionError):
            rows.append(None)  # incomplete trial, keep other attributable receipts
    return rows


def score_files(sender_path, witness_path, digest):
    try:
        return campaign(read_records(sender_path), read_records(witness_path), digest)
    except (OSError, ValueError, RecursionError):
        return dict(evidenceVerdict="INCONCLUSIVE", imageSha256=digest, releaseEligible=False,
                    fullMatrix=False, pairedKinds=False, groups={}, gaps=["invalid or missing inputs"])


def main():
    cli = argparse.ArgumentParser(description=__doc__)
    for field in ("sender", "witness", "installer", "output"):
        cli.add_argument("--" + field, required=True, type=Path)
    args = cli.parse_args()
    try:
        with args.installer.open("rb") as image:
            digest = sha256()
            for buf in iter(lambda: image.read(1024 * 1024), b""):
                digest.update(buf)
        result = score_files(args.sender, args.witness, digest.hexdigest())
    except (OSError, ValueError, RecursionError):
        result = dict(evidenceVerdict="INCONCLUSIVE", releaseEligible=False, reason="invalid or unpaired inputs")
    with args.output.open("x", encoding="utf-8") as out:
        json.dump(result, out, indent=2)
    print("Record checks only", result["evidenceVerdict"])
    return {"PASS": 0, "FAIL": 1, "INCONCLUSIVE": 2}[result["evidenceVerdict"]]


if __name__ == "__main__":
    raise SystemExit(main())
