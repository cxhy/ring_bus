#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
rtl=${1:-rtl/axi_dma}
v=${VERILATOR:-verilator}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
"$v" --version
gcc -std=c11 -I sw -Wall -Wextra -Werror -pedantic -c verification/axi_host/calls.c -o "$work/calls.o"
for n in 63 4; do
    "$v" --cc --exe --build -j 4 --assert -DRING_ASSERT --top-module host_tb --Mdir "$work/build$n" \
        -GNODES="$n" -CFLAGS "-I$PWD/sw -DHOST_NODES=$n" rtl/node_biu.sv "$rtl"/*.sv \
        verification/axi_host/host_tb.sv "$PWD/verification/axi_host/host.cpp" "$work/calls.o" \
        >"$work/build.log" || { tail -30 "$work/build.log"; exit 1; }
    "$work/build$n/Vhost_tb"
done
