#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
if [[ ${CHECK_DC:-0} == 1 ]]; then
    bash verification/axi4/dc.sh
fi
v=${VERILATOR:-verilator}
"$v" --version
for spec in '4 1' '5 4' '63 16'; do
    read -r nodes bits <<< "$spec"
    "$v" --lint-only --assert -DRING_ASSERT -Wall -Wno-PINCONNECTEMPTY \
        --top-module axi4_ring_dma -GNODES="$nodes" -GID_WIDTH="$bits" \
        -f rtl/axi4/axi4_ring_dma.f
done
unset TEST_CPP
bash verification/axi4/slave.sh
for bits in 1 4 16; do
    ID_WIDTH=$bits bash verification/axi4/run.sh
done
TEST_CPP="$PWD/verification/axi4/example.cpp" ID_WIDTH=4 SEED=1 bash verification/axi4/run.sh
bash verification/ral/run.sh
bash verification/axi4/negative.sh
SEED="1 2 3 4 5" bash verification/axi4/synth.sh
echo 'PASS AXI4, dual DMA, RALF and backdoor'
