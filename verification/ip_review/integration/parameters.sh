#!/usr/bin/env bash
# Guard the bridge's synthesis configuration before any RTL tool runs.
set -euo pipefail
if [[ $# == 2 && $1 =~ ^[1-9][0-9]?$ && $2 =~ ^[1-9][0-9]?$ ]] &&
   (( 4 <= $1 && $1 <= 63 && 1 <= $2 && $2 <= 16 )); then
    exit 0
fi
echo 'Expected NODES in 4..63 and ID_WIDTH in 1..16' >&2
exit 1
