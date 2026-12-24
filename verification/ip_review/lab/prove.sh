#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../.."
d=$(realpath "${1:?pass the variant directory}")
for name in base min4 parallel; do
    bash verification/axi_formal/resource/equiv.sh "$d/$name/eq" "$d/$name"
done
# The original reader assumptions are identical for both implementations.
for name in base last; do
    sub=$d/$name
    mkdir -p "$sub/verification/axi_formal"
    cp verification/axi_formal/{run.sh,reader.sv,writer.sv} "$sub/verification/axi_formal/"
    bash "$sub/verification/axi_formal/run.sh"
done
