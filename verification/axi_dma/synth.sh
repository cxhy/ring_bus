#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
rtl=${1:-rtl/axi_dma}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir "$work/map"
cp rtl/node_biu.sv "$rtl"/*.sv "$work/"
command -v uv
uv --version
(
    cd "$work"
    uv run --no-project --python 3.13 --with yowasp-yosys==0.72.0.0.post1310 \
        yowasp-yosys -Q -T -p "read_slang -j 1 --top axi_ring_dma -GNODES=5 $(echo *.sv);
        synth -top axi_ring_dma -flatten -noabc; check -assert; scc -expect 0; stat; ltp -noff;
        write_verilog -noattr map/axi_ring_dma.sv" >synth.log 2>&1 || {
        grep -m 5 'ERROR:' synth.log || true
        tail -25 synth.log
        exit 1
    }
    grep -E 'Build succeeded|Found and reported| cells$|Longest topological path' synth.log | tail -6
    grep -q '^module axi_ring_dma(' map/axi_ring_dma.sv
    sed -i 's/^module axi_ring_dma(/module axi_ring_dma #(parameter int NODES=5)(/; /^endmodule/i\  if (NODES != 5) initial $fatal(1, "Netlist fixed at 5 nodes");' map/axi_ring_dma.sv
)
bash verification/axi_dma/run.sh "$work/map"
