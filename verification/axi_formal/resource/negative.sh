#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../.."
out=${1:-$(mktemp -d)}
mkdir -p "$out"
out=$(realpath "$out")
mkdir "$out/mutant"
cp -R rtl "$out/mutant/"
node=$out/mutant/rtl/node_biu.sv
sed -i "s/(!CSR_ONLY_TARGET || rx_index == 3'd0)/(!CSR_ONLY_TARGET || rx_index != 3'd0)/" "$node"
grep -Fq "(!CSR_ONLY_TARGET || rx_index != 3'd0)" "$node"
if bash verification/axi_formal/resource/equiv.sh "$out/proof" "$out/mutant" >"$out/run.log" 2>&1; then
    echo 'FAIL dropped CSR payload escaped detection' >&2
    exit 1
fi
log=$out/proof/equiv.log
grep -Fq 'SAT solving finished - model found:' "$log"
[[ $(grep -Fc 'SAT proof finished - no model found: SUCCESS!' "$log") == 2 ]]
grep -Fq 'SAT proof finished - model found: FAIL!' "$log"
test -s "$out/proof/failure.vcd"
echo "PASS dropped CSR payload breaks induction, counterexample in $out/proof/failure.vcd"
