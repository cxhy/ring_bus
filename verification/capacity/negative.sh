#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/verification/axi4" "$work/sw"
cp -r rtl "$work/"
cp -r verification/capacity "$work/verification/"
cp verification/axi4/{axi4_tb.sv,bus.hpp} "$work/verification/axi4/"
cp sw/ring_dma.h "$work/sw/"

mutate() {
    local src=$1 edit=$2 mode=$3 expected=$4
    sed "$edit" "$src" >"$work/$src"
    if SEED=301 bash "$work/verification/capacity/run.sh" "$mode" >"$work/log" 2>&1; then
        echo "FAIL mutation escaped detection ($expected)" >&2
        exit 1
    fi
    grep -E "^FAIL $mode seed=301 case=[^ ]+ cycle=[0-9]+ $expected got " "$work/log" || {
        tail -20 "$work/log" >&2
        exit 1
    }
    cp "$src" "$work/$src"
}
slave=rtl/axi4/axi4_ring_slave.sv
mutate "$slave" 's/< CAP_BYTES\[/<= CAP_BYTES[/' DIRECT 'invalid BRESP'
mutate "$slave" "s/27'(page\[id\])/27'(page[id][11:0])/" MAX 'physical address'
mutate rtl/axi_dma/axi_ring_channel.sv 's/ring_end > /ring_end >= /' PAGED 'DMA status'
echo 'PASS capacity scoreboard detected all three mutations'
