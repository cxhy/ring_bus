#!/usr/bin/env bash
set -euo pipefail
mode=${1:-smoke}
case $mode in
    smoke|contracts|matrix|ral|uvmf|svt) ;;
    *) echo "Usage: bash verification/dv/run.sh [smoke|contracts|matrix|ral|uvmf|svt]" >&2; exit 2 ;;
esac
read -ra seeds <<< "${SEED-1}"
(("${#seeds[@]}" > 0)) || exit 2
for seed in "${seeds[@]}"; do [[ $seed =~ ^[0-9]+$ ]] || exit 2; done
cd "$(dirname "$0")/../.."
if [[ -f SHA256SUMS ]]; then sha256sum -c --quiet SHA256SUMS; fi
out=$(mktemp -d "${TMPDIR:-/tmp}/ring-dv-$mode.XXXXXXXX")
echo "Logs: $out"
bash verification/dv/export.sh "$out/src"
cd "$out/src"
opts=(-full64 -j4 -sverilog -timescale=1ns/1ps -ntb_opts uvm-1.2 -top soc_top)
if [[ $mode == contracts ]]; then
    timeout -k 5s 360s "${RING_VCS:-vcs}" -full64 -sverilog -timescale=1ns/1ps -ntb_opts uvm-1.2 \
        -top contract_top -f verification/dv/api.f verification/dv/ring_observer.sv \
        verification/dv/example/contracts.sv > ../compile.log 2>&1 || { tail -35 ../compile.log; exit 1; }
    timeout -k 5s 120s ./simv -no_save > ../contracts.log 2>&1
    grep '^API PASS 67 checks' ../contracts.log
    grep '^CAPACITY PASS 24 checks' ../contracts.log
    grep 'PASS TLM without pins or monitor' ../contracts.log
    grep -Eq '^UVM_ERROR[[:space:]]*:[[:space:]]+0$' ../contracts.log
    grep -Eq '^UVM_FATAL[[:space:]]*:[[:space:]]+0$' ../contracts.log
    if grep -Eq '^(Error[-:]|Fatal:)' ../contracts.log; then exit 1; fi
    exit 0
fi
pre=()
post=()
if [[ $mode == uvmf || $mode == svt ]]; then
    uvmf=${UVMF_HOME:?set UVMF_HOME to the UVMF payload directory}/uvmf_base_pkg
    opts+=(+define+DV_UVMF+DV_ALT +incdir+"$uvmf")
    pre+=("$uvmf/uvmf_base_pkg_hdl.sv" "$uvmf/uvmf_base_pkg.sv")
fi
if [[ $mode == svt ]]; then
    family=${DESIGNWARE_HOME:?set DESIGNWARE_HOME to your VIP root}/vip/svt
    version=${RING_VIP_VERSION:-Y-2026.03}
    amba=$family/amba_svt/$version
    common=$family/common/$version
    export LD_LIBRARY_PATH="$amba/C/lib/linux64:$common/C/lib/linux64${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
    opts+=(+define+RB_SVT+UVM_DISABLE_AUTO_ITEM_RECORDING +define+DESIGNWARE_INCDIR="$DESIGNWARE_HOME"
           +incdir+"$amba/sverilog/include" +incdir+"$common/sverilog/include")
    pre+=("$amba/sverilog/include/svt_axi.uvm.pkg")
    post+=(verification/uvmf/ring_vip_pkg.sv)
fi
if [[ $mode == ral || $mode == uvmf ]]; then
    timeout -k 5s 600s ralgen -full64 -uvm -B -l sv -t ring_dma ral/ring_dma.ralf \
        > ../ralgen.log 2>&1 || { tail -30 ../ralgen.log; exit 1; }
    bash verification/dv/ral/prepare.sh ral_ring_dma.sv ring_ral_model.svh
    opts+=(+define+DV_RAL -debug_access+all +incdir+. +incdir+verification/ral +incdir+verification/dv/ral)
    post+=(verification/dv/ral/ring_ral_pkg.sv verification/ral/deposit.cpp)
fi
build=("${RING_VCS:-vcs}" "${opts[@]}" "${pre[@]}" -f verification/dv/dv.f
       -f verification/dv/example/host.f "${post[@]}" -f verification/dv/example/test.f)
printf '%q ' "${build[@]}" > ../command.txt
timeout -k 5s 360s "${build[@]}" > ../compile.log 2>&1 || { tail -35 ../compile.log; exit 1; }

run_case() {
    local name=$1 want=$2 log=../$1-$seed.log rc=0
    shift 2
    echo "RUN $mode seed=$seed $name $*"
    timeout -k 5s 120s ./simv -no_save +ntb_random_seed="$seed" +UVM_VERBOSITY=UVM_LOW "$@" \
          > "$log" 2>&1 || rc=$?
    if [[ $want == PASS ]]; then
        if ((rc)) || ! grep -q ' \[DV_PASS\] base=' "$log" ||
           ! grep -Eq '^UVM_ERROR[[:space:]]*:[[:space:]]+0$' "$log" ||
           ! grep -Eq '^UVM_FATAL[[:space:]]*:[[:space:]]+0$' "$log" ||
           [[ $(grep -c ' \[RB_STREAM\] .*matched=' "$log") != 11 ]] ||
           grep -Eq '^(Error[-:]|Fatal:|UVM_(ERROR|FATAL)[[:space:]]+[^[:space:]:])' "$log"; then
            tail -40 "$log" >&2; exit 1
        fi
        grep -q ' \[FAULT_CHECK\] SLVERR' "$log"
        if [[ $mode != svt ]]; then
            grep -q ' \[FAULT_CHECK\] busy, timeout' "$log"
            grep -q ' \[RB_STREAM\] DDR_R .*canceled=1 ignored=0' "$log"
        fi
        if [[ $mode == ral || $mode == uvmf ]]; then
            local transfers
            transfers=$(sed -nE 's/.*\[DV_PASS\].* cpu=([0-9]+) .*/\1/p' "$log")
            [[ $transfers =~ ^[1-9][0-9]*$ && $(grep -c '^HOST_CPU ' "$log") == "$transfers" ]] ||
                { echo "Incomplete CPU trace in $log" >&2; exit 1; }
        fi
        grep ' \[DV_PASS\] base=' "$log"
    else
        if ((rc > 1)) || ! grep -Eq "^UVM_FATAL .*\\[$want\\]" "$log" ||
           grep -Eq ' \[DV_PASS\] |^(Error[-:]|Fatal:|UVM_ERROR[[:space:]]+[^[:space:]:])' "$log"; then
            tail -40 "$log" >&2; exit 1
        fi
        echo "DETECTED $want"
    fi
}

summary() {
    sed -n -E 's/.*\[RB_STREAM\] //p; s/.*\[DV_PASS\] base=[[:xdigit:]]+ //p; /^Time: /p' "../$1-$seed.log"
}

for seed in "${seeds[@]}"; do
    case $mode in
        smoke|svt) run_case default PASS ;;
        matrix)
            run_case embedded PASS
            for variant in BARE TASK CALLBACK TLM HOST_CHECK PASSIVE; do
                run_case "$variant" PASS "+$variant"
                diff -u <(summary embedded) <(summary "$variant")
            done
            run_case relocated PASS +BASE=0 +PASSIVE +TLM +CALLBACK +TASK
            diff -u <(summary embedded) <(summary relocated)
            run_case queued PASS +QUEUED_RESET
            grep ' \[QUEUE\] Queued CPU write' "../queued-$seed.log"
            run_case corrupt RB_MISMATCH +CORRUPT
            run_case lost RB_PENDING +PASSIVE +TLM +MISSING
            run_case duplicate RB_UNEXPECTED +HOST_CHECK +DUP
            run_case owner RB_CONFIG +BAD_OWNER
            run_case cancel RB_CANCEL +BARE +BAD_RESET
            ;;
        ral|uvmf)
            base=800000000
            if [[ $mode == uvmf ]]; then base=c00001000; fi
            run_case direct PASS +BASE="$base" +TRACE_CPU
            run_case nested PASS +BASE="$base" +TRACE_CPU +SUBMAP
            run_case explicit PASS +BASE="$base" +TRACE_CPU +SUBMAP +PREDICTOR
            grep ' \[PREDICTOR\] API write' "../explicit-$seed.log"
            grep ' \[RING_RAL\] PASS submap=0' "../direct-$seed.log"
            grep ' \[RING_RAL\] PASS submap=1' "../nested-$seed.log"
            for variant in direct nested explicit; do
                grep ' \[RING_RESET\] In-flight write' "../$variant-$seed.log"
                diff -u <(summary direct) <(summary "$variant")
                diff -u <(grep '^HOST_CPU ' "../direct-$seed.log") <(grep '^HOST_CPU ' "../$variant-$seed.log")
            done
            ;;
    esac
done
echo "PASS $mode seeds=${seeds[*]}"
