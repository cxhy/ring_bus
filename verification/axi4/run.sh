#!/usr/bin/env bash
set -euo pipefail
dir=$(cd "$(dirname "$0")" && pwd)
root="$dir/../.."
rtl=${1:-"$root/rtl/axi4"}
[[ -r "$rtl/axi4_ring_dma.sv" ]] || { echo "Missing $rtl/axi4_ring_dma.sv" >&2; exit 1; }
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
v=${VERILATOR:-verilator}
if [[ $v == */* && $v != /* ]]; then v="$PWD/$v"; fi
width=${ID_WIDTH:-4}
cpp=${TEST_CPP:-"$dir/regression.cpp"}
ln -s "$dir" "$root/sw" "$work/"
ln -s "$(realpath "$(dirname "$cpp")")" "$work/src"
filelist=rtl/axi4/axi4_ring_dma.f
if [[ -n ${1:-} ]]; then
    ln -s "$(realpath "$rtl")" "$work/bridge"
    sed "s|^rtl/axi4/axi4_ring_|$work/bridge/axi4_ring_|" "$root/$filelist" >"$work/bridge.f"
    filelist="$work/bridge.f"
    if [[ ! -e "$rtl/axi4_ring_slave.sv" ]]; then
        sed -i '/\/axi4_ring_slave\.sv$/d' "$filelist"
    fi
fi
"$v" --version
cd "$root"
"$v" --cc --exe --build -j 4 --assert -DRING_ASSERT --top-module axi4_tb --Mdir "$work" \
    -GID_WIDTH="$width" -CFLAGS "-std=c++17 -DAXI_ID_WIDTH=$width -Iaxi4 -Isw" \
    -f "$filelist" verification/axi4/axi4_tb.sv "$work/src/${cpp##*/}" \
    >"$work/build.log" || { cat "$work/build.log" >&2; exit 1; }
cd "$OLDPWD"
for seed in ${SEED:-301 302 303}; do
    "$work/Vaxi4_tb" "$seed"
done
