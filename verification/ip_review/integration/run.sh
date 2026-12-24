#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../.."
src=verification/ip_review/integration
list=rtl/axi4/axi4_ring_dma.f
out=$(mktemp -d "${TMPDIR:-/tmp}/ip-consumer.XXXXXXXX")
v=${VERILATOR:-verilator}
echo "Independent build at $out"
"$v" --version
g++ --version | head -1
gcc --version | head -1
mapfile -t files <"$list"
test "${#files[@]}" -eq 8
cp --parents "$list" "${files[@]}" sw/{ring_dma.h,ring_dma_driver.h,ring_dma_driver.c} ral/ring_dma.ralf integration/{ring_reset.sv,ring_dma_route.sv,check.py,example.json} "$out/"
cp "$src"/{consumer.sv,host.cpp,registers.awk,parameters.sh} "$out/"
cd "$out"
sha256sum "$list" "${files[@]}" sw/{ring_dma.h,ring_dma_driver.h,ring_dma_driver.c} ral/ring_dma.ralf integration/{ring_reset.sv,ring_dma_route.sv,check.py,example.json} >manifest.sha256
gcc -x c -std=c11 -Wall -Wextra -Werror -pedantic -fsyntax-only sw/ring_dma.h
gcc -std=c11 -Wall -Wextra -Werror -pedantic -c sw/ring_dma_driver.c -o driver.o
awk -f registers.awk ral/ring_dma.ralf >offsets.inc
flags=(--assert -DRING_ASSERT -Wall -Wno-PINCONNECTEMPTY --top-module consumer -f "$list" integration/{ring_reset.sv,ring_dma_route.sv} consumer.sv)
python3 integration/check.py integration/example.json --sv config.svh
mv rtl/node_biu.sv omitted
if "$v" --lint-only "${flags[@]}" >missing.log 2>&1; then
    echo 'FAIL omitted node did not break compilation' >&2
    exit 1
fi
grep -Fq "Cannot find file containing module: 'rtl/node_biu.sv'" missing.log
echo 'PASS missing node_biu.sv detected'
mv omitted rtl/node_biu.sv
for pair in '5 4' '4 1' '63 16'; do
    read -r n id <<< "$pair"
    bash parameters.sh "$n" "$id"
    echo "NODES=$n ID_WIDTH=$id"
    python3 - "$n" "$id" <<'PYTHON'
import json, sys
from pathlib import Path

config = json.loads(Path("integration/example.json").read_text())
config["NODES"], config["ID_WIDTH"] = map(int, sys.argv[1:])
node = config["NODES"] - 1
config["devices"][0]["id"] = node
config["waits_for"] = {k.replace(".4", f".{node}"): v for k, v in config["waits_for"].items()}
Path("smoke.json").write_text(json.dumps(config))
PYTHON
    python3 integration/check.py smoke.json --sv config.svh
    mkdir "build-$n"
    python3 integration/check.py smoke.json --c "build-$n/soc.h"
    "$v" --cc --exe --build -j 3 "${flags[@]}" \
        -LDFLAGS "../driver.o" -CFLAGS "-I../sw" --Mdir "build-$n" host.cpp >"compile-$n.log" 2>&1 || {
            tail -25 "compile-$n.log"
            exit 1
        }
    "build-$n/Vconsumer" | tee "run-$n.log"
    grep -q "^PASS target=$((n-1)) " "run-$n.log"
done
build-5/Vconsumer +reset
build-5/Vconsumer +partial
build-5/Vconsumer +list
build-5/Vconsumer +routes
build-5/Vconsumer +wfirst
build-63/Vconsumer +truncate | tee truncate.log
grep -q 'PASS truncated read hit missing node 30, SLVERR with zero data' truncate.log
sha256sum --check --quiet manifest.sha256

# Rebuild only the host against a stale register offset. The bus checker must reject it.
mv sw/ring_dma.h original.h
sed 's/RB_DDR_LO = 0x08/RB_DDR_LO = 0x48/' original.h >sw/ring_dma.h
rebuild() {
    make -C build-5 -f Vconsumer.mk -W ../sw/ring_dma.h >"$1" 2>&1
}
rebuild stale-build.log
if build-5/Vconsumer >stale.log 2>&1; then
    echo 'FAIL stale header went undetected' >&2
    exit 1
fi
grep -Fq 'header/RALF offset mismatch' stale.log
mv original.h sw/ring_dma.h
rebuild restored-build.log
build-5/Vconsumer >restored.log
cmp run-5.log restored.log
sha256sum --check --quiet manifest.sha256
echo 'PASS detected stale DDR_LO offset and restored clean run'

# A lint-only exit code does not execute initial parameter guards.
ulimit -c 0
for pair in '3 4' '5 17' '64 4' '5 0'; do
    read -r n id <<< "$pair"
    if bash parameters.sh "$n" "$id" 2>guard.log; then
        echo "FAIL accepted NODES=$n ID_WIDTH=$id" >&2
        exit 1
    fi
    grep -Fq 'Expected NODES' guard.log
    bad="invalid-$n-$id"
    opts=(--top-module axi4_ring_dma -f "$list" -GNODES="$n" -GID_WIDTH="$id"
          --assert -DRING_ASSERT -Wall -Wno-PINCONNECTEMPTY)
    if ! "$v" --lint-only "${opts[@]}" >"$bad-lint.log" 2>&1; then
        grep -Eq '%Warning-(UNSIGNED|ASCRANGE)' "$bad-lint.log"
        echo "PASS $bad preflight rejected, lint failed on warnings"
        continue
    fi
    "$v" --binary -j 3 --Mdir "$bad" "${opts[@]}" >"$bad-build.log" 2>&1
    if timeout 5s "$bad/Vaxi4_ring_dma" >"$bad.log" 2>&1; then
        echo "FAIL simulated invalid parameters $n $id" >&2
        exit 1
    fi
    if (( n < 4 || n > 63 )); then
        grep -Fq 'Require 4 <= NODES <= 63' "$bad.log"
    else
        grep -Fq 'Require 1 <= ID_WIDTH <= 16' "$bad.log"
    fi
    echo "PASS $bad preflight rejected, lint accepted, simulation rejected"
done
