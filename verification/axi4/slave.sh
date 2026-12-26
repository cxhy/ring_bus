#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
v=${VERILATOR:-verilator}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
ln -s "$PWD/verification/axi4/slave.cpp" "$work/slave.cpp"
"$v" --cc --exe --build -j 4 -Wall --top-module axi4_ring_slave --Mdir "$work" \
    -GID_WIDTH=16 "${1:-rtl/axi4}/axi4_ring_slave.sv" "$work/slave.cpp" \
    >"$work/build.log" 2>&1 || { tail -25 "$work/build.log"; exit 1; }
"$work/Vaxi4_ring_slave"
