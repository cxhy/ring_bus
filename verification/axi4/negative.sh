#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cp rtl/axi4/axi4_ring_{dma,slave}.sv "$work/"
sed -i "s/WRAP: word_mask = .*;/WRAP: word_mask = 10'h3ff;/" "$work/axi4_ring_slave.sv"
grep -q "WRAP: word_mask = 10'h3ff;" "$work/axi4_ring_slave.sv"
if ID_WIDTH=4 SEED=1 bash verification/axi4/run.sh "$work" >"$work/log" 2>&1; then
    echo 'FAIL incorrect WRAP address escaped detection' >&2
    exit 1
fi
grep -E '^FAIL seed=1 case=legal cycle=[0-9]+ access address got ' "$work/log" || {
    tail -20 "$work/log"
    exit 1
}
echo 'PASS scoreboard detected WRAP address mutation'

sed "s/? lite_rdata :/? (lite_rdata ^ {31'b0, r_left == 9'd2}) :/" \
    rtl/axi4/axi4_ring_slave.sv >"$work/axi4_ring_slave.sv"
if TEST_CPP="$PWD/verification/axi4/example.cpp" ID_WIDTH=4 SEED=1 \
    bash verification/axi4/run.sh "$work" >"$work/log" 2>&1; then
    echo 'FAIL incorrect first read beat escaped detection' >&2
    exit 1
fi
grep -Fx 'FAIL AXI4 example, first RDATA got 0xb expected 0xa' "$work/log" || {
    tail -20 "$work/log"
    exit 1
}
echo 'PASS example detected first read beat mutation'
