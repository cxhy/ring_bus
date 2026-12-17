#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
v=${VERILATOR:-/home/guodz/app/verilator/v5.052/bin/verilator}
"$v" --version
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
for n in ${SIZES:-2 63}; do
    extra=()
    if [[ $# -gt 0 ]]; then extra+=("-GTIMEOUT=$((4*n*n+20*n+20))"); fi
    "$v" --binary --timing --assert -DRING_ASSERT -j 4 --top-module boundary -GN=$n \
        --Mdir "$work/n$n" "${extra[@]}" "${1:-prototypes/ring49/node_biu.sv}" verification/v1/boundary.sv \
        > "$work/build.log" || { tail -30 "$work/build.log"; exit 1; }
    "$work/n$n/Vboundary"
done
