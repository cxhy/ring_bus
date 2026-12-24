#!/usr/bin/env bash
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
out=$(mktemp -d "${TMPDIR:-/tmp}/ring-writer.XXXXXXXX")
echo "Logs: $out"
cd "$out"
timeout -k 5s 180s "${RING_VCS:-vcs}" -full64 -sverilog +define+RB_SVT -top writer_tb \
    "$here/../../rtl/axi_dma/axi_ring_writer.sv" "$here/rb_io.sv" "$here/writer_tb.sv" \
    >compile.log 2>&1 || { tail -30 compile.log; exit 1; }

for t in good bad_strobe bad_last early_b; do
    rc=0
    timeout -k 5s 90s ./simv -no_save "+$t" > "$t.log" 2>&1 || rc=$?
    case $t in
        good) marker='^PASS DDR_PREFIX' ;;
        bad_strobe) marker='DDR_WSTRB' ;;
        bad_last) marker='DDR_WLAST' ;;
        early_b) marker='DDR_EARLY_B' ;;
    esac
    if (( rc == 124 || rc == 137 )) || ! grep -E "$marker" "$t.log" ||
       { [[ $t == good ]] && { (( rc != 0 )) || grep -Eq '^(Error|Fatal)' "$t.log"; }; } ||
       { [[ $t != good ]] && grep -q '^PASS DDR_PREFIX' "$t.log"; }; then
        tail -20 "$t.log"
        exit 1
    fi
done
