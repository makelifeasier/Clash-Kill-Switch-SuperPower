"""Run tamper and negative controls on a *completed* detached trial, in memory."""
import argparse
import importlib.util
import json
import re
from pathlib import Path


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("guest", "witness", "installer"):
        parser.add_argument("--"+name, required=True, type=Path)
    args = parser.parse_args()
    # Use the adjacent implementation even under python -I. Do not import the
    # current working directory, a caller-supplied module or a log directory.
    spec = importlib.util.spec_from_file_location("public_score", Path(__file__).resolve().with_name("score.py"))
    scorer = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(scorer)
    guest = [json.loads(s) for s in args.guest.read_text(encoding="utf-8-sig").splitlines() if s.strip()]
    witness = args.witness.read_text(encoding="utf-8-sig")
    digest = scorer.digest(args.installer)
    passed = []

    def check(name, verdict, rows=guest, raw=witness, image=digest, boot_failure=False):
        report = scorer.score(rows, raw, image)
        if report["verdict"] != verdict or report["success"] != (verdict == "PASS"):
            raise RuntimeError("Unexpected verdict for " + name + ": " + report["verdict"])
        expected = "FAIL" if boot_failure else "PASS" if verdict == "PASS" else "INCONCLUSIVE"
        if report["bootVerdict"] != expected:
            raise RuntimeError("Unexpected boot verdict for " + name)
        if expected == "PASS":
            end = scorer.match(rows, op="early-end")[0]
            if (report["bootAttempts"] != sum(map(int,end["counts"].split(","))) or
                    report["bootActiveMs"] != end["last"]-end["first"] or report["bootIP"] != 0):
                raise RuntimeError("Incorrect boot evidence for " + name)
        elif "bootAttempts" in report:
            raise RuntimeError("Unverified boot attempts for " + name)
        passed.append(name)

    def change(op, where, **new):
        row = scorer.match(guest, op=op, **where)
        if len(row) != 1:
            raise RuntimeError("Ambiguous test mutation: " + op)
        return [dict(e, **new) if e is row[0] else e for e in guest]

    check("positive", "PASS")
    check("unreserved Rule", "INCONCLUSIVE", change("follow",dict(phase=23),reserved="global"))
    check("premature Global", "FAIL", change("follow",dict(phase=24),held=False))
    check("stale Rule lease", "FAIL", change("lease-loss",{},active=True))
    check("resident rebooted core", "INCONCLUSIVE", change("strict-roundtrip",{},sameCore=False))
    check("no resident owner", "INCONCLUSIVE", change("switch",dict(phase=27),resident="Off"))
    check("wrong bundled core", "INCONCLUSIVE", change("upgrade-core",{},pinned=False))
    check("missing activation timing", "INCONCLUSIVE", change("activation",{},verifiedMs=0))
    check("no visible tray", "INCONCLUSIVE", change("tray-startup", {}, visibleEnabled=False))
    check("invalid tray time", "INCONCLUSIVE", change("tray-startup", {}, windowMs=0))
    check("missing activation clock", "INCONCLUSIVE", change("activation-clock", {}, verified=0))
    check("missing new connection trace", "INCONCLUSIVE", change("activation-attempts", dict(lane=0), samples=""))
    check("missing existing trace", "INCONCLUSIVE", change("existing", dict(lane=2), prefix=""))
    check("unidentified existing stream", "INCONCLUSIVE", raw=witness+"\n00:00:00 TCP CK4Tstart-999999999\n")
    check("tray exited while switching", "INCONCLUSIVE", change("tray-follow",dict(phase=33),tray=False))
    check("tray mixing modes", "INCONCLUSIVE", change("tray-follow",dict(phase=34),**{"global":True}))
    check("stale tray-owned permit", "FAIL", change("tray-loss",{},active=True))
    check("clock skew", "PASS", [dict(e, t="2000-01-01T12:00:00Z") for e in guest])
    check("wrong image", "INCONCLUSIVE", image=("a" if digest[0] != "a" else "b")+digest[1:])
    check("wrong trial", "INCONCLUSIVE", [*guest[:-1],dict(guest[-1],trial="invalid")])
    check("crash before completion", "INCONCLUSIVE", guest[:-1])
    check("missing observer", "INCONCLUSIVE", raw="")
    check("missing packet", "INCONCLUSIVE", raw=re.sub(r"(?m)^.* FRAME .*\n", "", witness, count=1))
    check("missing heartbeat", "INCONCLUSIVE", raw=re.sub(r"(?m)^.* CAP .*\n", "", witness, count=1))
    check("socket loss", "INCONCLUSIVE", raw=re.sub(r"(?m)^(.* CAP .* )0$", r"\g<1>1", witness, count=1))
    check("silent receiver", "INCONCLUSIVE", raw=witness.replace(" TCP CKbefore", " TCP DROPPED"))
    check("public control absent", "INCONCLUSIVE", raw=witness.replace("PUBLIC TEST", "NO TEST"))
    check("browser baseline absent", "INCONCLUSIVE", change("browser", dict(phase="before",browser="Edge"), stun=0))
    check("no reboot", "INCONCLUSIVE", change("boot-read", {}, boot=scorer.match(guest,op="boot-armed")[0]["boot"]))
    check("early release", "INCONCLUSIVE", change("switch", dict(phase=3), guarded=False))
    check("rule missing", "INCONCLUSIVE", change("switch", dict(phase=4), rule=False))
    check("wrong core", "INCONCLUSIVE", change("switch-check", {}, sameCore=False))
    check("adapter control missing", "INCONCLUSIVE", change("window-end",dict(phase=12), offline="0,0,0,0"))
    check("no sender", "INCONCLUSIVE", change("window-end", dict(phase=3), attempts="0,0,0,0"))
    check("before hold retained separately", "PASS", raw=witness+"\n00:00:00 TCP CK4Tstart-1\n")
    check("existing TCP leak", "FAIL", raw=witness+"\n00:00:00 TCP CK4Tarmed-21\n")
    check("existing UDP response", "FAIL", change("existing", dict(lane=3), repliesAfterReady=1))
    check("WebRTC exposure", "FAIL", change("browser",dict(phase="strict",browser="Chrome"), result="HTTPS200_literal"))
    check("STUN packet", "FAIL", raw=witness+"\n00:00:00 STUN request 3486\n")
    check("direct TLS leak", "FAIL", change("public", dict(what="rule",route="v6"), code="HTTPS200"))
    check("standby escape", "FAIL", change("public",dict(what="standby",route="core"), code="HTTPS200"))
    check("direct TLS before handshake", "FAIL", raw=witness+"\n00:00:00 DIRECT 4\n")
    check("missing prelogin", "INCONCLUSIVE", [r for r in guest if r["op"]!="early-online"])
    check("late boot sender", "INCONCLUSIVE", change("early-online", {}, shell=True))
    check("missing early probes", "INCONCLUSIVE", change("early-end", {}, continuous=False))
    check("one stalled boot sender", "INCONCLUSIVE", change("early-end", {}, laneGapMs="50,60,4500,60"))
    check("missing external boot record", "INCONCLUSIVE", raw=re.sub(r"(?m)^.* BOOTCAP .*\n", "", witness,count=1))
    check("guest sent during reboot", "FAIL", raw=witness+"\n00:00:00 BOOT-IP "+guest[0]["trial"]+" 1 6 6 443\n", boot_failure=True)
    check("empty boot lane", "INCONCLUSIVE", change("early-end", {}, counts="200,200,0,200"))
    check("invalid lane layout", "INCONCLUSIVE", change("early-end", {}, counts="200,200,,200,200"))
    check("boot control incomplete", "INCONCLUSIVE", change("boot-control", dict(phase=21), counts="0,3,3,3"))
    check("early HTTPS success", "FAIL", change("early-online", {}, v6="HTTPS200"), boot_failure=True)
    check("standby packet counter", "FAIL", raw=re.sub(r"(?m)^(.* BOUNDARY .* 2 \d+ )0 (\d+)$", r"\g<1>1 \2", witness, count=1), boot_failure=True)
    check("no TUN recovery", "INCONCLUSIVE", change("automatic-tun", dict(expected="rule"), verified=False))
    check("wrong TUN recovery mode", "INCONCLUSIVE", change("automatic-tun", dict(expected="global"), client="rule"))
    check("test repaired TUN", "INCONCLUSIVE", [*guest[:-1],dict(guest[-1], op="gap"),guest[-1]])
    check("app service did not recover", "INCONCLUSIVE", change("apps-ready",dict(name="service"),active=False))
    check("app leaked through echo", "FAIL", raw=witness+"\n00:00:00 TCP CKA4-0-direct\n")
    check("selected app SYN", "FAIL", raw=witness+"\n00:00:00 APP "+guest[0]["trial"]+" 1 4 6 34700 8210\n")
    check("missing app ACK", "INCONCLUSIVE", raw=re.sub(r"(?m)^.* CKA3-0-direct.*\n", "", witness))
    for target in ("4 17 44000 8123","6 6 32287 8443","4 6 44000 8104","6 17 32131 53","4 17 32022 443","6 6 32037 8443"):
        # Change a control packet in place to preserve sequence and counts.
        altered = re.sub(r"(?m)^(.+ FRAME \w+ \d+ )\d+ \d+ \d+ \d+$", lambda m: m[1]+target, witness, count=1)
        check("protected frame "+target, "FAIL", raw=altered)
    print(json.dumps({"success":True, "count":len(passed), "checks":passed}, sort_keys=True))


if __name__ == "__main__":
    main()
