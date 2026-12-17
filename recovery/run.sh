#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
verilator_bin=${VERILATOR:-/home/guodz/app/verilator/v5.052/bin/verilator}
"$verilator_bin" --version
build=$(mktemp -d)
trap 'rm -rf "$build"' EXIT
run() {
    local source=$1
    shift
    "$verilator_bin" --binary -j 4 --timing --assert --top-module tb_recovery \
        --Mdir "$build/obj" "$source" recovery/tb_recovery.sv >"$build/build.log" || {
            cat "$build/build.log" >&2
            exit 1
        }
    "$build/obj/Vtb_recovery" "$@"
}
case ${1:-test} in
    baseline) run ref/ringbus/ring_bus.sv +baseline ;;
    test) run "${2:-recovery/node_biu.sv}" ;;
    *) echo 'usage: bash recovery/run.sh [baseline|test [source.sv]]' >&2; exit 2 ;;
esac
