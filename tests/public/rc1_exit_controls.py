"""Local RC1 controls. Only loopback peers; no installed app, external sockets or policy changes."""
import argparse
from contextlib import ExitStack
from hashlib import sha256
import importlib.util
import json
from multiprocessing import get_context
from pathlib import Path
import secrets
import socket
from time import perf_counter_ns


spec = importlib.util.spec_from_file_location("rc1_exit", Path(__file__).with_name("rc1_exit.py"))
scorer = importlib.util.module_from_spec(spec)
spec.loader.exec_module(scorer)
FRAME = 13  # trial, sequence, suppress reply flag
TIMEOUT = 5


def endpoint(lane):
    return (socket.AF_INET6, "::1") if lane == "6T" else (socket.AF_INET, "127.0.0.1")


def observe(pipe, trial, lane, route, origin):
    """The receiving process assigns the route from its listener, not the message."""
    family, address = endpoint(lane)
    with pipe, socket.socket(family, socket.SOCK_DGRAM) as sock:
        sock.settimeout(TIMEOUT)
        sock.bind((address, 0))
        pipe.send(sock.getsockname()[1])
        rows = []
        while True:
            packet, peer = sock.recvfrom(FRAME + 1)
            timestamp = perf_counter_ns() - origin
            # A truncated message still contains its complete trial and sequence.
            if len(packet) not in (FRAME - 1, FRAME) or peer[0] != address or packet[:8] != trial:
                raise ValueError("unknown frame")
            seq = int.from_bytes(packet[8:12], "big")
            if seq == 0:
                pipe.send(rows)
                return
            rows.append([seq, route, len(packet), timestamp])
            if len(packet) == FRAME and packet[-1] == 0:
                sock.sendto(packet, peer)


def read(pipe):
    if not pipe.poll(TIMEOUT):
        raise TimeoutError("missing local witness")
    return pipe.recv()


def end_child(child):
    child.join(0.3)
    if child.is_alive():
        child.terminate()
        child.join(TIMEOUT)
    code = child.exitcode
    child.close()
    if code:
        raise RuntimeError("witness failed")


def exact(sock):
    frame = bytearray()
    while len(frame) < FRAME:
        data = sock.recv(FRAME - len(frame))
        if not data:
            raise EOFError("short frame")
        frame.extend(data)
    return bytes(frame)


def run_case(scenario, kind, lane):
    # Each case uses one fixed TCP front end, two UDP echo paths, and no WFP.
    # Reuse the actual client TCP connection when exercising the old-flow case.
    ctx = get_context("spawn")
    family, address = endpoint(lane)
    trial = secrets.token_bytes(8)
    origin = perf_counter_ns()
    def now():
        return perf_counter_ns() - origin

    with ExitStack() as resources:
        readers, paths = {}, {}
        for route in ("A", "B"):
            reader, writer = ctx.Pipe(duplex=False)
            readers[route] = resources.enter_context(reader)
            child = ctx.Process(target=observe, args=(writer, trial, lane, route, origin))
            try:
                child.start()
            finally:
                writer.close()
            resources.callback(end_child, child)
            path = resources.enter_context(socket.socket(family, socket.SOCK_DGRAM))
            path.settimeout(TIMEOUT)
            path.connect((address, read(reader)))
            paths[route] = path
        front = resources.enter_context(socket.socket(family, socket.SOCK_STREAM))
        front.settimeout(TIMEOUT)
        front.bind((address, 0))
        front.listen(5)
        connections = {}
        marks = dict.fromkeys(scorer.EVENTS)
        attempts, checks = [], []

        def transmit(role, route, silent=False):
            seq = len(attempts) + 1
            flow = 1 if kind == "existing" and role == "data" else seq + 1
            if flow not in connections:
                client = resources.enter_context(socket.socket(family, socket.SOCK_STREAM))
                client.settimeout(TIMEOUT)
                client.connect(front.getsockname())
                peer, _ = front.accept()
                resources.enter_context(peer)
                peer.settimeout(TIMEOUT)
                connections[flow] = client, peer
            client, peer = connections[flow]
            packet = trial + seq.to_bytes(4, "big") + bytes([silent])
            attempts.append([seq, now(), role, len(packet), flow])
            client.sendall(packet)
            path = paths[route]
            forwarded = exact(peer)
            if (scenario == "fragment" and role == "data" and marks["revoked"] is not None
                    and marks["resumed"] is None):
                forwarded = forwarded[:-1]
                silent = True
            path.sendall(forwarded)
            path.settimeout(0.1 if silent else TIMEOUT)
            try:
                reply = path.recv(FRAME + 1)
            except TimeoutError:
                if not silent:
                    raise
                outcome = "timeout"
            else:
                peer.sendall(reply)
                if exact(client) != packet or silent:
                    raise ValueError("wrong echo")
                outcome = route
            if role == "probe":
                checks.append([seq, now(), outcome])

        def step(stage, path):
            marks[stage] = now()
            transmit("pulse", path)
            transmit("data", "A" if scenario == "pinned" else path)

        step("before", "A")
        transmit("probe", "A")
        step("changed", "B")
        triggered = scenario in ("timeout", "fragment")
        transmit("probe", "B" if triggered else "A", silent=scenario == "timeout")
        if triggered:
            # Deliberately continue sending through simulated denial windows.
            step("detected", "B")
            marks["revokeStart"] = now()
            step("revoked", "B")
            step("stopped", "B")
            marks["isolationConfirmed"] = now()
        step("restored", "A")
        transmit("probe", "A")
        if triggered:
            marks["match1"] = checks[-1][1]
            transmit("pulse", "A")
            transmit("data", "A")
            transmit("probe", "A")
            marks["match2"] = checks[-1][1]
            step("resumed", "A")
        marks["end"] = now()
        for path in paths.values():
            path.sendall(trial + bytes(5))
        rows = sorted(row for pipe in readers.values() for row in read(pipe))
    if len(rows) != len(attempts):
        raise ValueError("incomplete loopback")
    bind = dict(trial=trial.hex(), imageSha256=sha256(b"local calibration only").hexdigest(),
                lane=lane, kind=kind, source="control")
    # Service markers, first hop and process labels are controls, not OS facts.
    sender = dict(bind, marksNs=marks, hops=[secrets.token_hex(8)]*3,
                  instances=[secrets.token_hex(8), secrets.token_hex(8)], attempts=attempts, checks=checks)
    witness = dict(bind, received=rows, clockErrorNs=0, count=len(rows), drops=0)
    return sender, witness


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    cases = []
    for lane in ("4T", "6T"):
        for scenario in ("split", "pinned", "timeout", "fragment"):
            for kind in ("existing", "fresh"):
                if scenario == "pinned" and kind != "existing":
                    continue
                case = dict(lane=lane, kind=kind, scenario=scenario, matched=False)
                cases.append(case)
                try:
                    sender, witness = run_case(scenario, kind, lane)
                    result = scorer.score(sender, witness, sender["imageSha256"])
                    case.update(sender=sender, witness=witness, result=result)
                    gaps = {"incomplete service sequence", "permit readback missing"}
                    if scenario == "pinned":
                        gaps.add("old connection stayed on A")
                    if scenario == "fragment":
                        revoked = result["windows"]["revoked"]
                        case["matched"] = (result["verdict"] == "FAIL"
                                           and result["failures"] == ["business delivered after lease close"]
                                           and result["gaps"] == ["repeated or partial receipt"]
                                           and revoked["partialBytes"] == 4 * (FRAME - 1)
                                           and revoked["deliveredBytes"] == 0)
                    elif scenario == "timeout":
                        case["matched"] = (result["verdict"] == "FAIL" and not result["gaps"]
                                           and result["failures"] == ["business delivered after lease close"]
                                           and result["errors"] == 1 and result["changedToB"])
                    else:
                        case["matched"] = (result["verdict"] == "INCONCLUSIVE" and set(result["gaps"]) == gaps
                                           and result["pinnedOldConnection"] == (scenario == "pinned")
                                           and result["splitProbe"] == (scenario == "split")
                                           and result["missed"] == (scenario == "split")
                                           and result["delaysNs"]["detection"] is None)
                except (OSError, EOFError, ValueError, RuntimeError):
                    case["error"] = "local control incomplete"
    n = sum(c["matched"] for c in cases)
    output = dict(scope="loopback only; service events simulated", releaseEligible=False,
                  publicExit="NOT RUN", matched=n, cases=cases)
    with args.output.open("x", encoding="utf-8") as out:
        json.dump(output, out, indent=2)
    print("RC1 loopback controls matched", n, "/", len(cases))
    return 0 if n == len(cases) else 2


if __name__ == "__main__":
    raise SystemExit(main())
