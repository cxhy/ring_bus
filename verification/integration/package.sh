#!/usr/bin/env bash
set -euo pipefail
v=$(command -v "${VERILATOR:-verilator}") || { echo "Verilator not found" >&2; exit 1; }
[[ $v == /* ]] || v="$PWD/$v"
export VERILATOR="$v"
export LC_ALL=C
cd "$(dirname "$0")/../.."
output=${1:-$(mktemp -d)}
out=$(mktemp -d)
echo "Package evidence in $out"
archive=$(python3 integration/package.py --with-dv "$output")
echo "$archive"
revision=$(git rev-parse HEAD)
id=${revision:0:12}
ip=ring_bus-$id
dv=ring_dv-$id
pair=ring_pair-$id.json
python3 integration/package.py --with-dv "$out"
for file in "$ip.tar.gz" "$dv.tar.gz" "$pair"; do
    cmp "$output/$file" "$out/$file"
done
cd "$out"
for kit in "$ip" "$dv"; do
    sha256sum --check --strict "$kit.tar.gz.sha256"
    tar -xzf "$kit.tar.gz"
    (cd "$kit" && sha256sum --check --strict --quiet SHA256SUMS)
    test "$(cat "$kit/REVISION")" = "$revision"
done
check_pair() { python3 "$ip/integration/check_pair.py" "$pair" "$ip" "$dv"; }
check_pair
cp "$dv/REVISION" original
cp "$dv/SHA256SUMS" sums
printf '%040d\n' 0 > "$dv/REVISION"
(
    cd "$dv"
    sed -i '/  REVISION$/d' SHA256SUMS
    sha256sum REVISION >> SHA256SUMS
    sha256sum --check --strict --quiet SHA256SUMS
)
if check_pair >mixed.log 2>&1; then exit 1; fi
grep -F "expected revision $revision" mixed.log
mv original "$dv/REVISION"
mv sums "$dv/SHA256SUMS"
echo '// drift' >> "$dv/verification/dv/ring_api.svh"
if check_pair >api.log 2>&1; then exit 1; fi
grep -F "ring_api.svh: digest differs" api.log
tar -xzf "$dv.tar.gz" "$dv/verification/dv/ring_api.svh"
check_pair
cd "$ip"
mkdir "$out/home"
cp sw/ring_dma.h "$out/good"
echo '// drift' >>sw/ring_dma.h
if bash integration/verify.sh >"$out/drift.log" 2>&1; then exit 1; fi
grep -F 'sw/ring_dma.h: FAILED' "$out/drift.log"
cp "$out/good" sw/ring_dma.h
env -i PATH=/usr/bin:/bin yosys -V
env -i HOME="$out/home" PATH=/usr/bin:/bin LANG=C \
    VERILATOR="$VERILATOR" bash integration/verify.sh --formal
echo "PASS identical archives, drift control and clean extraction"
