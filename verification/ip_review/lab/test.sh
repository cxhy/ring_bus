#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../.."
out=$(realpath "${1:?pass the variant directory}")
shift
v=${VERILATOR:-verilator}
"$v" --version
for name in "$@"; do
    p=$out/$name
    test=access
    flags=()
    if [[ $name == watch || $name == bitmap ]]; then
        test=diagnostic
        if [[ $name == watch ]]; then flags=(-CFLAGS -DWATCH); fi
    fi
    (cd "$p"
    "$v" --cc --exe --build -j 2 --assert -DRING_ASSERT --top-module axi4_tb \
        --Mdir obj -CFLAGS "-std=c++17 -DAXI_ID_WIDTH=4 -I$OLDPWD/verification/axi4 -I$OLDPWD/sw" \
        "${flags[@]}" -f rtl/axi4/axi4_ring_dma.f verification/axi4/axi4_tb.sv \
        "$OLDPWD/verification/ip_review/lab/$test.cpp" >build.log 2>&1 || { tail -15 build.log; exit 1; }
    ./obj/Vaxi4_tb "$name" | tee run.log)
done
