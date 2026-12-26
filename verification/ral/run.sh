#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
mapfile -t sources < rtl/axi4/axi4_ring_dma.f
if [[ -n ${1:-} ]]; then
    sources=("${sources[@]/#rtl\/axi4\//$1/}")
fi
v=${VERILATOR:-verilator}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
ln -s "$PWD/verification/ral/deposit.cpp" "$work/deposit.cpp"
uv run --no-project --python 3.12 python tools/gen_dma_ralf.py --check
tclsh verification/ral/expand.tcl ral/ring_dma.ralf >"$work/map.svh"
"$v" --binary -j 4 --assert -DRING_ASSERT --timing --vpi --public-flat-rw --top-module ral_tb --Mdir "$work/obj" \
    -Iverification/ral -I"$work" "${sources[@]}" \
    verification/ral/ral_tb.sv "$work/deposit.cpp" >"$work/build.log" 2>&1 || {
    tail -40 "$work/build.log"; exit 1;
}
"$work/obj/Vral_tb"
