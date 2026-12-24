#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
v=${VERILATOR:-verilator}
"$v" --version
for n in 4 5 63; do
    "$v" --lint-only --assert -DRING_ASSERT -Wall -Wno-PINCONNECTEMPTY \
        --top-module axi_ring_dma -GNODES="$n" rtl/node_biu.sv rtl/axi_dma/*.sv
    echo "PASS lint NODES=$n"
done
bash verification/axi_host/run.sh
bash verification/axi_dma/run.sh
MAX_LIST=1 SEED=184 bash verification/axi_dma/run.sh
bash verification/axi_host/negative.sh
bash verification/axi_dma/negative.sh
bash verification/axi_formal/run.sh
MAX_LIST=0 SEED="184 185 186 187 188" bash verification/axi_dma/synth.sh
echo 'PASS AXI DMA regression'
