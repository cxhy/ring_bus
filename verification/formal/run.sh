#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cp "${1:-prototypes/ring49/node_biu.sv}" "$work/node_biu.sv"
cp verification/formal/{permit,pair,blocked}.sv "$work"
cd "$work"
bound=7
packet=0
if [[ ${2:-trial} == packet ]]; then bound=9; packet=1; fi
command -v yosys
yosys -V
yosys -Q -T -p "read_verilog -formal -sv permit.sv; chparam -set B $bound permit; prep -top permit; chformal -lower;
    sat -prove-asserts -tempinduct -seq 1 -maxsteps 6 -verify" >induction.log || {
    tail -60 induction.log; exit 1;
}
grep 'Induction step proven' induction.log
command -v uv
uv --version
uv run --no-project --python 3.13 --with yowasp-yosys==0.72.0.0.post1310 \
    yowasp-yosys -Q -T -p "read_slang -j 1 --top pair -GPACKET=$packet node_biu.sv pair.sv;
    prep -top pair -flatten; chformal -lower; memory_map; opt -full; check -assert;
    sat -seq 16 -prove-asserts -verify" >pair.log 2>&1 || {
    tail -80 pair.log; exit 1;
}
grep -E 'Build succeeded|Solving problem|SAT proof finished' pair.log
grep -q 'Import proof for assert' pair.log
if [[ $packet == 1 ]]; then
    uv run --no-project --python 3.13 --with yowasp-yosys==0.72.0.0.post1310 \
        yowasp-yosys -Q -T -p 'read_slang -j 1 --top blocked node_biu.sv blocked.sv;
        prep -top blocked -flatten; chformal -lower; memory_map; opt -full; check -assert;
        sat -seq 25 -prove-asserts -verify' >blocked.log 2>&1 || {
        tail -60 blocked.log; exit 1;
    }
    grep -E 'Build succeeded|Solving problem|SAT proof finished' blocked.log
    grep -q 'Import proof for assert' blocked.log
fi
