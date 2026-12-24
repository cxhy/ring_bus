#!/usr/bin/env bash
set -eo pipefail
cd "$(dirname "$0")/../../.."
d=$(realpath "${1:?pass the variant directory}")
set -u
export TMPDIR="$d" SEED='1 184 2026 42 65535' COVERAGE=1
for config in base timeout min4 last; do
    export TARGET_TIMEOUT=0
    variant=$config
    if [[ $config == timeout ]]; then
        variant=base
        export TARGET_TIMEOUT=1024
    fi
    bench=$d/$variant/verification/uvmf
    mkdir -p "$bench"
    cp -R verification/uvmf/. "$bench/"
    log=$d/pins-$config.log
    bash "$bench/run.sh" pins | tee "$log"
    run=$(sed -n 's/^Logs: //p' "$log")
    tail -n +4 "$run/build.txt" | sha256sum --check --quiet -
    case "$config" in
        base|timeout)
            uv run --no-project python -B verification/axi_formal/branches.py "$run/simv.vdb"
            if [[ $config == base ]]; then baseline=$run; fi
            ;;
        min4|last)
            uv run --no-project python -B verification/axi_formal/resource/compare.py "$baseline" "$run"
            ;;
    esac
done
