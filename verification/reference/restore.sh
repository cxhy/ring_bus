#!/usr/bin/env bash
set -euo pipefail
case ${1:-} in
    pre-csr|pre-min4) name=$1 ;;
    *) echo "Usage: bash $0 {pre-csr|pre-min4} NEW_DIRECTORY" >&2; exit 2 ;;
esac
mkdir "${2:?specify a new directory}"
out=$(realpath "$2")
ref=$(cd "$(dirname "$0")" && pwd)
cd "$ref/../.."
list=rtl/axi4/axi4_ring_dma.f
mapfile -t files < "$list"
cp --parents "$list" "${files[@]}" "$out"
cd "$out"
patch --silent --batch --forward --fuzz=0 -p1 < "$ref/$name.patch"
sha256sum --check --strict --quiet "$ref/$name.sha256"
