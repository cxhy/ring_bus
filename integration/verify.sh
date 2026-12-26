#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
verify_files() {
    if [[ ! -e integration/package.py || -e REVISION || -e SHA256SUMS ]]; then
        test -s REVISION
        sha256sum --check --strict --quiet SHA256SUMS
        echo "Verified ring_bus $(cat REVISION)"
    fi
}
verify_files
python3 integration/check.py integration/example.json
python3 verification/integration/policy/test.py
bash verification/integration/driver/run.sh
bash verification/integration/route/run.sh
bash verification/ip_review/integration/run.sh
python3 verification/capacity/parameters.py
bash verification/capacity/run.sh
if [[ ${1:-} == --formal ]]; then
    bash verification/integration/reset/run.sh
fi
verify_files
