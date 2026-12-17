#!/usr/bin/env bash
set -euo pipefail
dir=$(cd "$(dirname "$0")" && pwd)
cd "$dir/../.."
build=$(mktemp -d)
trap 'rm -rf "$build"' EXIT
export TMPDIR="$build"
v=${VERILATOR:-/home/guodz/app/verilator/v5.052/bin/verilator}
"$v" --version
"$v" --cc --exe --build -j 4 --assert -DRING_ASSERT --top-module ring_tb --Mdir "$build" \
    "${1:-rtl/node_biu.sv}" verification/v1/ring_tb.sv "$dir/scoreboard.cpp" >"$build/build.log" || {
    cat "$build/build.log" >&2
    exit 1
}
for seed in ${SEED:-184 185 186 187 188}; do
    "$build/Vring_tb" "$seed" "${2:-full}"
done
