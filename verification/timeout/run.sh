#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
v=${VERILATOR:-/home/guodz/app/verilator/v5.052/bin/verilator}
"$v" --version
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
for test in ${CASES:-2:1:2 3:4:1 5:7:3 10:1024:10}; do
    IFS=: read -r count limit gap <<< "$test"
    "$v" --binary --timing --assert -DRING_ASSERT -j 4 --top-module timeout \
        -GP="$count" -GLIMIT="$limit" -GGAP="$gap" --Mdir "$work/build" \
        "${1:-rtl/node_biu.sv}" verification/timeout/timeout.sv > "$work/build.log" || {
            tail -25 "$work/build.log"; exit 1;
        }
    "$work/build/Vtimeout"
done
"$v" --binary --timing --assert -DRING_ASSERT -j 4 --top-module invalid \
    --Mdir "$work/invalid" "${1:-rtl/node_biu.sv}" verification/timeout/invalid.sv \
    > "$work/build.log" || { tail -25 "$work/build.log"; exit 1; }
"$work/invalid/Vinvalid"
