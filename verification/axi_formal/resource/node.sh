#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../.."
out=${1:-$(mktemp -d)}
mkdir -p "$out"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
bash verification/reference/restore.sh pre-csr "$work/ref"
cp "$work/ref/rtl/node_biu.sv" "$out/before.sv"
cp rtl/node_biu.sv "$out/after.sv"
cd "$out"
for spec in '2 0 0' '3 1 1' '5 3 1024' '63 62 3'; do
    read -r nodes id timeout <<< "$spec"
    log=node-$nodes.log
    setup="read_slang -j 1 --top node_biu -GNODES=$nodes -GID=$id -GDEV_TIMEOUT_CYCLES=$timeout"
    prep='prep -top node_biu -flatten; memory_map; opt -full; dffunmap; expose -dff -evert-dff; check -assert'
    uv run --no-project --python 3.13 --with yowasp-yosys==0.72.0.0.post1310 \
        yowasp-yosys -Q -T -p "$setup before.sv; $prep; rename node_biu gold; design -stash ref;
        $setup after.sv; $prep; rename node_biu gate; design -copy-from ref gold;
        miter -equiv -flatten gold gate compare; hierarchy -top compare
        select -assert-none t:*dff* t:*DFF* t:*latch* t:*mem*
        opt -full; techmap; opt -full; check -assert; stat; sat -prove trigger 0 -verify" \
        >"$log" 2>&1 || { tail -12 "$log"; exit 1; }
    grep -F 'SAT proof finished - no model found: SUCCESS!' "$log"
done
