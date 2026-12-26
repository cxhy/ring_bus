#!/usr/bin/env bash
set -euo pipefail
case ${1:-} in
    pre-csr|pre-min4|pre-j) name=$1 ;;
    *) echo "Usage: bash $0 {pre-csr|pre-min4|pre-j} NEW_DIRECTORY" >&2; exit 2 ;;
esac
mkdir "${2:?specify a new directory}"
out=$(realpath "$2")
ref=$(cd "$(dirname "$0")" && pwd)
cd "$ref/../.."
list=rtl/axi4/axi4_ring_dma.f
mapfile -t files < "$list"
for file in "$list" "${files[@]}"; do
    if [[ $file != rtl/axi4/capacity.sv ]]; then cp --parents "$file" "$out"; fi
done
cd "$out"
restore_version() {
    patch --silent --batch --forward --fuzz=0 -p1 < "$ref/$1.patch"
    sha256sum --check --strict --quiet "$ref/$1.sha256"
}
restore_version pre-j
if [[ $name != pre-j ]]; then
    restore_version "$name"
fi
