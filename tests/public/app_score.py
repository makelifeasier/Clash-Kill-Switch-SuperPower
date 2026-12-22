"""Correlate the application-isolation trials with the external witness."""
import re
from collections import Counter

LANES = ((4, 6), (4, 17), (6, 6), (6, 17))
BLOCKED = {4, 10, 12, 14, 16}
WINDOWS = {7: "running", 9: "replace", 11: "service", 13: "proxy", 15: "drift",
           17: "disabled", 19: "restarted"}


def score_apps(entries, capture, need, reject):
    """Score without assuming that the two guests' wall clocks agree."""
    trial = entries[0]["trial"]
    rows = [r for r in entries if r.get("op", "").startswith("apps-")]

    def one(kind, **fields):
        found = [r for r in rows if r["op"] == "apps-" + kind and
                 all(r.get(k) == v for k, v in fields.items())]
        need(len(found) == 1, "app evidence " + kind + " " + str(fields))
        return found[0] if len(found) == 1 else {}

    need(rows and {r["scenario"] for r in rows} in ({"Final"}, {"Apps"}) and
         rows[0]["op"] == "apps-uninstall" and rows[0].get("name") == "before" and
         rows[-1]["op"] == "apps-done", "app trial completion")
    reject(any(r["op"] in ("apps-error", "apps-guard-error", "apps-watch-error") for r in rows), "app trial stopped")
    one("start", identical=True, distinct=True, policyOff=True)
    one("done", off=True, restored=True, node=True, service=True)

    ids, checkpoints, packets, echoes = [], [], Counter(), Counter()
    for line in capture.splitlines():
        if " APP " in line or " APPEND " in line:
            fields = line.split()
            if len(fields) < 4 or fields[2] != trial or not all(s.isdecimal() for s in fields[3:]):
                need(False, "app observer identity or fields")
                continue
            if fields[1] == "APPEND" and len(fields) == 4:
                checkpoints.append(int(fields[3]))
            elif fields[1] == "APP" and len(fields) == 8:
                index, family, proto, src, dst = map(int, fields[3:])
                ids.append(index)
                packets[family, proto, src, dst] += 1
                if 8201 <= dst <= 8220:
                    reject(dst - 8200 in BLOCKED, "selected app frame " + str(dst - 8200))
                elif dst in (53, 443) and 33000 <= src <= 33399:
                    reject((src - 33000) // 10 == 4, "selected DNS or direct HTTPS frame")
                    need(33010 <= src <= 33065, "unknown app source")
                else:
                    need(proto == 6 and dst in (3128, 18443), "unknown app packet")
            else:
                need(False, "app malformed observer line")
        elif " CKA" in line:
            m = re.fullmatch(r"\S+ (TCP|UDP) CKA(\d+)-([0-3])-(direct|\d+)", line.strip())
            if not m:
                need(False, "app malformed echo")
                continue
            key, lane = int(m[2]), int(m[3])
            reject(key in BLOCKED, "selected app echo " + str(key))
            need(1 <= key <= 20 and (lane % 2 == 0) == (m[1] == "TCP") and
                 (key <= 6) == (m[4] == "direct"), "app echo type")
            echoes[key, lane] += 1
    need(len(checkpoints) >= 4 and checkpoints[0] == 0 and checkpoints[-1] == len(ids) and
         checkpoints == sorted(checkpoints) and ids == list(range(1, len(ids)+1)), "app capture continuity")
    need(sum(n for (family, proto, _, dst), n in packets.items() if (family, proto, dst) == (4, 6, 3128)) >= 4,
         "app first hop capture")

    def require_echo(key, i, count):
        family, proto = LANES[i]
        found = sum(n for (v, p, _, d), n in packets.items() if (v, p, d) == (family, proto, 8200 + key))
        minimum = count if proto == 17 or key not in (7, 8) else 1  # existing TCP, one SYN
        need(count >= 1 and found >= minimum and echoes[key, i] >= count, "app paired receiver " + str((key, i)))

    need([r.get("key") for r in rows if r["op"] == "apps-wire"] == list(range(1, 7)), "app wire stage order")
    for key in range(1, 7):
        values = one("wire", key=key).get("values", "").split(",")
        if key == 4:
            reject(any(v in ("echo", "dns", "HTTPS200") for v in values), "selected app direct reply")
            need(len(values) == 10 and all(v in (("AccessDenied", "TimedOut") if i in (1, 3, 5, 7)
                                                 else ("AccessDenied",)) for i, v in enumerate(values)),
                 "selected app incomplete direct attempts")
            continue
        need(values == ["echo"]*4 + ["dns"]*4 + ["HTTPS200"]*2, "app public/DNS control " + str(key))
        for i, (family, proto) in enumerate(LANES):
            require_echo(key, i, 1)
            need(packets[family, proto, 33000 + key*10 + i, 53] > 0, "app DNS capture " + str((key, i)))
        for i, family in enumerate((4, 6)):
            need(packets[family, 6, 33000 + key*10 + 4 + i, 443] > 0, "app HTTPS capture " + str((key, i)))

    for tag in ("before", "applied", "disabled"):
        values = one("port", name=tag).get("values", "").split(",")
        if tag == "applied":
            reject("open" in values, "foreign listener")
            need(len(values) == 4 and all(v in ("AccessDenied", "AddressAlreadyInUse") for v in values)
                 and "AccessDenied" in values, "app port reservation")
        else:
            need(values == ["open"]*4, "app listener control " + tag)
    for tag in ("applied", "repaired"):
        proxy = one("proxy", name=tag)
        need(proxy.get("control") == proxy.get("selected") == "HTTPS200" and
             proxy.get("connected") is True and proxy.get("listener") is True and
             proxy.get("upstream") == "Match" and proxy.get("egress") == "NotConfigured",
             "dedicated app proxy " + tag)
        reject(proxy.get("upstream") == "Mismatch", "dedicated app proxy wrong first hop")

    for tag in ("before", "refused", "disabled", "emergency", "restarted", "cleanup", "restored",
                "applied", "service-exit", "proxy-exit", "reapplied", "service-stopped"):
        present = tag in ("applied", "service-exit", "proxy-exit", "reapplied", "service-stopped")
        one("uninstall", name=tag, rc=3 if present else 0, matched=True)
    for tag in ("disabled", "restarted"):
        one("clean", name=tag, filters=True, state=True)
    policy = one("ready", name="applied").get("policy", "")
    need(re.fullmatch("[0-9a-f]{16}", policy), "app policy digest")
    for tag in ("applied", "changed", "restored", "service", "proxy", "changed-config", "repaired", "reapplied"):
        r = one("ready", name=tag)
        drift = tag == "changed-config"
        need(r.get("active") is True and r.get("ready") is True and r.get("drift") is drift and
             r.get("proxy") == "Running" and r.get("dns") is True and (drift or r.get("verified") is True)
             and bool(re.fullmatch("[0-9a-f]{16}", r.get("policy", ""))) and
             (r["policy"] != policy) == (tag == "changed"), "app enforcement " + tag)

    total, denied = 0, 0
    for key, name in WINDOWS.items():
        start = one("begin", name=name, key=key).get("sequence", 0)
        end = one("end", name=name, key=key).get("sequence", 0)
        if name == "running":
            controls = [one("refusal", running=True, inactive=True)]
        elif name in ("disabled", "restarted"):
            controls = [one("uninstall", name=name), one("clean", name=name)]
        elif name in ("service", "proxy"):
            controls = [one("uninstall", name=name + "-exit"), one("ready", name=name), one("restart", name=name, replaced=True)]
        else:
            tags = ("changed", "restored") if name == "replace" else ("changed-config", "repaired")
            controls = [one("ready", name=t) for t in tags]
        markers = [start] + [r.get("sequence", 0) for r in controls] + [end]
        need(start > 0 and all(i < j for i, j in zip(markers, markers[1:])), "app operation order " + name)
        for ident in (key, key+1):
            rec = one("flow", name=name, key=ident)
            lanes = rec.get("values", "").split(",")
            need(rec.get("sequence", 0) > end and len(lanes) == 4, "app lanes " + name)
            for i, lane in enumerate(lanes[:4]):
                if not re.fullmatch(r"\d+(/\d+){4}", lane):
                    need(False, "app missing lane " + name)
                    continue
                attempts, replies, blocked, errors, inside = map(int, lane.split("/"))
                total += attempts
                need(attempts >= 3 and 0 < inside <= attempts and errors == 0, "app overlap " + str((ident, i)))
                if ident in BLOCKED:
                    reject(replies > 0, "app unexpected reply " + name)
                    need(blocked == attempts, "app blocked results " + name)
                    denied += blocked
                else:
                    need(attempts == replies and blocked == 0, "app permitted control " + name)
                    require_echo(ident, i, attempts)
    paired = sum(all(any(r["op"] == "apps-flow" and r.get("key") == i and r.get("name") == name
                         for r in rows) for i in (key, key + 1)) for key, name in WINDOWS.items())
    wire = sum(len(r["values"].split(",")) for r in rows if r["op"] == "apps-wire" and r.get("values"))
    proxy_checks = sum(bool(r.get(who)) for r in rows if r["op"] == "apps-proxy" for who in ("selected", "control"))
    return dict(appWindows=paired, appWireChecks=wire, appProxyChecks=proxy_checks,
                appAttempts=total, appBlocked=denied, appPackets=len(ids))
