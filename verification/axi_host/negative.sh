#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cp "${1:-rtl/axi_dma}"/*.sv "$work/"
sed -i '/assign m1_axi_wdata *=/s/;$/ ^ 32\x27d1;/' "$work"/*_writer.sv
grep -q 'assign m1_axi_wdata *=.* \^ ' "$work"/*_writer.sv
if bash verification/axi_host/run.sh "$work" >"$work/log" 2>&1; then
    echo 'FAIL corrupted DDR writes escaped detection' >&2
    exit 1
fi
grep -Fx 'FAIL DDR round trip' "$work/log" || { tail -30 "$work/log"; exit 1; }
echo 'PASS host detected corrupted DMA OUT data'
