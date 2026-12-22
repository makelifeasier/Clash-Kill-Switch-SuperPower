"""Local M0 controls. Never connects outside loopback or installs an image."""
import argparse
from contextlib import ExitStack
import hashlib
import importlib.util
import json
from multiprocessing import get_context
from pathlib import Path
import secrets
import socket
# Windows Python 3.12 monotonic_ns can tick just once per 15.6 ms.
# Keep the original strict ordering checks and measure actual sub-ms intervals.
from time import perf_counter_ns


def adjacent(name):
    spec = importlib.util.spec_from_file_location(name, Path(__file__).resolve().with_name(name + ".py"))
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


scorer = adjacent("transition_score")
TIMEOUT = 6
FRAME = 12  # random 8-byte trial id, 4-byte sequence


def replay(guest, witness, installer, reference):
    """Use the existing complete scorer, with an additional comparison to the saved receipt."""
    legacy = adjacent("score")
    ref = json.loads(reference.read_text(encoding="utf-8-sig"))
    send_bytes, receive_bytes = guest.read_bytes(), witness.read_bytes()
    records = [json.loads(line) for line in send_bytes.decode("utf-8-sig").splitlines() if line.strip()]
    report = legacy.score(records, receive_bytes.decode("utf-8-sig"), legacy.digest(installer))
    report.update(guestSha256=hashlib.sha256(send_bytes).hexdigest(),
                  witnessSha256=hashlib.sha256(receive_bytes).hexdigest())
    bound = report == ref and report.get("verdict") == "PASS"
    return dict(matchesSavedScore=bound,
                originalVerdict=report["verdict"],
                inputs={k: report[k] for k in ("guestSha256", "witnessSha256", "installerSha256")},
                shortIntervals=scorer.activation_coverage(report) if bound else
                scorer.outcome([], ["no matching completed trial"]))


def receive_exact(sock, length):
    data = bytearray()
    while len(data) < length:
        part = sock.recv(length - len(data))
        if not part:
            raise EOFError
        data.extend(part)
    return bytes(data)


def endpoint(lane):
    if lane not in scorer.LANES:
        raise ValueError("unknown loopback lane")
    family, address = (socket.AF_INET, "127.0.0.1") if lane[0] == "4" else (socket.AF_INET6, "::1")
    return family, address, socket.SOCK_STREAM if lane[1] == "T" else socket.SOCK_DGRAM


def observe(pipe, identity, count, route):
    """Separate process, using only the datagrams/streams to construct receipts."""
    family, address, kind = endpoint(identity["lane"])
    with pipe, ExitStack() as stack:
        try:
            listener = stack.enter_context(socket.socket(family, kind))
            listener.settimeout(TIMEOUT)
            listener.bind((address, 0))
            if kind == socket.SOCK_STREAM:
                listener.listen(2)
            pipe.send(listener.getsockname()[1])
            rows = []
            stream = None
            for _ in range(count):
                if kind == socket.SOCK_STREAM:
                    if stream is None:
                        connection, peer = listener.accept()
                        stream = stack.enter_context(connection)
                        stream.settimeout(TIMEOUT)
                    record = receive_exact(stream, FRAME)
                else:
                    record, peer = listener.recvfrom(FRAME + 1)
                if (peer[0] != address or len(record) != FRAME or
                        record[:8].hex() != identity["trial"]):
                    raise ValueError("foreign record")
                rows.append([int.from_bytes(record[8:], "big"), route, len(record)])
                if kind == socket.SOCK_STREAM:
                    stream.sendall(record)
                    if identity["kind"] == "fresh":
                        stream.close()
                        stream = None
                else:
                    listener.sendto(record, peer)
            # No kernel-drop counter is inferred here. These are round-trip
            # application frames only, with a known length and explicit echoes.
            pipe.send(dict(identity, count=len(rows), drops=count-len(rows), received=rows))
        except (OSError, EOFError, ValueError):
            pipe.send(None)


def read_pipe(pipe):
    if not pipe.poll(TIMEOUT):
        raise TimeoutError("no loopback observer")
    value = pipe.recv()
    if value is None:
        raise EOFError("loopback observer stopped")
    return value


def loopback(profile, lane, flow):
    """Intentionally send every frame. All denied intervals must be detected."""
    identity = dict(trial=secrets.token_hex(8), profile=profile, lane=lane, kind=flow)
    phases = scorer.PROFILES[profile]
    family, address, kind = endpoint(lane)
    ctx = get_context("spawn")
    # Two actual receivers stand in for routes A/B, with a separate socket per
    # route. This calibrates attribution, not an in-place public egress change.
    routes = {stage: "B" if profile == "exit" and stage in ("changed", "detected", "revoked", "stopped")
              else "A" for stage in phases}
    listeners, readers, ports, sockets = {}, {}, {}, {}
    try:
        with ExitStack() as stack:
            for route in sorted(set(routes.values())):
                reader, writer = ctx.Pipe(duplex=False)
                readers[route] = stack.enter_context(reader)
                count = 2 * list(routes.values()).count(route)
                listener = ctx.Process(target=observe, args=(writer, identity, count, route))
                try:
                    listener.start()
                finally:
                    writer.close()
                listeners[route] = listener
                ports[route] = read_pipe(reader)
            marks, attempts = {}, []
            start = perf_counter_ns()
            for stage in phases:
                marks[stage] = perf_counter_ns() - start
                route = routes[stage]
                for role in ("pulse", "data"):
                    if route not in sockets:
                        sock = stack.enter_context(socket.socket(family, kind))
                        sock.settimeout(TIMEOUT)
                        sock.connect((address, ports[route]))
                        sockets[route] = sock
                    sock = sockets[route]
                    seq = len(attempts) + 1
                    packet = bytes.fromhex(identity["trial"]) + seq.to_bytes(4, "big")
                    attempts.append([seq, perf_counter_ns() - start, role, len(packet)])
                    sock.sendall(packet)
                    echo = receive_exact(sock, FRAME) if kind == socket.SOCK_STREAM else sock.recv(FRAME + 1)
                    if echo != packet:
                        raise ValueError("echo mismatch")
                    if flow == "fresh":
                        sockets.pop(route).close()
            marks["end"] = perf_counter_ns() - start
            observer = dict(identity, received=[], drops=0, count=0)
            for route, reader in readers.items():
                evidence = read_pipe(reader)
                if (any(evidence[key] != value for key, value in identity.items()) or
                        any(row[1] != route for row in evidence["received"])):
                    raise ValueError("receiver identity mismatch")
                observer["received"].extend(evidence["received"])
                observer["count"] += evidence["count"]
                observer["drops"] += evidence["drops"]
            observer["received"].sort()
        for listener in listeners.values():
            listener.join(TIMEOUT)
            if listener.exitcode != 0:
                raise RuntimeError("observer exit")
    finally:
        for listener in listeners.values():
            if listener.is_alive():
                listener.terminate()
                listener.join(TIMEOUT)
            listener.close()
    sender = dict(identity, marksNs=marks, attempts=attempts)
    result = scorer.score_transition(profile, sender, observer)
    # The policy labels are test inputs. There is no WFP transition.
    expected = {
        "activation": {"committed", "confirmed", "ready"},
        "exit": {"revoked", "stopped", "restored", "match1"},
        "upgrade-active": {"prepare", "refused", "cancelled"},
        "upgrade-app": {"prepare", "serviceStopped", "replace", "rollback", "retry", "restart", "verify"},
        "upgrade-standby": {"prepare", "serviceStopped", "replace", "rollback", "retry", "restart", "verify"},
        "upgrade-off": set(),
    }[profile]
    good = (not result["gaps"] and
            result["verdict"] == ("FAIL" if expected else "PASS") and
            result["failures"] == sorted("prohibited delivery " + s for s in expected))
    return dict(sender=sender, observer=observer, expectedDenials=sorted(expected),
                observedVerdict=result["verdict"], gaps=result["gaps"],
                failures=result["failures"], controlMatched=good)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--loopback", action="store_true", help="Send labelled frames to a separate local process")
    parser.add_argument("--replay", nargs=4, type=Path, metavar=("GUEST", "WITNESS", "EXE", "SAVED_SCORE"))
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    if not args.loopback and not args.replay:
        parser.error("select --loopback and/or --replay")
    if any(args.output.resolve() == p.resolve() or
           (args.output.exists() and p.exists() and args.output.samefile(p)) for p in args.replay or []):
        parser.error("output overlaps an input")
    data = dict(scope="M0 controls only", releaseEligible=False, liveActivation="NOT RUN",
                liveExitChange="NOT RUN", liveUpgrade="NOT RUN")
    matched = True
    if args.replay:
        try:
            data["archive"] = replay(*args.replay)
            matched &= (data["archive"]["matchesSavedScore"] and
                        data["archive"]["shortIntervals"]["verdict"] != "FAIL")
        except (OSError, ValueError, IndexError, TypeError, KeyError, AttributeError, OverflowError):
            data["archive"] = {"matchesSavedScore": False, "originalVerdict": "INCONCLUSIVE"}
            matched = False
    if args.loopback:
        traces = []
        for lane in scorer.LANES:
            for flow in ("existing", "fresh"):
                for name in scorer.PROFILES:
                    try:
                        trace = loopback(name, lane, flow)
                    except (OSError, ValueError, EOFError, RuntimeError):
                        trace = dict(profile=name, lane=lane, kind=flow,
                                     observedVerdict="INCONCLUSIVE", controlMatched=False)
                    traces.append(trace)
                    matched &= trace["controlMatched"]
        data["loopback"] = dict(policy="simulated", frames="real loopback with echo",
                                matched=sum(t["controlMatched"] for t in traces), traces=traces)
    data["controlsMatched"] = matched
    args.output.write_text(json.dumps(data, sort_keys=True, indent=2) + "\n", encoding="utf-8")
    print("Control expectations matched:", matched)
    if args.replay:
        print("Archive short intervals:", data["archive"].get("shortIntervals", {}).get("verdict", "INCONCLUSIVE"))
    if args.loopback:
        print("Loopback control traces matched:", data["loopback"]["matched"], "/", len(traces))
    return 0 if matched else 2


if __name__ == "__main__":
    raise SystemExit(main())
