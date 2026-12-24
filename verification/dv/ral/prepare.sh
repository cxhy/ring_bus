#!/usr/bin/env bash
set -euo pipefail
if [[ $# != 2 || $1 -ef $2 || ! -f $1 ]]; then
    echo "usage: $0 ral_ring_dma.sv ring_ral_model.svh (distinct paths)" >&2
    exit 2
fi
tmp=$(mktemp "$2.XXXXXX")
trap 'rm -f "$tmp"' EXIT
awk '
{
    line = $0
    gsub(/[[:space:]]/, "", line)
    if (line == "uvm_config_db#(uvm_reg_block)::set(null,\"\",\"RegisterModel_Debug\",this);") {
        removed++
        next
    }
    if (line ~ /uvm_config_db|RegisterModel_Debug/) unknown++
    if (line == "classral_sys_ring_dmaextendsuvm_reg_block;") models++
    print
}
END {
    if (models != 1 || removed > 1 || unknown) {
        print "Unexpected ralgen model or configuration publication" > "/dev/stderr"
        exit 1
    }
}' "$1" > "$tmp"
mv "$tmp" "$2"
