#!/usr/bin/env bash
set -eo pipefail
cd "$(dirname "$0")/../.."
root=$PWD
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
uv run --no-project --python 3.12 python tools/gen_dma_ralf.py --check
bash verification/ral/ralgen.sh "$work"
tclsh verification/ral/expand.tcl ral/ring_dma.ralf >"$work/map.svh"
cd "$work"
command -v vcs
timeout -k 5s 15s vcs -ID
timeout -k 5s 300s vcs -full64 -sverilog -timescale=1ns/1ps -ntb_opts uvm-1.2 -debug_access+all \
    +define+RING_DMA_UVM+RING_ASSERT +incdir+"$root/verification/ral" +incdir+"$work" \
    -top ral_tb "$root"/rtl/node_biu.sv "$root"/rtl/axi_dma/*.sv "$root"/rtl/axi4/*.sv \
    "$root"/verification/ral/ral_tb.sv "$root"/verification/ral/deposit.cpp
timeout -k 5s 180s ./simv -no_save | tee run.log
grep -q '^PASS UVM RAL ' run.log
grep -q '^PASS 36 RALF ' run.log
! grep -Eq '^(Error|Fatal|UVM_ERROR |UVM_FATAL )' run.log || exit 1
