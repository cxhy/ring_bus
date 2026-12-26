#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir "$work/map"
mapfile -t rtl < rtl/axi4/axi4_ring_dma.f
cp --parents "${rtl[@]}" "$work/"
(
    cd "$work"
    uv run --no-project --python 3.13 --with yowasp-yosys==0.72.0.0.post1310 \
        yowasp-yosys -Q -T -p "read_slang -j 1 --top axi4_ring_dma -GNODES=5 -GID_WIDTH=4 ${rtl[*]};
        synth -top axi4_ring_dma -flatten -noabc; check -assert; scc -expect 0; stat; ltp -noff;
        write_json map/bridge.json; write_verilog -noattr map/axi4_ring_dma.sv" >synth.log 2>&1 || {
        grep -m 5 'ERROR:' synth.log || true
        tail -25 synth.log
        exit 1
    }
    grep -E 'Build succeeded|Found and reported| cells$|Longest topological path|Found 0 SCCs' synth.log | tail -8
    grep -q '^module axi4_ring_dma(' map/axi4_ring_dma.sv
    sed -i 's/^module axi4_ring_dma(/module axi4_ring_dma #(parameter int NODES=5, ID_WIDTH=4)(/; /^endmodule/i\  if (NODES != 5 || ID_WIDTH != 4) initial $fatal(1, "Fixed netlist parameters");' map/axi4_ring_dma.sv
)
uv run --no-project python verification/ip_review/lab/ports.py "$work/map/bridge.json" 4
ID_WIDTH=4 bash verification/axi4/run.sh "$work/map"
