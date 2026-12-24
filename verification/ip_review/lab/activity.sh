#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../.."
out=$(realpath "${1:?pass the variant directory}")
here=$PWD/verification/ip_review/lab
v=${VERILATOR:-verilator}
sed -e '/^    input  logic clk, rst_n,/a\    output logic [31:0] tap_remaining, output logic [63:0] tap_ddr, output logic [24:0] tap_ring, output logic [3:0] tap_plan,' \
    -e '/^    axi4_ring_dma .* dut /a\    assign tap_remaining = dut.core.dma_in.remaining;\n    assign tap_ddr = dut.core.dma_in.ddr;\n    assign tap_ring = dut.core.dma_in.ring_word;\n    assign tap_plan = dut.core.dma_in.planned_words;' \
    verification/axi4/axi4_tb.sv > "$out/axi4_tb.sv"
"$v" --cc --exe --build -j 2 --assert -DRING_ASSERT --top-module axi4_tb \
    --Mdir "$out/activity" -CFLAGS "-std=c++17 -DAXI_ID_WIDTH=4 -I$PWD/verification/axi4 -I$PWD/sw" \
    -f rtl/axi4/axi4_ring_dma.f "$out/axi4_tb.sv" "$here/activity.cpp" >"$out/activity.log" 2>&1
for seed in 1 184 2026 42 65535; do
    "$out/activity/Vaxi4_tb" "$seed" > "$out/activity/$seed.txt"
done
uv run --no-project python -B "$here/activity.py" "$out"
