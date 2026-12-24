"""Compare VCS pins log directories for the same five-seed UVMF configuration."""
from pathlib import Path
import re
import sys

SEEDS = {1, 184, 2026, 42, 65535}
BOARDS = set("CPU_REQ DDR_AR DDR_AW DDR_B DDR_R DDR_W DEVICE_RD DEVICE_WR IN_REQ OUT_REQ PEER_RETURN".split())
TAGS = set("LINK_CASES DDR_ORDER DDR_STALL PIN_COVER DMA_COVER RING_RESULT".split())


def collect(directory, seed):
    log = Path(directory) / f"seed-{seed}.log"
    text = log.read_text()
    for severity in ("WARNING", "ERROR", "FATAL"):
        if re.findall(rf"^UVM_{severity} +: +(\d+)$", text, re.M) != ["0"]:
            raise ValueError(f"{log}: check UVM_{severity}")
    events = {}
    for line in text.splitlines():
        if " @ " not in line:
            continue
        event = line.split(" @ ", 1)[1]
        match = re.search(r"\[(\w+)\]", event)
        if not match:
            continue
        key = match[1]
        if key == "SCBD" and "SCOREBOARD_RESULTS:" in event:
            key = event.split(" [SCBD]")[0].split(".")[-1]
            predicted, matched, wrong = map(int, re.findall(r"=(\d+)", event))
            # One outstanding transaction per affected board is canceled by reset.
            canceled = int(key in {"DDR_B", "DEVICE_WR"})
            if wrong or not matched or predicted != matched + canceled:
                raise ValueError(f"{log}: {event}")
        elif key not in TAGS:
            continue
        if key in events:
            raise ValueError(f"{log}: repeated {key}")
        events[key] = event
    if events.keys() != BOARDS | TAGS or "canceled_WR=1 canceled_B=1" not in events["PIN_COVER"]:
        raise ValueError(f"{log}: check missing boards, coverage and reset counts")
    return events


if __name__ == "__main__":
    baseline, candidate = sys.argv[1:]
    for seed in sorted(SEEDS):
        ref = collect(baseline, seed)
        new = collect(candidate, seed)
        for key in ref:
            if ref[key] != new[key]:
                raise SystemExit(f"seed {seed} {key}\n{ref[key]}\n{new[key]}")
    print("PASS 5 seeds, 11 scoreboards, completion times, stalls and coverage reports")
