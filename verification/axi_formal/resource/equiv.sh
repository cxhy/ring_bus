#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../.."
out=${1:-$(mktemp -d)}
mkdir -p "$out"
echo "Equivalence results in $out"
uv run --no-project --python 3.13 python -B verification/axi_formal/resource/equiv.py "$out" "${2:-.}" "${@:3:1}" >"$out/miter.sv"
cd "$out"
sha256sum *.sv >sources.sha256
uv run --no-project --python 3.13 --with yowasp-yosys==0.72.0.0.post1310 \
    yowasp-yosys -Q -T -p "read_slang -j 1 -Werror=port-width-expand -Werror=port-width-trunc --top fsm $(echo *.sv);
    prep -top fsm -flatten; memory_map; opt -full; check -assert
    sat -seq 2 -set-at 1 rst_n 0 -set-at 1 retained 1 -set-at 2 rst_n 1 -set-at 2 related 1 -set-at 2 guards 1 -set-at 2 same 1 -show rst_n -show related -show same -show guards -dump_vcd reset.vcd
    sat -seq 2 -set-at 1 rst_n 0 -set-at 1 retained 1 -prove-skip 1 -prove guards 1 -prove related 1 -verify
    sat -seq 1 -set guards 1 -set related 1 -prove same 1 -verify
    sat -seq 2 -set-at 1 guards 1 -set-at 1 related 1 -prove-skip 1 -prove guards 1 -prove related 1 -dump_vcd failure.vcd -verify
" >equiv.log 2>&1 || { head -28 equiv.log; tail -16 equiv.log; exit 1; }
grep -E 'SAT (solving|proof) finished' equiv.log
[[ $(grep -Fc 'SAT solving finished - model found:' equiv.log) == 1 ]]
[[ $(grep -Fc 'SAT proof finished - no model found: SUCCESS!' equiv.log) == 3 ]]
