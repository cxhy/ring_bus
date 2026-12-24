#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../.."
tmp=$(mktemp)
trap 'unlink "$tmp"' EXIT
"${CC:-cc}" -std=c11 -Wall -Wextra -Werror -pedantic -Isw sw/ring_dma_driver.c \
    verification/integration/driver/test.c -o "$tmp"
"$tmp"
"${CXX:-c++}" -std=c++17 -Wall -Wextra -Werror -pedantic -x c++ -fsyntax-only sw/ring_dma_driver.h
