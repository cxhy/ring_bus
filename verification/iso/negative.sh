#!/usr/bin/env bash
# Each mutation must fail its intended check. Compile errors are failures too.
set -euo pipefail
cd "$(dirname "$0")/../.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
expect_failure() {
    sed "$1" rtl/node_biu.sv > "$tmp/node_biu.sv"
    if SEED=184 bash verification/iso/run.sh "$tmp/node_biu.sv" > "$tmp/log" 2>&1; then
        echo "Mutation escaped: $2" >&2
        exit 1
    fi
    grep -F "node=1 $2" "$tmp/log" || { tail -20 "$tmp/log"; exit 1; }
}
expect_failure "s/prefer_reply <= 1'b1/prefer_reply <= 1'b0/g" 'reply starved by local commands'
expect_failure 's/assign rsp_valid = source == COMPLETE;/assign rsp_valid = source == COMPLETE \&\& !link_fault;/' \
    'fault dropped a completed response'
expect_failure 's/incoming.status == DEVICE \&\& incoming.addr\[24:12\] == 0/1\x27b0/' \
    'accepted impossible broadcast status'
echo 'PASS all three defects detected'
