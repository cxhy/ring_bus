#!/usr/bin/env bash
# Synthesize each of the three distinct parameterizations, then reuse the scoreboard.
set -euo pipefail
cd "$(dirname "$0")/../.."
build=$(mktemp -d)
trap 'rm -rf "$build"' EXIT
cp "${1:-prototypes/ring49/node_biu.sv}" "$build/node_biu.sv"
command -v uv
uv --version
(
    cd "$build"
    sed -n '1,/^);/p' node_biu.sv > mapped.sv
    parameter=
    if [[ -n ${DEV_TIMEOUT_CYCLES:-} ]]; then
        [[ $DEV_TIMEOUT_CYCLES =~ ^[0-9]+$ ]] || exit 2
        parameter="-GDEV_TIMEOUT_CYCLES=$DEV_TIMEOUT_CYCLES"
    fi
    for id in 0 1 2; do
        echo "node ID=$id"
        uv run --no-project --python 3.13 --with yowasp-yosys==0.72.0.0.post1310 \
            yowasp-yosys -Q -T -p "read_slang -j 1 --top node_biu -GID=$id $parameter node_biu.sv;
                synth -noabc -top node_biu; check -assert; stat; ltp -noff;
                rename node_biu node_$id; write_verilog -noattr node_$id.v" > synth.log 2>&1 || {
                tail -60 synth.log; exit 1;
            }
        grep -E 'Build succeeded|Found and reported| cells$|Longest topological path' synth.log | tail -6
        echo "    if (ID == $id) begin : g_$id node_$id gate (.*); end" >> mapped.sv
    done
    echo endmodule >> mapped.sv
    cat node_{0,1,2}.v >> mapped.sv
)
bash "${SCOREBOARD:-verification/v1/run.sh}" "$build/mapped.sv"
