#!/usr/bin/env bash
set -eo pipefail
if [[ -n ${DC_ENV:-} ]]; then
    source "$DC_ENV"
fi
set -u
cd "$(dirname "$0")/../.."
export RING_BUS_ROOT=$PWD
command -v dc_shell
work=$(mktemp -d)
echo "DC logs: $work"
cd "$work"
status=0
timeout -k 5s 180s dc_shell -no_home_init -no_local_init -no_gui \
    -f "$RING_BUS_ROOT/verification/axi4/dc.tcl" -output_log_file dc.log >run.log 2>&1 || status=$?
if (( status != 0 )) || grep -q '^Error:' run.log || ! grep -qx 'PASS DC compatibility' run.log; then
    grep -E '^(Error:|FAIL )' run.log || tail -20 run.log
    exit 1
fi
grep -E '^ *(Version |PASS )' run.log
