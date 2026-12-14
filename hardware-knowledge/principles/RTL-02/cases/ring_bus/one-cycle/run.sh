#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
build=$(mktemp -d)
trap 'rm -rf -- "$build"' EXIT
command -v verilator
verilator --version
verilator --binary --timing --top-module tb --Mdir "$build" tb.sv >"$build/build.log" || {
  cat "$build/build.log" >&2
  exit 1
}
"$build/Vtb"
