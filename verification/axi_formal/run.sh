#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
/usr/bin/yosys -V
# Edge-triggered checks and the witness register report one step after sampling.
sat="sat -seq 21 -set-at 1 rst_n 0 -set-assumes"
for top in reader writer; do
    echo "Checking $top"
    /usr/bin/yosys -Q -T -p "
        read_verilog -formal -sv rtl/axi_dma/axi_ring_$top.sv verification/axi_formal/$top.sv
        prep -top $top -flatten
        async2sync
        opt -full
        check -assert
        select -assert-any t:\$assert
        select -assert-any t:\$assume
        $sat -prove-asserts -verify
        $sat -set-at 21 witness 1 -show witness
    " | awk '
        /Warning:|SAT proof finished|SAT solving finished/ {print}
        /SAT proof finished - no model found/ {proved=1}
        /SAT solving finished - model found/ {reached=1}
        END {exit !(proved && reached)}
    '
    echo "PASS $top assertions and witness"
done
