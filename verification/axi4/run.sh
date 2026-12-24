#!/usr/bin/env bash
set -euo pipefail
dir=$(cd "$(dirname "$0")" && pwd)
root="$dir/../.."
rtl=${1:-"$root/rtl/axi4"}
[[ -r "$rtl/axi4_ring_dma.sv" ]] || { echo "Missing $rtl/axi4_ring_dma.sv" >&2; exit 1; }
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
v=${VERILATOR:-verilator}
width=${ID_WIDTH:-4}
"$v" --version
"$v" --cc --exe --build -j 4 --assert -DRING_ASSERT --top-module axi4_tb --Mdir "$work" \
    -GID_WIDTH="$width" -CFLAGS "-std=c++17 -DAXI_ID_WIDTH=$width -I$dir -I$root/sw" \
    "$root"/rtl/node_biu.sv "$root"/rtl/axi_dma/*.sv "$rtl"/*.sv \
    "$dir/axi4_tb.sv" "${TEST_CPP:-$dir/regression.cpp}" \
    >"$work/build.log" || { cat "$work/build.log" >&2; exit 1; }
for seed in ${SEED:-301 302 303}; do
    "$work/Vaxi4_tb" "$seed"
done
