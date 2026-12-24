#!/usr/bin/env bash
set -euo pipefail
dir=$(cd "$(dirname "$0")" && pwd)
rtl=${1:-"$dir/../../rtl/axi_dma"}
test -r "$rtl/axi_ring_dma.sv" || { echo "Missing $rtl/axi_ring_dma.sv" >&2; exit 1; }

build=$(mktemp -d)
trap 'rm -rf "$build"' EXIT
v=${VERILATOR:-verilator}
"$v" --version
"$v" --cc --exe --build -j 4 --assert -DRING_ASSERT --top-module dma_tb --Mdir "$build" \
    "$dir/../../rtl/node_biu.sv" "$rtl"/*.sv "$dir/dma_tb.sv" "$dir/scoreboard.cpp" \
    >"$build/build.log" || { cat "$build/build.log" >&2; exit 1; }
opts=()
if [[ ${MAX_LIST:-0} == 1 ]]; then opts+=(+maximum_lists); fi
for seed in ${SEED:-184 185 186}; do
    "$build/Vdma_tb" "$seed" "${opts[@]}"
done
