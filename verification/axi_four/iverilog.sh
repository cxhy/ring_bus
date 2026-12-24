#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cp rtl/node_biu.sv rtl/axi_dma/*.sv verification/axi_host/host_tb.sv verification/axi_four/axi_four.sv "$work/"
cd "$work"
ivl=()
vvp_path=()
if [[ -n ${IVERILOG_ROOT:-} ]]; then
    export PATH="$IVERILOG_ROOT/bin:$PATH"
    ivl=(-B "$IVERILOG_ROOT/lib/x86_64-linux-gnu/ivl")
    vvp_path=(-M "$IVERILOG_ROOT/lib/x86_64-linux-gnu/ivl")
fi
command -v iverilog
command -v vvp
iverilog "${ivl[@]}" -V >version.log 2>&1
head -n 1 version.log
command -v uv
uv --version
uv run --no-project --python 3.13 --with yowasp-yosys==0.72.0.0.post1310 \
    yowasp-yosys -Q -T -p "read_slang -j 1 --top host_tb node_biu.sv $(echo axi_ring*.sv) host_tb.sv;
        hierarchy -top host_tb; proc; simplemap t:\$bwmux; opt_clean; check -assert;
        write_verilog -noattr lowered.v" >lower.log 2>&1 || { tail -25 lower.log; exit 1; }
iverilog "${ivl[@]}" -g2012 -s axi_four -o smoke lowered.v axi_four.sv
timeout 30s vvp "${vvp_path[@]}" smoke | tee run.log
grep -q '^PASS axi_four ' run.log
