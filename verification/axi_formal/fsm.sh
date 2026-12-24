#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
out=${1:-$(mktemp -d)}
mkdir -p "$out"
out=$(realpath "$out")
echo "FSM evidence in $out"
mapfile -t rtl < rtl/axi4/axi4_ring_dma.f
cp "${rtl[@]}" "$out/"
uv run --no-project --python 3.13 python -B verification/axi_formal/fsm.py > "$out/fsm.sv"
cd "$out"
sha256sum "${rtl[@]##*/}" fsm.sv > sources.sha256
fifth="sat -seq 18 -set rst_n 1 -set-at 1 rst_n 0 -set legal_last 1 -set-at 17 legal_last 0 -set-at 17 m0_axi_rlast 0"
signals="-show rst_n -show legal_last -show dut.core.reader.beat_index -show m0_axi_arlen -show m0_axi_rlast -show m0_axi_rready -show m0_axi_rvalid"
uv run --no-project --python 3.13 --with yowasp-yosys==0.72.0.0.post1310 \
    yowasp-yosys -Q -T -p "read_slang -j 1 --top fsm ${rtl[*]##*/} fsm.sv;
    prep -top fsm -flatten; memory_map; opt -full; check -assert
    sat -seq 2 -set-at 1 rst_n 0 -prove-skip 1 -prove invariant 1 -verify
    sat -seq 2 -set-at 1 invariant 1 -prove-skip 1 -prove invariant 1 -prove hit 0 -show hit -show invariant -verify
    sat -seq 2 -set-at 1 rst_n 0 -prove-skip 1 -prove bounds 1 -verify
    sat -seq 2 -set-at 1 guards 1 -prove-skip 1 -prove guards 1 -verify
    sat -seq 1 -set guards 1 -prove branch_hit 0 -verify
    sat -seq 2 -set-at 1 bounds 1 -set-at 1 legal_last 1 -prove-skip 1 -prove bounds 1 -verify
    sat -seq 1 -set bounds 1 -prove fetch_in 0 -prove fetch_out 0 -verify
    sat -seq 9 -set-at 1 rst_n 0 -set-at 9 witness_in 1 -show witness_in -show prev_dma_in_state -show dut.core.dma_in.state -dump_vcd in.vcd
    sat -seq 10 -set-at 1 rst_n 0 -set-at 10 witness_out 1 -show witness_out -show prev_dma_out_state -show dut.core.dma_out.state -dump_vcd out.vcd
    $fifth -set-at 18 fetch_in 1 -show fetch_in $signals -dump_vcd fifth_in.vcd
    $fifth -set-at 18 fetch_out 1 -show fetch_out $signals -dump_vcd fifth_out.vcd
" > synth.log 2>&1 || { tail -20 synth.log; exit 1; }
grep -E 'SAT (proof|solving) finished' synth.log
[[ $(grep -Fc 'SAT proof finished - no model found: SUCCESS!' synth.log) == 7 ]]
[[ $(grep -Fc 'SAT solving finished - model found:' synth.log) == 4 ]]
echo "PASS 57 DUT arcs unreachable, IN and OUT IDLE -> PLAN witnessed"
echo "PASS branch predicates for 117 vectors, plus 2 under the RLAST contract"
echo "PASS both fifth descriptor beats witnessed after missing RLAST"
