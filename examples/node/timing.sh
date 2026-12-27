#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
build=$(mktemp -d)
trap 'rm -rf "$build"' EXIT

"${VERILATOR:-verilator}" --binary --timing --assert -DRING_ASSERT \
    --quiet-build --top-module timing --Mdir "$build" \
    rtl/node_biu.sv examples/node/device.sv examples/node/timing.sv
"$build/Vtiming" +verilator+quiet
