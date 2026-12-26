"""Validate a continuous service trace and compare like-for-like RC3 measurements."""
import math
import re
from statistics import median


def require(condition, why):
    if not condition:
        raise ValueError(why)


def number(x, positive=False):
    return type(x) in (int, float) and math.isfinite(x) and (x > 0 if positive else x >= 0)


def count(x, minimum=0):
    return type(x) is int and minimum <= x < 2**63


def service_trace(records, installer, service):
    """Consume one stream, without joining separate observation runs or using UTC deltas."""
    it = iter(records)
    start = next(it, None)
    require(isinstance(start, dict) and start.get("type") == "start", "missing start")
    run = start["run"]
    cpus, interval = start["processors"], start["intervalSeconds"]
    require(isinstance(run, str) and re.fullmatch("[0-9a-f]{32}", run)
            and count(cpus, 1) and count(interval, 1) and interval <= 60
            and count(start["durationSeconds"], 2) and start["releaseEligible"] is False, "invalid header")
    gaps = []
    if start.get("imageSha256") != installer or start["registeredImageSha256"].lower() != service:
        gaps.append("installer or service differs")
    n = 0
    first = elapsed = previous = None
    verified = True
    limits = {}
    for row in it:
        require(row["run"] == run, "mixed runs")
        if row["type"] == "end":
            require(next(it, None) is None and count(row["samples"], 2) and row["samples"] == n
                    and number(row["elapsedSeconds"]) and row["elapsedSeconds"] == elapsed
                    and row["imagePathVerified"] is verified and row["releaseEligible"] is False, "invalid trailer")
            break
        require(row["type"] == "sample" and count(row["index"]) and row["index"] == n
                and type(row["imagePathVerified"]) is bool, "sequence gap")
        verified &= row["imagePathVerified"]
        now = row["elapsedSeconds"]
        ticks = (row["kernel100ns"], row["user100ns"])
        require(number(now) and all(count(x) for x in ticks), "bad counters")
        if n:
            dt = now - elapsed
            require(0 < dt <= 2*interval and all(a >= b for a, b in zip(ticks, previous)), "counter reset or gap")
            cpu = (sum(ticks) - sum(previous)) / (100000 * cpus * dt)
            require(number(row["cpuPercent"]) and abs(row["cpuPercent"]-cpu) <= 0.00001, "CPU mismatch")
        else:
            require(now == 0 and row["cpuPercent"] is None, "missing initial reading")
            first = ticks
        for field in ("privateBytes", "handles"):
            x = row[field]
            require(count(x, 1), "bad resource value")
            agg = limits.setdefault(field, dict(first=x, minimum=x, maximum=x))
            agg.update(last=x, minimum=min(x, agg["minimum"]), maximum=max(x, agg["maximum"]))
        n += 1
        previous, elapsed = ticks, now
    else:
        raise ValueError("missing trailer")
    if not verified:
        gaps.append("running image path unverified")
    if elapsed < max(72*3600, start["durationSeconds"]):
        gaps.append("short duration")
    return dict(verdict="INCONCLUSIVE" if gaps else "PASS", gaps=gaps, samples=n, seconds=elapsed,
                cpuPercent=(sum(previous)-sum(first))/(100000*cpus*elapsed), **limits)


def performance(document, digest):
    """Each set has the same device/path/workload and three interleaved configurations."""
    require(document["imageSha256"] == digest and document["source"] == "measured", "wrong measurements")
    by_group = {}
    seen = set()
    for row in document["sets"]:
        key = row["mode"], row["strict"]
        require(key[0] in ("rule", "global") and type(key[1]) is bool, "unknown mode")
        uid = row["trial"]
        require(isinstance(uid, str) and re.fullmatch("[0-9a-f]{16}", uid) and uid not in seen, "duplicate trial")
        seen.add(uid)
        group = by_group.setdefault(key, {})
        for name in ("verge", "v190", "candidate"):
            data = row[name]
            require(number(data["mbps"], True) and number(data["rttMs"], True)
                    and count(data["failures"]), "bad traffic measurement")
            samples = group.setdefault(name, dict(mbps=[], rttMs=[], idleCpu=[], failures=0))
            samples["mbps"].append(data["mbps"])
            samples["rttMs"].append(data["rttMs"])
            samples["failures"] += data["failures"]
            require(("idleCpu" in data) == ("idleCpu" in row["verge"]), "unpaired idle sample")
            if "idleCpu" in data:
                require(number(data["idleCpu"]) and data["idleCpu"] <= 100 and
                        number(data["idleSeconds"]) and data["idleSeconds"] >= 900, "bad idle interval")
                samples["idleCpu"].append(data["idleCpu"])
    gaps, warnings, groups = [], [], {}
    for mode in ("rule", "global"):
        for strict in (False, True):
            key = mode + (".strict" if strict else ".normal")
            runs = by_group.get((mode, strict))
            if not runs or any(len(s["mbps"]) < 5 or len(s["idleCpu"]) < 3 for s in runs.values()):
                gaps.append("insufficient samples " + key)
                continue
            group = groups[key] = {}
            for name, s in runs.items():
                group[name] = dict(n=len(s["mbps"]), mbps=median(s["mbps"]), rttMs=median(s["rttMs"]),
                                   idleCpu=sum(s["idleCpu"])/len(s["idleCpu"]), failures=s["failures"])
            baseline, candidate = group["verge"], group["candidate"]
            cpu = candidate["idleCpu"]-baseline["idleCpu"]
            loss = 100*(baseline["mbps"]-candidate["mbps"])/baseline["mbps"]
            delay = candidate["rttMs"]-baseline["rttMs"]
            group.update(cpuPoints=cpu, throughputLossPercent=loss, addedRttMs=delay)
            if cpu >= .5 or loss >= 5 or delay >= 2 or any(s["failures"] for s in runs.values()):
                warnings.append(key)
    # Budgets are recommendations. Deviations require documented review and retest.
    return dict(verdict="INCONCLUSIVE" if gaps else "PASS", gaps=gaps, review=warnings, groups=groups)
