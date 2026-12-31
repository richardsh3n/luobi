"""Read the newest complete, comparable local runs. No serial or GUI support."""
import sys
from pathlib import Path

if sys.argv[1:] not in ([], ["--quick"]):
    raise SystemExit("Usage: python3 Tests/JogLatency.py [--quick]")

root = Path(__file__).resolve().parents[2] / "jog" / "bench"
samples = "3" if "--quick" in sys.argv else "8"
expected = {(mode, kind, step)
            for mode in ("demo", "memory", "loaded", "pty")
            for kind in ("single", "burst")
            for step in ("X0.1", "X1.0")}


def latest(tag, checksum=None):
    files = sorted(root.glob(tag + ".*/results.txt"), key=lambda p: p.stat().st_mtime, reverse=True)
    for file in files:
        raw = file.read_text().splitlines()
        if not raw or not raw[-1].startswith("PASS "):
            continue
        checksums = (file.parent / "sources.txt").read_text().splitlines()
        stamp = next(line for line in checksums if line.endswith(" JogLatency.swift"))
        if checksum and checksum != stamp:
            continue
        results = {}
        for line in raw:
            if line.startswith("RESULT "):
                _, mode, kind, step, *parts = line.split()
                results[mode, kind, step] = dict(p.split("=", 1) for p in parts)
        if set(results) == expected and results["demo", "single", "X0.1"]["taps"] == samples:
            return file.parent.name, stamp, results


old = latest("v100")
if not old:
    raise SystemExit("First run bash Tests/JogLatency.sh --v100 with the same sample size.")
new = latest("current", old[1])
print("Runs:", old[0], new[0] if new else "(no matching current run yet)")
print("Values in ms. The busy durations are test inputs, not hardware measurements.")
print("Mode     X mm   sent p50     ready p50/p95      burst      late   ready p50 change")
for mode in ("demo", "memory", "loaded", "pty"):
    for step in ("X0.1", "X1.0"):
        previous = None
        for run in (old, new):
            if not run:
                continue
            single = run[2][mode, "single", step]
            burst = run[2][mode, "burst", step]
            now = float(single["ready50"])
            change = "" if previous is None else f"{now / previous - 1:+.1%}"
            print(f"{mode:8} {step[1:]:>4} {single['sent50']:>9}  "
                  f"{single['ready50']:>9} / {single['ready95']:>7}   "
                  f"{burst['accepted']:>2}/{burst['taps']}       {burst['late']}   "
                  f"{run[0].split('.')[0]:8} {change}")
            previous = now
