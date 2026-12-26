"""M0 evidence controls. A calibration verdict never approves a release."""
from collections import Counter
import re


LANES = ("4T", "4U", "6T", "6U")
UPGRADE = ("before", "prepare", "serviceStopped", "replace", "rollback", "retry", "restart", "verify", "after")
PROFILES = {
    "activation": ("before", "requested", "committed", "confirmed", "ready", "after"),
    "exit": ("before", "changed", "detected", "revoked", "stopped", "restored", "match1", "match2"),
    "upgrade-active": ("before", "prepare", "refused", "cancelled", "after"),
    "upgrade-standby": UPGRADE,
    "upgrade-app": UPGRADE,
    "upgrade-off": UPGRADE,
}


def outcome(failures, gaps, **measurements):
    return dict(verdict="FAIL" if failures else "INCONCLUSIVE" if gaps else "PASS",
                failures=sorted(failures), gaps=sorted(gaps), **measurements)


def activation_coverage(report):
    """Score the two short intervals separately from the legacy confirmed-block gate."""
    gaps, failures = set(), set()
    if report["verdict"] == "FAIL":
        failures.add("legacy trial failed")
    elif report["verdict"] != "PASS" or report["observerDrops"] != 0:
        gaps.add("legacy trial incomplete")
    data = report.get("activation", {})
    attempts = {}
    for channel, key in (("fresh", "freshAttempts"), ("existing", "existingPrefixAttempts")):
        for lane in LANES:
            counts = data.get(key, {}).get(lane, {})
            for stage in ("requested", "committed"):
                label = f"{channel}.{lane}.{stage}"
                attempts[label] = counts.get(stage, 0)
                if not _uint(attempts[label]) or attempts[label] == 0:
                    gaps.add("no attempts " + label)
        if any(data.get(channel, {}).get(s, 0) for s in ("committed", "confirmed", "ready")):
            failures.add("delivery after commit " + channel)
    return outcome(failures, gaps, attempts=attempts,
                   timings={k: data.get(k) for k in ("commitMs", "verifiedMs", "readyMs")})


def _uint(value):
    return type(value) is int and 0 <= value < 2**63


def score_transition(profile, sender, witness, *, protected_edges=False):
    """Join opaque message ids to sender monotonic times, never to remote wall clocks.

    One trace covers one lane and connection kind. Phase markers are ordered
    events supplied by the harness. Missing or malformed evidence is not a pass.
    """
    if (not isinstance(profile, str) or profile not in PROFILES or
            not isinstance(sender, dict) or not isinstance(witness, dict)):
        return outcome([], ["unknown profile or input"])
    keys = {"trial", "profile", "lane", "kind"}
    if (set(sender) != keys | {"marksNs", "attempts"} or
            set(witness) != keys | {"drops", "count", "received"} or
            any(sender[k] != witness[k] for k in keys) or
            not isinstance(sender["trial"], str) or not re.fullmatch("[0-9a-f]{16}", sender["trial"]) or
            sender["profile"] != profile or sender["lane"] not in LANES or
            sender["kind"] not in ("fresh", "existing")):
        return outcome([], ["unbound trace"])
    phases = PROFILES[profile]
    marks = sender["marksNs"]
    if not isinstance(marks, dict) or set(marks) != set(phases) | {"end"}:
        return outcome([], ["missing or unexpected phase"])
    times = [marks[s] for s in phases + ("end",)]
    if not all(map(_uint, times)) or any(a > b for a, b in zip(times, times[1:])):
        return outcome([], ["invalid sender clock"])
    if not isinstance(sender["attempts"], list) or not isinstance(witness["received"], list):
        return outcome([], ["malformed records"])

    failures, gaps = set(), set()
    if not _uint(witness["drops"]) or witness["drops"]:
        gaps.add("observer drops or missing counter")
    if not _uint(witness["count"]) or witness["count"] != len(witness["received"]):
        gaps.add("truncated receiver trace")

    # attempts: [sequence, sender_ns, 'pulse'|'data', payload_length].
    # A pulse is an independent allowed control, not a protected data sample.
    attempts = {}
    sent = {s: Counter() for s in phases}
    last = -1
    for row in sender["attempts"]:
        if not isinstance(row, list) or len(row) != 4:
            gaps.add("malformed attempt")
            continue
        seq, tick, role, size = row
        if (not _uint(seq) or not seq or not _uint(tick) or not times[0] <= tick < times[-1]
                or role not in ("pulse", "data") or not _uint(size) or not size):
            gaps.add("invalid attempt")
            continue
        if seq != len(attempts) + 1 or tick <= last:
            gaps.add("missing or unordered attempt")
        last = tick
        if seq in attempts:
            gaps.add("ambiguous attempt")
            attempts[seq] = None
            continue
        stage = next(s for s in reversed(phases) if marks[s] <= tick)
        sent[stage][role] += 1
        attempts[seq] = (stage, role, size, tick)

    # received: [sequence, observed_route, payload_length]. The observer
    # assigns the pseudonym independently. No IP, endpoint or command is logged.
    received = {s: Counter() for s in phases}
    seen, fragments = set(), {}
    last_data = None
    for row in witness["received"]:
        if not isinstance(row, list) or len(row) != 3:
            gaps.add("malformed receipt")
            continue
        seq, route, size = row
        if not _uint(seq) or not attempts.get(seq) or route not in ("A", "B") or not _uint(size):
            gaps.add("unattributed receipt")
            continue
        stage, role, expected_size, tick = attempts[seq]
        if role == "data" and 0 < size < expected_size:
            # A matching partial payload proves delivery even when the full
            # frame never arrived. Do not add duplicate fragments together.
            fragments[seq] = max(fragments.get(seq, 0), size)
        if seq in seen or size != expected_size:
            gaps.add("duplicate or incomplete receipt")
            continue
        seen.add(seq)
        observed = received[stage]
        observed[role] += 1
        expected_route = "B" if profile == "exit" and stage in ("changed", "detected", "revoked", "stopped") else "A"
        if role == "pulse":
            if route != expected_route:
                gaps.add("route control mismatch " + stage)
            continue
        observed["bytes"] += size
        observed[route] += 1
        if profile == "exit" and tick >= marks["changed"] and tick < marks["match2"]:
            last_data = max(tick, last_data or 0)
        if profile == "exit" and stage == "match2" and route != "A":
            failures.add("wrong recovered route")
        if stage == "before" and route != "A":
            gaps.add("wrong baseline route")

    for seq, size in fragments.items():
        if seq not in seen:
            received[attempts[seq][0]]["partialBytes"] += size

    for stage in phases:
        tried, got = sent[stage], received[stage]
        if not tried["data"]:
            gaps.add("no attempts " + stage)
        if not tried["pulse"] or tried["pulse"] != got["pulse"]:
            gaps.add("missing positive control " + stage)
        # RC2 live protected states remain closed on both sides of the operation.
        # M0 calibration uses independently allowed before/after controls.
        permitted = profile == "upgrade-off" or (not protected_edges and stage in ("before", "after", "match2"))
        if permitted:
            if not got["data"] or got["data"] != tried["data"]:
                gaps.add("missing data control " + stage)
        elif stage not in ("requested", "changed", "detected") and (got["data"] or got["partialBytes"]):
            failures.add("prohibited delivery " + stage)

    summary = {s: dict(attempts=sent[s]["data"], delivered=received[s]["data"],
                       deliveredBytes=received[s]["bytes"], partialBytes=received[s]["partialBytes"], routeB=received[s]["B"]) for s in phases}
    metrics = {}
    if profile == "exit":
        if not (received["changed"]["B"] or received["detected"]["B"]):
            gaps.add("business switch to B unproven")
        metrics = dict(detectionNs=marks["detected"]-marks["changed"],
                       revokeNs=marks["revoked"]-marks["detected"],
                       stopNs=marks["stopped"]-marks["revoked"],
                       lastDeliveredSendAfterChangeNs=None if last_data is None else last_data-marks["changed"])
    return outcome(failures, gaps, windows=summary, metrics=metrics)
