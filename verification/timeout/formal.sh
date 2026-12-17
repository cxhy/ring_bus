#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cp rtl/node_biu.sv verification/timeout/watchdog.sv "$work"
cd "$work"
uv run --no-project --python 3.13 --with yowasp-yosys==0.72.0.0.post1310 \
    yowasp-yosys -Q -T -p 'read_slang -j 1 --top watchdog node_biu.sv watchdog.sv;
    prep -top watchdog -flatten; chformal -lower; memory_map; opt -full; check -assert;
    sat -seq 31 -prove-asserts -verify' >proof.log 2>&1 || {
    tail -40 proof.log; exit 1;
}
grep -q 'Import proof for assert' proof.log
grep -E 'Build succeeded|Solving problem|SAT proof finished' proof.log
