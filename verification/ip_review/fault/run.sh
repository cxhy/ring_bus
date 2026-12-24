#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../.."
src="$PWD/verification/ip_review/fault"
out=${1:-$(mktemp -d)}
mkdir -p "$out"
out=$(realpath "$out")
echo "Evidence in $out"
v=${VERILATOR:-verilator}
"$v" --version
ulimit -c 0
mapfile -t files < rtl/axi4/axi4_ring_dma.f
sha256sum "${files[@]}" verification/axi4/axi4_tb.sv sw/ring_dma.h "$src"/{cases.cpp,run.sh} > "$out/sources.sha256"
# Expose only the business node's reset and return link on the test fixture.
sed '/input  logic clk, rst_n,/a\    input logic reset_target, input logic [48:0] damage, output logic [48:0] returned,
     s/\.clk, \.rst_n, \.ring_in(ring_out)/.clk, .rst_n(rst_n \&\& !reset_target), .ring_in(ring_out)/
     s/assign ring_in = target_tx;/assign returned = target_tx; assign ring_in = target_tx ^ damage;/' \
    verification/axi4/axi4_tb.sv > "$out/axi4_tb.sv"
grep -q 'assign ring_in = target_tx \^ damage' "$out/axi4_tb.sv"
grep -Fq '.rst_n(rst_n && !reset_target)' "$out/axi4_tb.sv"
build() {
    local dir="$out/$1"
    shift
    mkdir -p "$dir"
    "$v" --cc --exe --build -j 3 --assert --trace --top-module axi4_tb --Mdir "$dir" -GID_WIDTH=4 \
        -CFLAGS "-std=c++17 -I$PWD/sw" "$@" "${files[@]}" "$out/axi4_tb.sv" "$src/cases.cpp" \
        >"$dir/build.log" 2>&1 || { tail -30 "$dir/build.log"; exit 1; }
}
observe() {
    local dir="$out/$1" test
    shift
    for test; do
        "$dir/Vaxi4_tb" "$test" "$dir/$test.vcd" > "$dir/$test.log"
        "$dir/Vaxi4_tb" "$test" > "$dir/$test.repeat"
        cmp "$dir/$test.log" "$dir/$test.repeat"
        grep -F "PASS $test " "$dir/$test.log"
    done
}
# Each malformed burst must first fail at the unchanged RLAST assertion.
# A diagnostic rerun of the same binary records the outcome and also fails.
violation() {
    local dir="$out/$1" line=$2 test rc tag expected log suffix
    shift 2
    for test; do
        tag="axi_ring_reader.sv:$line: Assertion failed in TOP.axi4_tb.dut.core.reader:"
        rc=0
        "$dir/Vaxi4_tb" "$test" > "$dir/$test.log" 2>&1 || rc=$?
        echo "$rc" > "$dir/$test.rc"
        [[ $rc != 0 ]]
        grep -F "$tag" "$dir/$test.log"
        expected=1
        if [[ $test == *missing ]]; then expected=2; fi
        for suffix in log repeat; do
            rc=0
            log="$dir/diagnose_$test.$suffix"
            "$dir/Vaxi4_tb" "diagnose_$test" "$dir/diagnose_$test.vcd" > "$log" 2>&1 || rc=$?
            echo "$rc" > "$log.rc"
            [[ $rc == 3 ]]
            [[ $(grep -Fc "$tag" "$log") == "$expected" ]]
            grep -Fq "VIOLATION $test " "$log"
        done
        cmp "$dir/diagnose_$test.log" "$dir/diagnose_$test.repeat"
        echo "EXPECTED violation $test ($dir/diagnose_$test.log)"
    done
}
build checked -DRING_ASSERT
observe checked global local read_clean read_stale write_clean write_stale normal drain_error stall drop parity partial slow nested independent list
violation checked 65 early missing short
build timeout -DRING_ASSERT -DRB_TARGET_TIMEOUT=4
observe timeout normal timeout nested_timeout independent
if [[ -n ${READER_VARIANT:-} ]]; then
    for i in "${!files[@]}"; do
        if [[ ${files[i]} == rtl/axi_dma/axi_ring_reader.sv ]]; then
            files[i]=$(realpath "$READER_VARIANT")
        fi
    done
    sha256sum "${files[@]}" > "$out/variant.sha256"
    build guarded -DRING_ASSERT
    observe guarded normal list drain_error read_stale
    violation guarded 66 reject_early reject_missing reject_short
fi
