#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
v=${VERILATOR:-/home/guodz/app/verilator/v5.052/bin/verilator}
"$v" --version
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
for n in ${SIZES:-2 4 5 63}; do
    "$v" --binary --timing --assert -DRING_ASSERT -j 4 --top-module capacity -GN="$n" \
        --Mdir "$work/n$n" "${1:-rtl/node_biu.sv}" verification/iso/capacity.sv \
        > "$work/build.log" || { tail -30 "$work/build.log"; exit 1; }
    "$work/n$n/Vcapacity"
done
