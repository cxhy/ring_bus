#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
v=${VERILATOR:-/home/guodz/app/verilator/v5.052/bin/verilator}
"$v" --version
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

# Reuse the public-port monitor and tasks, replace only the test sequence.
sed '/^    initial clk =/,$d' recovery/tb_recovery.sv > "$tmp/legacy.sv"
cat verification/legacy/witnesses.svh >> "$tmp/legacy.sv"
"$v" --binary -j 4 --timing --assert --top-module tb_recovery --Mdir "$tmp/obj" \
    recovery/node_biu.sv "$tmp/legacy.sv" > "$tmp/build.log" || {
    cat "$tmp/build.log" >&2
    exit 1
}
"$tmp/obj/Vtb_recovery"

"$v" --lint-only -Wno-PINMISSING -Wno-fatal --top-module legacy_loop \
    recovery/node_biu.sv verification/legacy/loop.sv > "$tmp/loop.log" 2>&1 || {
    cat "$tmp/loop.log" >&2
    exit 1
}
grep -E 'UNOPTFLAT: .*Circular combinational logic' "$tmp/loop.log"
echo 'W7 two-node combinational loop detected by Verilator'
