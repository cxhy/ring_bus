#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
v=${VERILATOR:-/home/guodz/app/verilator/v5.052/bin/verilator}
"$v" --version
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
for n in 2 63; do
    "$v" --binary --timing --assert -j 4 --top-module boundary -GN=$n \
        --Mdir "$work/n$n" prototypes/ring49/node_biu.sv verification/v1/boundary.sv \
        > "$work/build.log" || { tail -30 "$work/build.log"; exit 1; }
    "$work/n$n/Vboundary"
done
