#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
v=${VERILATOR:-verilator}
"$v" --version
ln -s "$PWD"/{verification/axi4,verification/capacity,sw} "$work/"
if (( $# == 0 )); then set -- DIRECT PAGED MAX; fi
for mode in "$@"; do
    case $mode in DIRECT|PAGED|MAX) ;; *) echo "Unknown mode $mode" >&2; exit 2;; esac
    "$v" --cc --exe --build -j 4 --assert -DRING_ASSERT --top-module axi4_tb \
        --Mdir "$work/$mode" -DRB_CAPACITY_TEST -DRB_CAPACITY_"$mode" \
        -CFLAGS "-std=c++17 -DAXI_ID_WIDTH=4 -I../axi4 -I../sw" \
        +incdir+verification/capacity -f rtl/axi4/axi4_ring_dma.f \
        verification/axi4/axi4_tb.sv "$work/capacity/regression.cpp" \
        >"$work/build.log" || { cat "$work/build.log" >&2; exit 1; }
    for seed in ${SEED:-301 302 303}; do
        "$work/$mode/Vaxi4_tb" "$mode" "$seed"
    done
done
