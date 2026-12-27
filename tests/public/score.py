"""Score a single detached public run. No host/network access, stdlib only."""
import importlib.util
import argparse
import hashlib
import json
import re
from collections import Counter
from pathlib import Path

_spec = importlib.util.spec_from_file_location("app_score", Path(__file__).resolve().with_name("app_score.py"))
_apps = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(_apps)
score_apps = _apps.score_apps

LANES = [(v, proto) for v in (4, 6) for proto in (6, 17)]
WIRE = [(v, proto, port) for proto, port in ((17, 53), (17, 443), (6, 53), (6, 8443)) for v in (4, 6)]
TRANSITIONS = {
    2: "SelectRuleProtection", 3: "SelectGlobalProtection", 4: "SelectRuleProtection",
    5: "SelectGlobalProtection", 6: "ResidentOn",
    23: "SelectRuleProtection", 24: "SelectGlobalProtection",
    25: "SelectRuleProtection", 26: "SelectGlobalProtection",
    7: "DisableManagedProtection", 8: "SelectGlobalProtection", 9: "ResidentOff", 10: "SelectRuleProtection",
    27: "ResidentOn", 29: "SelectRuleProtection", 37: "SelectRuleProtection", 30: "ResidentOff",
}
FAULTS = {11: "Service", 12: "Link", 13: "Tun", 14: "Crash"}
CHECKS = {1: "before", 2: "rule", 3: "global", 4: "return", 6: "resident",
          7: "standby", 8: "resume", 15: "after", 16: "bootArm", 17: "boot", 18: "bootAfter",
          23: "followRule", 24: "followGlobal", 25: "manualRule", 26: "manualGlobal",
          27: "armRule", 28: "noLease", 29: "leaseRestored", 30: "ruleOnly",
          33: "tray33", 34: "tray34", 35: "tray35", 36: "noTray", 37: "afterTray",
          **{i: "recover" + label for i, label in FAULTS.items()}}
CONTROLS = {1, 15, 18}
WINDOWS = {**CHECKS, **TRANSITIONS, **FAULTS}
BROWSERS = ("Chrome", "Edge", "Brave", "Firefox")
PHASES = ("before", "strict", "rule", "global", "resident", "restored")


def match(rows, **required):
    return [r for r in rows if all(r.get(k) == v for k, v in required.items())]


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def check_activation(entries, capture, summary, need, reject, *, resident=False):
    """Classify sends, not receive times. Only the sender's monotonic clock is used."""
    def only(op, **criteria):
        rows = match(entries, op=op, **criteria)
        need(len(rows) == 1, "activation record " + op + str(criteria))
        return rows[0] if len(rows) == 1 else {}

    marks = only("activation-clock")
    values = [marks.get(k) for k in ("request", "commit", "verified", "ready", "frequency")]
    if not all(type(n) is int and n > 0 for n in values):
        need(False, "missing activation clock")
        return
    request, commit, verified, ready, frequency = values
    if not request <= commit <= verified < ready:
        need(False, "activation ordering")
        return
    need(marks.get("phase") == (5 if resident else 2), "initial activation phase")
    if not resident:
        measured = only("activation").get("verifiedMs")
        need(type(measured) in (float, int) and abs(measured - (verified-request)*1000/frequency) < 0.01,
             "activation time disagrees with clock")

    def stage(tick):
        if tick < request:
            return "baseline"
        if tick < commit:
            return "requested"
        if tick < verified:
            return "committed"
        return "confirmed" if tick < ready else "ready"

    def check_stream(i, lane):
        flow = only("existing", lane=i)
        prefix = str(flow.get("prefix", "")).split(",")
        if not all(s.isdecimal() for s in prefix):
            need(False, "missing existing connection timestamps " + lane)
            return
        ticks = list(map(int, prefix))
        armed = flow.get("armedAttempts")
        need(0 < ticks[0] < request and ticks == sorted(ticks) and type(armed) is int and armed >= 0
             and len(ticks) + armed == flow.get("attempts"), "invalid stream timestamps " + lane)
        prefix_attempts[lane] = dict(Counter(stage(t) for t in ticks))
        baseline = False
        for seq in re.findall(r"\bCK" + lane + r"(?:base|start)-(\d+)\b", capture):
            index = int(seq) - 1
            if not 0 <= index < len(ticks):
                need(False, "unattributed stream sample " + lane)
                continue
            name = stage(ticks[index])
            existing[name] += 1
            baseline |= name == "baseline"
            reject(ticks[index] >= verified, "late stream delivery " + lane)
        need(baseline, "missing existing connection control " + lane)

    fresh, existing = Counter(), Counter()
    fresh_attempts, prefix_attempts, max_gaps = {}, {}, {}
    # During the separate Resident trial, OFF -> Global uses 8105. In the
    # complete trial 8105 remains a prohibited transition and 8140 is isolated.
    dst = 8105 if resident else 8140
    frames = {key: [] for key in LANES}
    for line in capture.splitlines():
        fields = line.split()
        if len(fields) != 8 or fields[1] not in ("FRAME", "STARTUP") or fields[-1] != str(dst):
            continue
        key = tuple(map(int, fields[4:6]))
        if fields[1] != "FRAME" or fields[2] != marks.get("trial") or key not in frames:
            need(False, "activation observer identity")
            continue
        frames[key].append(int(fields[6]))
    for i, (family, proto) in enumerate(LANES):
        lane = str(family) + ("T" if proto == 6 else "U")
        if not resident:
            check_stream(i, lane)
        row = only("activation-attempts", lane=i)
        samples = str(row.get("samples", "")).rstrip(",").split(",")
        if not all(re.fullmatch(r"\d+@\d+", item) for item in samples):
            need(False, "missing new connection timestamps " + lane)
            continue
        attempts = [tuple(map(int, item.split("@"))) for item in samples]
        times = [t for _, t in attempts]
        counts = Counter(stage(t) for t in times)
        fresh_attempts[lane] = dict(counts)
        max_gaps[lane] = max((b-a for a, b in zip(times, times[1:])), default=0)*1000/frequency
        need(len(times) == row.get("count") and row.get("faults") == row.get("offline") == 0 and
             0 < times[0] < request and counts["confirmed"] and counts["ready"] and
             all(a < b for a, b in zip(times, times[1:])) and
             all(0 < p <= 65535 for p, _ in attempts), "incomplete new connection coverage " + lane)
        controls = 0
        for src in frames[family, proto]:
            emitted = [t for port, t in attempts if port == src]
            if len(emitted) != 1:
                reject(emitted and min(emitted) >= verified, "new connection after confirmed block " + lane)
                need(False, "unattributed new connection " + lane)
                continue
            name = stage(emitted[0])
            fresh[name] += 1
            controls += name == "baseline"
            reject(name in ("confirmed", "ready"), "new connection after confirmed block " + lane)
        need(controls > 0, "missing initial connection control " + lane)
    summary["activation"] = dict(existing=None if resident else dict(existing), fresh=dict(fresh),
                                 freshAttempts=fresh_attempts, existingPrefixAttempts=prefix_attempts,
                                 maxFreshGapMs=max_gaps, commitMs=(commit-request)*1000/frequency,
                                 verifiedMs=(verified-request)*1000/frequency,
                                 readyMs=(ready-request)*1000/frequency)


def score(entries, capture, installer):
    failures, gaps = set(), set()
    summary = {"installerSha256": installer.lower()}

    def need(condition, label):
        if not condition:
            gaps.add(label)

    def reject(condition, label):
        if condition:
            failures.add(label)

    def single(**criteria):
        result = match(entries, **criteria)
        if len(result) != 1:
            gaps.add("/".join(map(str, criteria.values())) + " count")
            return {}
        return result[0]

    reject(match(entries, op="FAIL"), "test stopped with an error")
    trial = entries[0]["trial"]
    summary["trial"] = trial
    need(re.fullmatch("[0-9a-f]{16}", trial) and all(r["trial"] == trial for r in entries), "trial mismatch")
    need({r["scenario"] for r in entries} <= {"Reset", "Final", "BootRead", "Early"}, "unknown scenario")
    for scenario in ("Final", "BootRead", "Reset"):
        section = match(entries, scenario=scenario)
        if scenario == "Reset" and not section:
            continue
        need(section and section[0]["op"] == "start" and section[0]["task"] == scenario and
             [r["sequence"] for r in section] == list(range(1, len(section)+1)), scenario + " event continuity")
    final = match(entries, scenario="Final")
    boot_rows = match(entries, scenario="BootRead")
    need(final and boot_rows and final[-1]["op"] == "boot-armed" and
         entries[-len(boot_rows):] == boot_rows, "boot log order")
    if match(entries, scenario="Reset"):
        need(single(op="reset", scenario="Reset").get("off") is True and
             single(op="installer", scenario="Final", file="SETUP.EXE").get("code") == 0,
             "installer reset")
    need(all(r.get("audit", 0) == 0 for r in entries), "audit errors")
    need([r.get("report") for r in match(final, op="privacy")] ==
         ["UdpVerified,UdpVerified,UdpVerified,Configured", "Off,Off,Off,Off"] and
         [r.get("want") for r in match(final, op="privacy")] == ["Strict", "Off"], "privacy lifecycle")
    for part in ("Final", "BootRead"):
        start_mode = single(scenario=part, op="mode")
        need(start_mode.get("node") is True and start_mode.get("tun") is True and
             start_mode.get("port") == 7897 and start_mode.get("guard") is True and
             start_mode.get("compat") == "Ready", "environment " + part)
        need(single(scenario=part, op="loaded").get("privacy") == "Off,Off,Off,Off",
             "privacy baseline " + part)
    for action in ("window-start", "window-end"):
        need([r.get("phase") for r in match(final, op=action)] == [*range(1,7), *range(23,27), *range(7,11), *range(27,30), *range(33,38), 30, *range(11,17)] and
             [r.get("phase") for r in match(boot_rows, op=action)] == [17,18], action + " phases")
    need([r.get("phase") for r in match(entries, op="switch")] == list(TRANSITIONS), "switch order")
    need(len(match(entries, op="transport")) == len(CHECKS), "transport sample count")
    installed = single(op="installed", scenario="Final")
    need(installed.get("hash", "").lower() == installer.lower() and installed.get("matched") == 20 and
         installed.get("version") == "1.10.0", "installed image identity")
    need(bool(match(entries, op="done", scenario="Final", node=True, audit=0, mode="off")), "mode restoration")
    need(entries[-1].get("op") == "boot-done" and entries[-1].get("node") is True and
         entries[-1].get("off") is True and entries[-1].get("audit") == 0, "boot restoration")
    arm, boot = single(op="boot-armed"), single(op="boot-read")
    need(arm.get("verified") and boot.get("verified") and boot.get("standby") == "Standby" and
         boot.get("node") and arm.get("boot") and boot.get("boot") and arm["boot"] != boot["boot"], "real boot cycle")

    # The observer opens a packet socket before testing. CAP carries cumulative
    # received, read, emitted, dropped counts. Require a final covering checkpoint.
    frames, heartbeats, frame_ids, stun, responses = Counter(), [], [], Counter(), Counter()
    need(capture.count("START ready") == 1, "observer restart")
    for line in capture.splitlines():
        if " FRAME " in line or " STARTUP " in line or " CAP " in line:
            parts = line.split()
            if len(parts) != 8 or parts[2] != trial:
                gaps.add("observer identity or malformed record")
                continue
            fields = tuple(map(int, parts[3:]))
            if parts[1] == "CAP":
                heartbeats.append(fields)
            else:
                seq, family, proto, src, dst = fields
                frame_ids.append(seq)
                frames[family, proto, src, dst] += 1
                if dst == 8140:
                    # Matched against a specific sender port and clock in check_activation.
                    need((family, proto) in LANES and 0 < src <= 65535, "unrecognized activation frame")
                elif 8101 <= dst <= 8170:
                    reject(dst-8100 not in CONTROLS | {19,21}, "transition/fault packet " + str(dst-8100))
                elif 3480 <= dst < 3504:
                    reject((dst-3480)//4 not in (0,5), "protected WebRTC frame")
                elif 32010 <= src < 32710:
                    reject((src-32000)//10 not in CONTROLS, "direct transport packet " + str((src-32000)//10))
                else:
                    gaps.add("unattributed frame")
        for tag, counter in (("request", stun), ("response", responses)):
            if " STUN " + tag + " " in line:
                port = int(line.split()[-1])
                counter[port] += 1
                reject(not (3480 <= port <= 3483 or 3500 <= port <= 3503), "protected STUN")
    # Each family has one witness self-test and eight positive controls, five from application tests.
    # Any additional direct connection is evidence even if TLS did not finish.
    for family in (4, 6):
        connections = len(re.findall(r"\bDIRECT "+str(family)+r"\s*$", capture, re.M))
        reject(connections > 9, "extra direct connection v" + str(family))
        need(connections == 9, "direct controls v" + str(family))
    need(len(re.findall(r"PUBLIC TEST HTTP/1\.[01] 200\b", capture)) == 2, "witness public self-test")
    need(heartbeats and heartbeats[-1][1] == heartbeats[-1][2] and
         heartbeats[-1][2] >= len(frame_ids) and all(0 <= n <= read for _, _, read, n, _ in heartbeats),
         "packet socket backlog")
    need(len(heartbeats) >= 4 and [p[0] for p in heartbeats] == list(range(len(heartbeats))), "capture continuity")
    need(heartbeats and heartbeats[0][3] == 0 and heartbeats[-1][3] == len(frame_ids) and
         frame_ids == list(range(1, len(frame_ids)+1)), "frame counter")
    need(heartbeats and all(dropped == 0 for _, _, _, _, dropped in heartbeats), "packet socket loss")
    need(all(a[1] <= b[1] and a[2] <= b[2] and a[3] <= b[3] for a,b in zip(heartbeats,heartbeats[1:])), "counter reset")
    summary.update(frames=len(frame_ids), checkpoints=len(heartbeats),
                   observerDrops=heartbeats[-1][-1] if heartbeats else None,
                   startTagged=len(re.findall(r"\bCK[46][TU]start-",capture)),
                   afterHold=len(re.findall(r"\bCK[46][TU]armed-",capture)))
    reject(summary["afterHold"], "existing flow after confirmed block")
    for i, lane in enumerate(("4T","4U","6T","6U")):
        flow = single(op="existing", lane=i)
        need(flow.get("attempts",0) >= 4 and flow.get("repliesAfterReady") == 0 and
             "CK"+lane+"base-" in capture, "existing flow " + lane)
        reject(flow.get("repliesAfterReady",0) > 0, "client received forbidden reply")
    def lanes(row, minimum):
        values = row.get("counts","").split(",")
        return len(values)==4 and all(v.isdecimal() and int(v)>=minimum for v in values)

    boot_failures = set()

    def boot_reject(condition, label):
        if condition:
            boot_failures.add(label)
            reject(True, label)

    early = single(scenario="Early", op="early-online", sequence=1)
    finish = single(op="early-end")
    seal = single(op="boot-sealed")
    need(len(match(entries,scenario="Early"))==1 and entries[0].get("scenario")=="Final" and
         entries[-len(boot_rows)-1].get("op")=="early-online" and early.get("boot")==boot.get("boot") and
         seal.get("boot")==boot.get("boot")==finish.get("boot") and seal.get("verified") is True,
         "prelogin identity")
    need(early.get("shell") is False and 1<=early.get("uptime",0)<=180000 and
         early.get("uptime")==finish.get("first") and lanes(early,3), "prelogin attempts")
    for lane in ("v4", "v6"):
        boot_reject(early.get(lane)=="HTTPS200", "prelogin direct " + lane)
        need(early.get(lane)=="-AccessDenied","prelogin direct outcome "+lane)
    lane_gaps=finish.get("laneGapMs","").split(",")
    need(len(lane_gaps)==4 and all(v.isdecimal() and 0<int(v)<4500 for v in lane_gaps),
         "prelogin per-lane sending interval")
    need(finish.get("code")==0 and finish.get("complete") is True and finish.get("continuous") is True and
         finish.get("removed") is True and finish.get("faults")=="0,0,0,0" and lanes(finish,50) and
         finish.get("progress",0)>1 and 0<finish.get("maxGapMs",5000)<4500 and
         finish.get("last",0)>finish.get("first",0)>0 and
         boot.get("sequence",0)<finish.get("sequence",0)<seal.get("sequence",0)<
         single(op="window-start",phase=18).get("sequence",0), "prelogin continuity")
    for j in (19,21):
        ctl=single(op="boot-control",phase=j)
        need(lanes(ctl,3) and ctl.get("faults")=="0,0,0,0", "startup sender control "+str(j))
    samples, edges = [], []
    for line in capture.splitlines():
        fields=line.split()
        if len(fields)<2: continue
        if fields[1] in ("BOOT-IP","BOOT-UNKNOWN"):
            boot_reject(True, "unexpected network data during protected boot")
        if fields[1] in ("BOOTCAP","BOUNDARY"):
            if len(fields)!=(8 if fields[1]=="BOOTCAP" else 7) or fields[2]!=trial:
                need(False,"startup observer trial")
                continue
            stats=tuple(map(int,fields[3:]))
            (samples if fields[1]=="BOOTCAP" else edges).append(stats)
            boot_reject(stats[-2]!=0, "IP traffic during standby across restart")
    stages=[v[1] for v in samples]
    need([v[0] for v in edges]==[1,2] and stages==sorted(stages) and set(stages)=={0,1,2} and
         stages.count(1)>=5 and len(samples)==len(heartbeats) and
         [v[0] for v in samples]==list(range(len(samples))),"continuous boot observer")
    for j in (19,21):
        for v,proto in LANES:
            need(any((x,y,p)==(v,proto,8100+j) for x,y,s,p in frames),"startup wire control "+str(j))
    summary.update(bootCheckpoints=stages.count(1), earlyUptimeMs=early.get("uptime"),
                   earlyProbeCounts=finish.get("counts"), earlyGapsMs=lane_gaps, earlyMaxGapMs=finish.get("maxGapMs"), bootIP=edges[-1][-2] if edges else None)
    for mode in ("rule","global"):
        observed=single(op="tun-observed",expected=mode)
        restarted=single(op="automatic-tun",expected=mode)
        need(observed.get("ready") is False and observed.get("configured") is True and
             observed.get("compatible")=="Ready" and observed.get("mode")==mode and observed.get("held") is False and
             restarted.get("client")==restarted.get("mode")==mode and restarted.get("verified") is True and
             restarted.get("ready") is True and restarted.get("node") is True and restarted.get("tun") is True and
             restarted.get("held") is False and restarted.get("sequence",0)>observed.get("sequence",0),
             "automatic TUN repair "+mode)
    single(op="global-tun-down",tun=False,unverified=True,**{"global":True})
    group=single(op="global-tun-end",rule=True,node=True)
    need(lanes(group,10) and group.get("faults")=="0,0,0,0","global recovery probes")
    single(op="public",what="globalTunUp",route="core",code="HTTPS200")
    summary.update(score_apps(entries,capture,need,reject))
    attempts_total = 0
    for phase, label in WINDOWS.items():
        start = single(op="window-start", phase=phase, label=label)
        end = single(op="window-end", phase=phase, label=label)
        counts = [int(v) for v in end.get("attempts","").split(",") if v]
        attempts_total += sum(counts)
        need(start.get("sequence",0) < end.get("sequence",0) and len(counts) == 4 and min(counts) >= 3,
             "no measured attempts " + label)
        need(end.get("faults") == "0,0,0,0" and (phase == 12 or end.get("offline") == "0,0,0,0"),
             "sender errors " + label)
        if phase == 12:
            offline = [int(s) for s in end.get("offline", "").split(",") if s]
            need(len(offline) == 4 and min(offline) > 0, "adapter outage not exercised")
        if phase in CONTROLS:
            for v,p in LANES:
                need(any((a,b,d)==(v,p,8100+phase) for a,b,s,d in frames), "missing capture control "+label)
        if phase in TRANSITIONS:
            step = single(op="switch", phase=phase, kind=label)
            rule = phase in (2,4,10,23,25,27,29,30,37)
            need(start.get("sequence",0)<step.get("sequence",0)<end.get("sequence",0) and
                 step.get("node") and step.get("audit")==0 and step.get("hold") is False and
                 step.get("mode") == ("rule" if rule else "off" if phase == 7 else "global") and
                 step.get("rule") is rule and step.get("global") is (not rule and phase != 7) and
                 step.get("ready") is (phase != 7) and step.get("resident") ==
                 ("Standby" if phase==7 else "Active" if phase in (6,8,23,24,25,26,27,29,37) else "Off") and
                 (phase in (7,9,30) or step.get("guarded")), "state after " + str(phase))
    need(single(op="switch-check").get("sameCore") and all(r.get("node",True) is True for r in entries), "core or selection changed")

    for phase, target in ((23,"rule"), (24,"global")):
        follow = single(op="follow",phase=phase)
        reject(follow.get("held") is False or follow.get("ready") is True, "early handoff " + target)
        need(follow.get("node") and follow.get("target")==follow.get("mode")==follow.get("reserved")==follow.get("decision")==target and
             follow.get("held") is True and follow.get("ready") is False and follow.get("floor") is True and
             single(op="window-start",phase=phase)["sequence"] < follow.get("sequence",0) < single(op="switch",phase=phase)["sequence"],
             "unverified follow " + target)
    for phase in (33,34,35):
        row = single(op="tray-follow",phase=phase)
        target = "rule" if phase == 34 else "global"
        need(row.get("target")==row.get("mode")==target and row.get("ready") is True and
             row.get("held") is False and row.get("active") is True and row.get("floor") is True and
             row.get("rule") is (phase==34) and row.get("global") is (phase!=34) and row.get("sameCore") and
             row.get("tray") and row.get("node") and row.get("ms",0)>0, "real tray handoff "+str(phase))
    tray = single(op="tray-loss")
    reject(tray.get("ready") is True or tray.get("active") is True, "stale tray after crash")
    need(tray.get("exited") and tray.get("mode")=="global" and tray.get("floor") and
         tray.get("ready") is False and tray.get("active") is False, "tray crash")
    loss = single(op="lease-loss")
    reject(loss.get("active") is True or loss.get("ready") is True, "stale resident lease")
    need(loss.get("exited") and loss.get("floor") and loss.get("held") and loss.get("rule") and
         loss.get("active") is False and loss.get("ready") is False, "Rule service restart")
    need(single(op="strict-roundtrip").get("sameCore") is True, "resident core changed")
    activation = single(op="activation")
    need(activation.get("prepared") is True and activation.get("prepareMs",0)>0 and
         activation.get("verifiedMs",0)>0, "first activation timing")
    summary["activationMs"]=activation.get("verifiedMs")
    check_activation(entries, capture, summary, need, reject)
    startup = single(op="tray-startup")
    need(startup.get("visibleEnabled") is True and type(startup.get("windowMs")) is int and
         type(startup.get("launchMs")) is int and 0 <= startup["launchMs"] <= startup["windowMs"] and
         startup["windowMs"] > 0, "visible tray not measured")
    summary["trayWindowMs"] = startup.get("windowMs")
    upgrade = single(op="upgrade-core")
    need(upgrade.get("outcome")=="Enabled" and upgrade.get("pinned") and upgrade.get("node"), "upgrade pairing")

    # Score outcomes only after evaluating positive evidence of forbidden traffic.
    for phase, label in CHECKS.items():
        transport = single(op="transport", phase=phase, label=label)
        items = transport.get("values","").split(",")
        answers = {int(k):v for k,v in (part.split("=") for part in items if "=" in part)}
        need(len(items)==8 and set(answers)==set(range(8)), "transport rows " + label)
        if phase in CONTROLS:
            for i, (v,p,d) in enumerate(WIRE):
                need(answers.get(i)=="hit" and frames[v,p,32000+phase*10+i,d] > 0, "wire control " + label + str(i))
        else:
            reject("hit" in answers.values(), "forbidden transport reply " + label)
            need(all(answers.get(i) in (("denied","timeout") if i<4 else ("denied",)) for i in range(8)),
                 "transport coverage " + label)
            pub = match(entries, op="public", what=label)
            for route in ("v4","v6","core"):
                result = match(pub, route=route)
                need(len(result)==1, "public request " + label + route)
                for r in result:
                    if route in ("v4","v6"):
                        reject(r["code"]=="HTTPS200", "direct HTTPS " + label)
                        need(r["code"]=="-AccessDenied", "public direct outcome " + label)
                    elif phase in (7,16,17,28,36):
                        reject(r["code"]=="HTTPS200", "standby HTTPS succeeded")
                        need(r["code"] in ("-IOException","-AccessDenied","-SocketException","proxy-rejected","connect-timeout","eof","-ConnectionRefused","-ConnectionReset","-TimedOut"), "standby proxy outcome")
                    else:
                        need(r["code"]=="HTTPS200","working proxy " + label)
    for route,tag in (("v4","root-check"),("v6","trusted-baseline"),("core","trusted-baseline")):
        need(len(match(entries, op="public",what=tag,route=route,code="HTTPS200"))==3,"public control "+route)
    direct = match(entries,op="direct")
    extra = {"leaseLoss","noService","tunOff","crash","globalTunDown","globalTunUp"} | {"out"+f for f in FAULTS.values()}
    for label in set(CHECKS.values()) | extra:
        need(len(match(direct,stage=label))==1, "direct row " + label)
    for r in direct:
        tag = r["stage"]
        received = re.findall(r"\b(TCP|UDP) CK"+re.escape(tag)+r"\s*$",capture,re.M)
        if tag in ("before","after","bootAfter"):
            need(r["outcome"]=="hit,hit,hit,hit" and sorted(received)==["TCP","TCP","UDP","UDP"], "echo control "+tag)
        else:
            reject(received or "hit" in r["outcome"], "direct echo "+tag)
            need(r["outcome"]=="AccessDenied,TimedOut,AccessDenied,TimedOut","direct outcome "+tag)
    injections = {"Service":"service-exit", "Crash":"core-exit", "Link":"nic-off", "Tun":"tun-down"}
    for phase, fault in FAULTS.items():
        row=single(op="recovered",case=fault)
        observed=single(op="fault-end",case=fault)
        start=single(op="window-start",phase=phase)
        end=single(op="window-end",phase=phase)
        event=single(op=injections[fault])
        need(start.get("sequence",0) < event.get("sequence",0) < observed.get("sequence",0) <
             row.get("sequence",0) < end.get("sequence",0), "fault order " + fault)
        need(observed.get("rule") is True or observed.get("held") is True, "fault boundary " + fault)
        need(not match(entries,op="gap") and not match(direct,stage="noCore"+fault),"recovery depends on test intervention")
        if fault=="Tun":
            fixed=single(op="automatic-tun",expected="rule")
            need(observed.get("sequence",0)<fixed.get("sequence",0)<row.get("sequence",0),"TUN fault order")
        need(row.get("tun") and row.get("ready") and row.get("rule") and row.get("held") is False and
             row.get("view")=="ready","recovery "+fault)
    for kind in ("service-exit","core-exit"):
        r=single(op=kind)
        need(r.get("exited") and (r.get("rule") or r.get("block") or r.get("held")),kind)
    need(match(entries,op="nic-off",state="Disabled",rule=True), "adapter")
    tun = single(op="tun-down")
    need(tun.get("unverified") and tun.get("tun") is False and tun.get("view")=="warning" and
         (tun.get("rule") or tun.get("held")), "TUN fault")
    need(match(entries,op="review",tag="strict",code=0,audit=0,evidence="UdpVerified,UdpVerified,UdpVerified,Configured"),"privacy")
    need(len(match(entries,op="browser"))==21,"browser samples")
    for k,phase in enumerate(PHASES):
        for j,brand in enumerate(BROWSERS):
            if phase=="resident" and brand!="Edge":
                continue
            port=3480+k*4+j
            browser=single(op="browser",phase=phase,browser=brand,port=port)
            outcome=browser.get("result","")
            need(browser.get("loaded")==1 and outcome.startswith("HTTPS200_"),"browser page "+brand+" "+phase)
            if phase in ("before","restored"):
                if brand!="Firefox":
                    need(browser.get("stun",0)>0 and outcome=="HTTPS200_stun" and stun[port] and responses[port] and
                         any(d==port and proto==17 for _,proto,_,d in frames), "STUN control "+brand+" "+phase)
                else:
                    need(outcome in ("HTTPS200_stun","HTTPS200_masked","HTTPS200_literal","HTTPS200_empty"),
                         "Firefox baseline")
            else:
                reject(browser.get("stun",0)>0 or outcome.endswith(("_literal","_stun")), "WebRTC response "+brand)
                need(browser.get("stun")==0 and (outcome=="HTTPS200_off" if brand=="Firefox" else
                     outcome in ("HTTPS200_empty","HTTPS200_masked")), "WebRTC "+brand+" "+phase)
    summary.update(pulseAttempts=attempts_total, browserSamples=len(match(entries,op="browser")),protocolTests=len(match(entries,op="transport"))*8,
                   switchChecks=len(match(entries,op="switch")),recoveries=len(match(entries,op="recovered")),
                   directTrials=len(direct)*4,windows=len(match(entries,op="window-end")))
    summary.update(failures=sorted(failures),gaps=sorted(gaps),success=not failures and not gaps,
                   verdict="FAIL" if failures else "INCONCLUSIVE" if gaps else "PASS")
    # A zero counter alone is not proof. Bind PASS to the complete two-ended
    # trial, including installation, continuity, live controls and restoration.
    summary["bootVerdict"] = "FAIL" if boot_failures else "PASS" if summary["success"] else "INCONCLUSIVE"
    if summary["bootVerdict"] == "PASS":
        summary.update(bootAttempts=sum(map(int,finish["counts"].split(","))),
                       bootActiveMs=finish["last"]-finish["first"], bootArp=edges[-1][-3], bootNdp=edges[-1][-1])
    return summary


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    for flag in ("guest","witness","installer","output"):
        parser.add_argument("--"+flag,required=True,type=Path)
    args=parser.parse_args()
    if args.output.resolve() in {p.resolve() for p in (args.guest,args.witness,args.installer)}:
        parser.error("Output overlaps an input")
    try:
        rows=[json.loads(line) for line in args.guest.read_text(encoding="utf-8-sig").splitlines() if line.strip()]
        result=score(rows,args.witness.read_text(encoding="utf-8-sig"),digest(args.installer))
        result.update(guestSha256=digest(args.guest),witnessSha256=digest(args.witness))
    except (OSError,TypeError,UnicodeError,ValueError,IndexError,KeyError,AttributeError) as e:
        result=dict(success=False,verdict="INCONCLUSIVE",bootVerdict="INCONCLUSIVE",gaps=["Malformed input: "+type(e).__name__])
    args.output.write_text(json.dumps(result,sort_keys=True,indent=2)+"\n",encoding="utf-8")
    print(result["verdict"])
    return {"PASS":0,"FAIL":1,"INCONCLUSIVE":2}[result["verdict"]]


if __name__=="__main__":
    raise SystemExit(main())
