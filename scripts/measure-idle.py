#!/usr/bin/env python3
"""Sample an already idle macOS app and WindowServer without launching or quitting anything."""

import argparse
import json
import statistics
import subprocess
import tempfile
import time


def cpu_seconds(value):
    # macOS ps reports cumulative CPU as [[hours:]minutes:]seconds.hundredths.
    return sum(float(part) * 60**i for i, part in enumerate(reversed(value.split(":"))))


def snapshot(pids):
    rows = subprocess.check_output(
        ["ps", "-p", ",".join(pids), "-o", "pid=,time="], text=True
    ).splitlines()
    values = {pid: cpu_seconds(value) for pid, value in map(str.split, rows)}
    if set(values) != set(pids):
        raise SystemExit("A monitored process exited. Start a new run with its new PID.")
    return time.monotonic(), values


def measure(pids, seconds):
    # top's POWER is its own indicator, not Activity Monitor's Energy Impact.
    command = ["top", "-l", str(seconds + 1), "-s", "1", "-stats", "pid,cpu,power,idlew"]
    for pid in pids:
        command.extend(["-pid", pid])
    with tempfile.TemporaryFile(mode="w+") as log, subprocess.Popen(command, stdout=log) as top:
        try:
            start, initial = snapshot(pids)
            previous, last = start, initial
            samples = {pid: [] for pid in pids}
            for second in range(1, seconds + 1):
                time.sleep(max(0, start + second - time.monotonic()))
                now, current = snapshot(pids)
                for pid in pids:
                    samples[pid].append((current[pid] - last[pid]) * 100 / (now - previous))
                previous, last = now, current
            if top.wait(timeout=seconds + 10):
                raise SystemExit("Could not sample top POWER.")
            log.seek(0)
            output = log.read()
        finally:
            if top.poll() is None:
                top.terminate()
    result = {}
    for pid, name in pids.items():
        rows = [line.split() for line in output.splitlines() if line.split()[:1] == [pid]]
        # The first top report has no sampling interval.
        power = [float(row[2]) for row in rows[1:] if len(row) == 4]
        result[name] = {
            "pid": int(pid),
            "cpu_percent": round((last[pid] - initial[pid]) * 100 / (previous - start), 3),
            "one_second_cpu_percent": [round(value, 3) for value in samples[pid]],
            "top_power": round(statistics.mean(power), 3) if power else None,
        }
    return result


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--pid", type=int, help="NotchCompressor PID. Omit for WindowServer alone.")
    parser.add_argument("--seconds", type=int, default=40)
    parser.add_argument("--runs", type=int, default=3)
    args = parser.parse_args()
    if min(args.seconds, args.runs, args.pid if args.pid is not None else 1) < 1:
        parser.error("Use positive values for PID, seconds and runs.")
    server = subprocess.check_output(["pgrep", "-x", "WindowServer"], text=True).split()[0]
    processes = {server: "WindowServer"}
    if args.pid:
        processes[str(args.pid)] = "NotchCompressor"
    for run in range(1, args.runs + 1):
        print(json.dumps({"run": run, **measure(processes, args.seconds)}), flush=True)
