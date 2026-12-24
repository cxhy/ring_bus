#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../.."
out=${1:-$(mktemp -d)}
mkdir -p "$out"
out=$(realpath "$out")
echo "Results in $out"
uv run --no-project python -B verification/ip_review/lab/variants.py "$out"
for sample in $(seq 1 "${REPEATS:-1}"); do
    dirs=("$out"/*/rtl)
    if ((sample % 2 == 0)); then mapfile -t dirs < <(printf '%s\n' "${dirs[@]}" | tac); fi
    printf '%s\n' "${dirs[@]}" | xargs -P "${JOBS:-2}" -n1 bash -ec '
        d=${2%/rtl}
        bash "$d/verification/axi_formal/resource/measure.sh" "$d/map-$1" > "$d/measure-$1.txt"
        echo "${d##*/} $1 $(head -1 "$d/measure-$1.txt")"
    ' _ "$sample"
done
