#!/usr/bin/env bash
set -eo pipefail
if [[ -n ${RING_VCS_ENV:-} ]]; then source "$RING_VCS_ENV"; fi
cd "$(dirname "$0")/../.."
root=$PWD
output=${1:-$(mktemp -d)}
mkdir -p "$output"
cd "$output"
echo "RAL output directory $PWD"
command -v ralgen
timeout -k 5s 15s ralgen -full64 -v
timeout -k 5s "${RALGEN_TIMEOUT:-600}s" ralgen -full64 -uvm -B -l sv -t ring_dma "$root/ral/ring_dma.ralf"
grep -El 'class[[:space:]]+ral_sys_ring_dma([[:space:]]|$)' ral_ring_dma.sv
