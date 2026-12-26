#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
build=$(mktemp -d)
trap 'rm -rf "$build"' EXIT

"${VERILATOR:-verilator}" --binary --timing --assert -DRING_ASSERT \
    --quiet-build --top-module tb --Mdir "$build" \
    rtl/node_biu.sv examples/node/device.sv examples/node/tb.sv
"$build/Vtb" +verilator+quiet
