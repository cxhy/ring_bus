#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
command -v yosys
yosys -V
for lanes in 1 2 4; do
    echo "lanes=$lanes"
    yosys -Q -T -p "read_verilog -sv experiments/serializer.sv;
        chparam -set LANES $lanes serializer; synth -top serializer -noabc;
        check -assert; stat; ltp -noff" |
        awk '/Number of cells:/ {cells=$NF} / cells$/ {cells=$1} /Longest topological path/ {if (!cells) exit 1; print cells, "cells", $0}'
done
