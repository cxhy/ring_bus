#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
rtl=${1:-rtl/axi4}
v=${VERILATOR:-verilator}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
uv run --no-project --python 3.12 python tools/gen_dma_ralf.py --check
tclsh verification/ral/expand.tcl ral/ring_dma.ralf >"$work/map.svh"
"$v" --binary -j 4 --assert -DRING_ASSERT --timing --vpi --public-flat-rw --top-module ral_tb --Mdir "$work/obj" \
    -Iverification/ral -I"$work" rtl/node_biu.sv rtl/axi_dma/*.sv "$rtl"/*.sv \
    verification/ral/ral_tb.sv "$PWD/verification/ral/deposit.cpp" >"$work/build.log" 2>&1 || {
    tail -40 "$work/build.log"; exit 1;
}
"$work/obj/Vral_tb"
