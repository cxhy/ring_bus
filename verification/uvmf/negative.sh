#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/verification/axi4"
cp -R rtl "$work/"
cp -R verification/uvmf "$work/verification/"
cp verification/axi4/axi4_tb.sv "$work/verification/axi4/"

expect_detection() {
    local name=$1 pattern=$2 log
    if SEED=184 COVERAGE=0 bash "$work/verification/uvmf/run.sh" pins > "$work/output" 2>&1; then
        echo "FAIL $name escaped detection" >&2
        exit 1
    fi
    log=$(sed -n 's/^Logs: //p' "$work/output")
    echo "Mutant log: $log/seed-184.log"
    grep -Em1 "$pattern" "$log/seed-184.log" || {
        tail -20 "$work/output" >&2
        exit 1
    }
    echo "PASS detected $name"
}

writer=rtl/axi_dma/axi_ring_writer.sv
sed "/assign m1_axi_wdata *=/s/;$/ ^ 32'd1;/" "$writer" > "$work/$writer"
expect_detection WDATA 'UVM_ERROR .*\.DDR_W \[SCBD\].*MISMATCH'

sed '/assign store_done =/s/= .*;/= m1_axi_wlast \&\& m1_axi_wvalid \&\& m1_axi_wready;/' \
    "$writer" > "$work/$writer"
expect_detection early_completion 'UVM_FATAL .*\[EARLY_IRQ\]'
cp "$writer" "$work/$writer"

fixture=verification/axi4/axi4_tb.sv
sed 's/bmi_wr_node(reg_wr)/bmi_wr_node(mem_wr)/;s/bmi_wr(mem_wr)/bmi_wr(reg_wr)/' \
    "$fixture" > "$work/$fixture"
expect_detection swapped_strobes 'UVM_FATAL .*\[DEVICE_PORT\]'
cp "$fixture" "$work/$fixture"

node=rtl/node_biu.sv
sed "/encode({SYNC, incoming.src/s/ + 39'd1//" "$node" > "$work/$node"
expect_detection sync_hop 'UVM_FATAL .*\[SYNC\] incorrect timestamp on returning SYNC'
cp "$node" "$work/$node"

bridge=rtl/axi4/axi4_ring_dma.sv
sed '/\.m1_axi_bresp(m1_axi_bid/s/(m1_axi_bid .*)/(m1_axi_bresp)/' "$bridge" > "$work/$bridge"
expect_detection ignored_bid 'UVM_FATAL .*\[VALUE\] RDATA\[010000004\] got 00000002 expected 00000004'
cp "$bridge" "$work/$bridge"

sed '/bad_frame |= \^ring_in;/d' "$node" > "$work/$node"
expect_detection ignored_parity 'UVM_FATAL .*\[VALUE\] fault arrival got 00000000 expected 00000001'
