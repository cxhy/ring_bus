#!/usr/bin/env bash
set -eo pipefail
bench=$(cd "$(dirname "$0")" && pwd)
repo=$(cd "$bench/../.." && pwd)
backend=${1:-svt}
case "$backend" in
    svt|pins) ;;
    *) echo 'Usage: bash verification/uvmf/run.sh [svt|pins]' >&2; exit 2 ;;
esac
if [[ -n ${RING_VCS_ENV:-} ]]; then
    source "$RING_VCS_ENV"
fi
set -u
compiler=${RING_VCS:-vcs}
uvmf=${UVMF_HOME:?set UVMF_HOME to the UVMF payload directory}/uvmf_base_pkg
out=$(mktemp -d "${TMPDIR:-/tmp}/ring-$backend.XXXXXXXX")
cd "$out"
echo "Logs: $out"
read -ra seeds <<< "${SEED-1}"
[[ ${#seeds[@]} -gt 0 ]] || { echo "SEED is empty" >&2; exit 2; }
for seed in "${seeds[@]}"; do
    [[ $seed =~ ^[0-9]+$ ]] || { echo "Invalid SEED $seed" >&2; exit 2; }
done
mapfile -t rtl < "$repo/rtl/axi4/axi4_ring_dma.f"
rtl=("${rtl[@]/#/$repo/}")
opts=(-j4 -full64 -sverilog -timescale=1ns/1ps -ntb_opts uvm-1.2 +define+RING_ASSERT+RB_UVMF
      +incdir+"$uvmf" +incdir+"$bench" -top rb_top)
case "$backend:${TARGET_TIMEOUT:-0}" in
    *:0) ;;
    pins:1024) opts+=(+define+RB_TARGET_TIMEOUT=1024) ;;
    *) echo 'Use TARGET_TIMEOUT=0 or TARGET_TIMEOUT=1024 with pins' >&2; exit 2 ;;
esac
sources=("$uvmf/uvmf_base_pkg_hdl.sv" "$uvmf/uvmf_base_pkg.sv")
sim=()
if [[ $backend == svt ]]; then
    : "${DESIGNWARE_HOME:?set DESIGNWARE_HOME to your VIP root}"
    version=${RING_VIP_VERSION:-Y-2026.03}
    amba=$DESIGNWARE_HOME/vip/svt/amba_svt/$version
    common=$DESIGNWARE_HOME/vip/svt/common/$version
    export LD_LIBRARY_PATH="$amba/C/lib/linux64:$common/C/lib/linux64${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
    opts+=(+define+RB_SVT+UVM_DISABLE_AUTO_ITEM_RECORDING +define+DESIGNWARE_INCDIR="$DESIGNWARE_HOME"
           +incdir+"$amba/sverilog/include" +incdir+"$common/sverilog/include")
    sources+=("$amba/sverilog/include/svt_axi.uvm.pkg")
fi
sources+=("${rtl[@]}" "$bench/rb_io.sv" "$repo/verification/axi4/axi4_tb.sv" "$bench/rb_check.sv")
if [[ $backend == svt ]]; then sources+=("$bench/ring_vip_pkg.sv"); fi
sources+=("$bench/rb_test_pkg.sv" "$bench/rb_top.sv")
if [[ ${COVERAGE:-0} == 1 ]]; then
    echo '+tree rb_top.fixture 0' > hier.cfg
    sim=(-cm line+branch+fsm+tgl+assert)
    opts+=("${sim[@]}" -cm_hier hier.cfg)
fi
{
    command -v "$compiler"
    printf 'backend=%s seeds=%s\n' "$backend" "${seeds[*]}"
    printf '%q ' "$compiler" "${opts[@]}" "${sources[@]}"
    printf '\n'
    sha256sum "${rtl[@]}" "$repo/verification/axi4/axi4_tb.sv" "$bench"/*.sv{,h}
} > build.txt
if ! timeout -k 5s 360s "$compiler" "${opts[@]}" "${sources[@]}" > compile.log 2>&1; then
    tail -40 compile.log >&2
    exit 1
fi
for seed in "${seeds[@]}"; do
    log=seed-$seed.log
    if ! timeout -k 5s 120s ./simv -no_save +ntb_random_seed="$seed" +UVM_VERBOSITY=UVM_LOW \
            "${sim[@]}" -cm_name "seed_$seed" > "$log" 2>&1 ||
       ! grep -Eq '\[RING_RESULT\] checks=[1-9][0-9]* tasks=[1-9][0-9]*' "$log" ||
       ! grep -Eq '^UVM_ERROR[[:space:]]*:[[:space:]]+0$' "$log" ||
       ! grep -Eq '^UVM_FATAL[[:space:]]*:[[:space:]]+0$' "$log" ||
       grep -Eq '^(Error[-:]|Fatal:|UVM_(ERROR|FATAL)[[:space:]]+[^[:space:]:])' "$log"; then
        echo "FAIL $backend seed=$seed" >&2
        tail -40 "$log" >&2
        exit 1
    fi
    grep -E ' \[(PIN_COVER|DMA_COVER|RING_RESULT)\] ' "$log"
    echo "PASS $backend seed=$seed"
done
if [[ ${COVERAGE:-0} == 1 ]]; then
    for seed in "${seeds[@]}"; do
        test -s "simv.vdb/snps/coverage/db/testdata/seed_$seed/line.verilog.data.xml"
    done
    echo "Coverage database: $out/simv.vdb"
fi
