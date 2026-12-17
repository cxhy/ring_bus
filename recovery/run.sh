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
    local -a trace=()
    if [[ -n ${VCD:-} ]]; then
        trace=(--trace-vcd --trace-depth 1)
        set -- "$@" "+vcd=$VCD"
    fi
    "$verilator_bin" --binary -j 4 --timing --assert --top-module tb_recovery \
        "${trace[@]}" --Mdir "$build/obj" "$source" recovery/tb_recovery.sv >"$build/build.log" || {
            cat "$build/build.log" >&2
            exit 1
        }
    "$build/obj/Vtb_recovery" "$@"
}
case ${1:-test} in
    baseline) run ref/ringbus/ring_bus.sv +baseline ;;
    test) run "${2:-recovery/node_biu.sv}" ;;
    synth)
        command -v uv
        uv --version
        cp recovery/node_biu.sv "$build/"
        (
            cd "$build"
            uv run --no-project --python 3.13 --with yowasp-yosys==0.72.0.0.post1310 \
                yowasp-yosys -Q -T -p "read_slang -j 1 --top node_biu node_biu.sv;
                synth -top node_biu -noabc; check -assert; write_verilog -noattr netlist.v" \
                >synthesis.log || { cat synthesis.log >&2; exit 1; }
            grep -E "Build succeeded|Found and reported" synthesis.log
            # Yosys flattens the port types. The same testbench still needs the typedef.
            sed '/^module node_biu/,$ d' node_biu.sv > gate.sv
            cat netlist.v >> gate.sv
        )
        run "$build/gate.sv" ;;
    *) echo 'usage: bash recovery/run.sh [baseline|synth|test [source.sv]]' >&2; exit 2 ;;
esac
