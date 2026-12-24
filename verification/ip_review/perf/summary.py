"""Check the complete paired matrix and display median [min,max] over seeds."""
from collections import defaultdict
from csv import reader
from pathlib import Path
from statistics import median
import sys

names = "cpu in out dual dual_cpu peer8 ddr4 list both list_only short tie fixed fixed8 sw4 sw4slow".split()
seeds = [1,184,2026,42,65535]
limits = [8,4,1]
fields = ("cycles setup_to_irq in_cycles out_cycles reads rd50 rd95 rdmax wr50 wrmax "
          "grants_in grants_out writes in_wait out_wait tie_in tie_out bypass").split()
groups = defaultdict(list)
rows = list(reader(Path(sys.argv[1]).read_text().splitlines()))
order = [(name,s,n) for s in seeds for n in limits for name in names]
if len(rows) != len(order):
    raise SystemExit(f"Expected {len(order)} samples, got {len(rows)}")
for row, key in zip(rows, order):
    name, seed, limit = key
    if row[:3] != [name,str(seed),str(limit)]:
        raise SystemExit(f"Unexpected sample {row} in place of {key}")
    d = dict(zip(fields,map(int,row[3:]),strict=True))
    if name != "cpu":
        payload = 4096 if name in ("in","out") else 8192
        d["rate"] = payload / d["cycles"]
        if not (0 < d["rate"] < 4 and d["setup_to_irq"] > d["cycles"]):
            raise SystemExit(f"Check time window for {key}")
    if name in ("fixed","fixed8","sw4","sw4slow") and d["reads"] != 24:
        raise SystemExit(f"Missing fixed CPU probe in {key}")
    groups[name,limit].append(d)

def stats(values):
    fmt = (lambda x:f"{x:.4f}") if isinstance(values[0],float) else str
    mid = fmt(median(values))
    return mid if min(values)==max(values) else f"{mid}[{fmt(min(values))},{fmt(max(values))}]"

for name in names:
    keys = (["reads","rd50","rd95","rdmax","wr50","wrmax"] if name=="cpu" else ["rate"]+fields)
    for n in limits:
        runs = groups[name,n]
        print(name, n, *(f"{k}={stats([d[k] for d in runs])}" for k in keys))
for n in limits:
    runs = [d for name in names for d in groups[name,n]]
    ties = [sum(d[k] for d in runs) for k in ("tie_in","tie_out")]
    if not all(ties) or not max(d["bypass"] for d in runs):
        raise SystemExit(f"Insufficient M0 contention with limit {n}")
    print(f"limit={n} simultaneous selections IN/OUT={ties}")
print(f"PASS {len(rows)} paired samples")
