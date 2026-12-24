#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cp rtl/axi_dma/*.sv "$work/"
channel=$work/axi_ring_channel.sv
sed -i "s/pending <= 1'b1;/pending <= !(csr_write \&\& csr == IRQ_STATUS \&\& csr_wdata[0]);/" "$channel"
grep -Fq 'pending <= !(csr_write' "$channel"
if MAX_LIST=0 SEED=184 bash verification/axi_dma/run.sh "$work" >"$work/log" 2>&1; then
    echo 'FAIL reversed W1C priority escaped detection' >&2
    exit 1
fi
grep -E '^FAIL seed=184 case=IRQ_W1C .*completion event lost to W1C' "$work/log" ||
    { tail -20 "$work/log"; exit 1; }
echo 'PASS simultaneous completion and W1C exercised'
