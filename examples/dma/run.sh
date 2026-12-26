#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

TMPDIR="$work" bash verification/ip_review/integration/run.sh
consumer=("$work"/ip-consumer.*/build-5/Vconsumer)
test "${#consumer[@]}" -eq 1
mode=+list
"${consumer[0]}" "$mode" | tee "$work/list.log"
grep -Eq '^PASS target=4 .*DMA_IN=32 DMA_OUT=32 IRQ_W1C=2$' "$work/list.log"
echo "PASS node 4 $mode round trip, DMA_IN=32 DMA_OUT=32 IRQ_W1C=2"

TEST_CPP="$PWD/examples/dma/recover.cpp" SEED=1 ID_WIDTH=4 bash verification/axi4/run.sh
