#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../.."
src=verification/integration/reset
out=$(mktemp -d "${TMPDIR:-/tmp}/ring-reset.XXXXXXXX")
echo "Reset evidence in $out"
v=${VERILATOR:-verilator}
"$v" --binary --timing -Wall -j 2 --Mdir "$out/build" --top-module reset_tb \
    integration/ring_reset.sv "$src/reset_tb.sv" >"$out/build.log" 2>&1 || {
    tail -40 "$out/build.log"; exit 1;
}
"$out/build/Vreset_tb"
cp integration/ring_reset.sv "$src/reset_check.sv" "$out"
cd "$out"
yosys -Q -T -p '
    read_verilog -formal -sv ring_reset.sv reset_check.sv
    prep -top reset_check -flatten
    async2sync
    chformal -lower
    select -assert-any t:$assert
    check -assert
    techmap
    opt
    dffunmap
    aigmap
    write_aiger -zinit reset.aig' >proof.log 2>&1 || {
    tail -40 proof.log; exit 1;
}
yosys-abc -c 'read_aiger reset.aig; pdr' | tee pdr.log
grep -q '^Property proved' pdr.log
