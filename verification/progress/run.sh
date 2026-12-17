#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
v=${VERILATOR:-/home/guodz/app/verilator/v5.052/bin/verilator}
"$v" --version
src=${1:-rtl/node_biu.sv}
if [[ $src == legacy ]]; then src=prototypes/ring49/node_biu.sv; fi
"$v" --cc --exe --build -j 4 --assert --top-module ring_tb --Mdir "$tmp" \
    "$src" verification/v1/ring_tb.sv "$PWD/verification/progress/probe.cpp" > "$tmp/build.log" || {
    tail -30 "$tmp/build.log"; exit 1;
}
"$tmp/Vring_tb" "${1:-new}"
