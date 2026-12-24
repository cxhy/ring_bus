#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../.."
out=${1:-$(mktemp -d)}
mkdir -p "$out"
mapfile -t rtl < rtl/axi4/axi4_ring_dma.f
cp "${rtl[@]}" "$out/"
cd "$out"
sha256sum "${rtl[@]##*/}" > sources.sha256
uv run --no-project --python 3.13 --with yowasp-yosys==0.72.0.0.post1310 \
    yowasp-yosys -Q -T -p "read_slang -j 1 --top axi4_ring_dma -GNODES=5 -GID_WIDTH=4 ${rtl[*]##*/};
    synth -top axi4_ring_dma -flatten -noabc; check -assert; scc -expect 0;
    stat; ltp -noff; write_json map.json" >synth.log 2>&1 || { tail -20 synth.log; exit 1; }
uv run --no-project python - <<'PY'
from collections import Counter
import json
from pathlib import Path
import re

top = json.loads(Path("map.json").read_text())["modules"]["axi4_ring_dma"]
cells = Counter(c["type"] for c in top["cells"].values())
dff = {q for c in top["cells"].values() if "DFF" in c["type"] for q in c["connections"]["Q"]}
gates = sum(count for kind, count in cells.items() if "DFF" not in kind)
if len(dff) + gates != cells.total() or any("LATCH" in k or "mem" in k for k in cells):
    raise ValueError(cells)
log = Path("synth.log").read_text()
path = re.search(r"Longest topological path in axi4_ring_dma \(length=(\d+)\):\n(.*?\n\s*ff: [^\n]+)", log, re.S)
print(f"DFF={len(dff)} combinational={gates} mux={cells['$_MUX_']} cells={cells.total()} levels={path[1]}")
print(path[2].splitlines()[0].strip(), path[2].splitlines()[-1].strip())
for n in ["cpu.cpu_node", "dma_in.dma_node", "dma_out.dma_node"]:
    def count(name):
        nets = top["netnames"].items()
        return len({b for k, v in nets if k.startswith(f"core.{n}.{name}") for b in v["bits"] if b in dff})
    print(n, *(f"{key}={count(key)}" for key in (
        "payload", "read_words", "exec_index", "rsp_rdata", "write_words",
        "tx_index", "executor", "source", "mem_quarantined", "broadcast")))
PY
