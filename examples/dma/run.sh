#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
bash verification/ip_review/integration/run.sh
TEST_CPP="$PWD/examples/dma/recover.cpp" SEED=1 ID_WIDTH=4 bash verification/axi4/run.sh
