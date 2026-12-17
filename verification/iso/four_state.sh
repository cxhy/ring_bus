#!/usr/bin/env bash
set -eo pipefail
cd "$(dirname "$0")/../.."
root=$PWD
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cd "$work"
source /home/guodz/install_vcs/vcs_env.sh
command -v vcs
timeout -k 5s 15s vcs -ID
for top in timeout capacity boundary; do
    case $top in
        timeout) bench=timeout/timeout; count=3 ;;
        capacity) bench=iso/capacity; count=5 ;;
        boundary) bench=v1/boundary; count=2 ;;
    esac
    mkdir "$top"
    (
        cd "$top"
        timeout -k 5s 90s vcs -full64 -sverilog +define+RING_ASSERT -top "$top" \
            "$root/rtl/node_biu.sv" "$root/verification/$bench.sv" "$root/verification/iso/known.sv"
        timeout -k 5s 30s ./simv | tee run.log
        grep -Eq '^PASS (N|P)=' run.log
        test "$(grep -c '^Checking visible signals at ' run.log)" = "$count"
        ! grep -Eq '^(Error|Fatal)' run.log || exit 1
    )
done
