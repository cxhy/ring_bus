#!/usr/bin/env bash
set -eo pipefail
cd "$(dirname "$0")/../.."
root=$PWD
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cd "$work"
command -v vcs
timeout -k 5s 15s vcs -ID
timeout -k 5s 180s vcs -full64 -sverilog +define+RING_ASSERT -top axi_four \
    "$root/rtl/node_biu.sv" "$root"/rtl/axi_dma/*.sv \
    "$root/verification/axi_host/host_tb.sv" "$root/verification/iso/known.sv" \
    "$root/verification/axi_four/axi_four.sv"
timeout -k 5s 30s ./simv | tee run.log
grep -q '^PASS axi_four ' run.log
test "$(grep -c '^Checking visible signals at ' run.log)" = 4
! grep -Eq '^(Error|Fatal)' run.log || exit 1
