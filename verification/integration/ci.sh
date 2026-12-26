#!/usr/bin/env bash
set -euo pipefail
v=$(command -v "${VERILATOR:-verilator}") || { echo "Verilator not found" >&2; exit 1; }
[[ $v == /* ]] || v="$PWD/$v"
export VERILATOR="$v"
cd "$(dirname "$0")/../.."
if (( $# > 1 )); then echo "Usage: bash $0 [reviewed-commit]" >&2; exit 2; fi
out=$(mktemp -d)
echo "Evidence in $out"
unset TEST_CPP SEED ID_WIDTH
revision=$(git rev-parse HEAD)
inputs=(rtl integration verification sw ral tools docs/spec)
check_source() {
    test "$(git rev-parse HEAD)" = "$revision"
    git diff --exit-code "$revision" -- "${inputs[@]}"
    if [[ -n $(git ls-files --others --exclude-standard -- "${inputs[@]}") ]]; then
        echo "Untracked verification or package inputs" >&2
        exit 1
    fi
}
run() {
    echo "Revision $revision"
    check_source
    git --version
    python3 --version
    gcc --version
    g++ --version
    "$VERILATOR" --version
    if (( $# )); then python3 verification/integration/interfaces.py "$1"; fi
    python3 tools/gen_dma_ralf.py --check
    python3 integration/check.py integration/example.json
    TEST_CPP="$PWD/verification/axi4/example.cpp" SEED=1 bash verification/axi4/run.sh | tee "$out/example.log"
    grep -q '^PASS AXI4 example, register 42, burst 10/20, DMA IN 99$' "$out/example.log"
    ID_WIDTH=4 SEED=301 bash verification/axi4/run.sh | tee "$out/regression.log"
    grep -q '^PASS axi4 ID_WIDTH=4 seed=301 ' "$out/regression.log"
    bash verification/axi4/negative.sh
    bash verification/integration/package.sh "$out"
    check_source
    echo "PASS open checks $revision"
}
run "$@" 2>&1 | tee "$out/ci.log"
