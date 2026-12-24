#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../.."
here=$PWD/verification/ip_review/perf
out=${1:-$(mktemp -d)}
mkdir -p "$out"
out=$(realpath "$out")
echo "Performance artifacts in $out"
v=${VERILATOR:-verilator}
"$v" --version | tee "$out/version.log"
mapfile -t sources < rtl/axi4/axi4_ring_dma.f
sha256sum "${sources[@]}" verification/axi4/{bus.hpp,axi4_tb.sv} sw/ring_dma.h "$here"/{perf.cpp,run.sh,summary.py} > "$out/inputs.sha256"
sed -e '/^    input  logic clk, rst_n,/a\    output logic in_req, out_req, in_start,' \
    -e '/^    axi4_ring_dma .* dut /a\    assign in_req = dut.core.in_req;\n    assign out_req = dut.core.out_req;\n    assign in_start = dut.core.dma_in.start;' \
    verification/axi4/axi4_tb.sv > "$out/axi4_tb.sv"
limits=(8 4 1)
for n in "${limits[@]}"; do
    dir="$out/limit$n"
    mkdir -p "$dir"
    cp --parents "${sources[@]}" "$dir"
    channel="$dir/rtl/axi_dma/axi_ring_channel.sv"
    if (( n == 8 )); then
        cmp rtl/axi_dma/axi_ring_channel.sv "$channel"
    else
        grep -Fq "assign by_length = |remaining[31:5] ? 4'd8" "$channel"
        sed -i "s/|remaining\[31:5\] ? 4'd8/remaining >= 32'd$((n*4)) ? 4'd$n/" "$channel"
    fi
    (cd "$dir"; sha256sum "${sources[@]}" > rtl.sha256)
    "$v" --cc --exe --build -j 3 --assert -DRING_ASSERT --top-module axi4_tb --Mdir "$dir/build" \
        -GID_WIDTH=4 -CFLAGS "-std=c++17 -DAXI_ID_WIDTH=4 -I$PWD/verification/axi4 -I$PWD/sw" \
        "${sources[@]/#/$dir/}" "$out/axi4_tb.sv" "$here/perf.cpp" \
        >"$dir/build.log" 2>&1 || { tail -25 "$dir/build.log"; exit 1; }
done
: > "$out/data.csv"
: > "$out/prefix.log"
for seed in 1 184 2026 42 65535; do
    for n in "${limits[@]}"; do
        "$out/limit$n/build/Vaxi4_tb" "$seed" "$n" >> "$out/data.csv" 2>> "$out/prefix.log" || { tail "$out/prefix.log"; exit 1; }
    done
done
[[ $(grep -c "^PASS prefix " "$out/prefix.log") == 15 ]]
if "$out/limit8/build/Vaxi4_tb" 184 8 corrupt > "$out/negative.log" 2>&1; then
    echo "Corrupted word escaped checking" >&2
    exit 1
fi
grep -q '^FAIL target data' "$out/negative.log"
sha256sum --quiet -c "$out/inputs.sha256"
uv run --no-project python -B "$here/summary.py" "$out/data.csv" | tee "$out/summary.txt"
