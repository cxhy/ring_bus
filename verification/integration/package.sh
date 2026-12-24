#!/usr/bin/env bash
set -euo pipefail
export LC_ALL=C
cd "$(dirname "$0")/../.."
output=${1:-$(mktemp -d)}
out=$(mktemp -d)
echo "Package evidence in $out"
archive=$(python3 integration/package.py "$output")
echo "$archive"
repeat=$(python3 integration/package.py "$out")
cmp "$archive" "$repeat"
cd "$out"
sha256sum -c ./*.tar.gz.sha256
tar -xzf ./*.tar.gz
cd ring_bus-*/
sha256sum --check --strict --quiet SHA256SUMS
mkdir "$out/home"
cp sw/ring_dma.h "$out/good"
echo '// drift' >>sw/ring_dma.h
if bash integration/verify.sh >"$out/drift.log" 2>&1; then exit 1; fi
grep -F 'sw/ring_dma.h: FAILED' "$out/drift.log"
cp "$out/good" sw/ring_dma.h
env -i HOME="$out/home" PATH=/usr/bin:/bin LANG=C \
    VERILATOR="$(command -v "${VERILATOR:-verilator}")" bash integration/verify.sh --formal
echo "PASS identical archives, drift control and clean extraction"
