#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../.."
out=$(mktemp -d "${TMPDIR:-/tmp}/ring-route.XXXXXXXX")
echo "Route evidence in $out"
v=${VERILATOR:-verilator}
"$v" --cc --exe --build -j 2 -Wall --Mdir "$out" --top-module ring_dma_route \
    "-GM0_FIRST=64'h100001004" "-GM0_LAST=64'h100001087" \
    "-GM1_FIRST=64'h200002004" "-GM1_LAST=64'h200002087" \
    integration/ring_dma_route.sv verification/integration/route/route.cpp \
    >"$out/build.log" 2>&1 || { tail -25 "$out/build.log"; exit 1; }
"$out/Vring_dma_route"
