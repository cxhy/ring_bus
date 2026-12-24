#!/usr/bin/env bash
# Export a clean source tree without site configuration, simulator products or vendor code.
set -euo pipefail
[[ $# == 1 ]] || { echo "Usage: bash verification/dv/export.sh NEW_DIRECTORY" >&2; exit 2; }
mkdir "$1"
out=$(cd "$1" && pwd)
cd "$(dirname "$0")/../.."
mapfile -t rtl < rtl/axi4/axi4_ring_dma.f
files=(rtl/axi4/axi4_ring_dma.f "${rtl[@]}" ral/ring_dma.ralf
       verification/ral/{dma_backdoor.svh,dma_uvm.svh,deposit.cpp}
       verification/axi4/axi4_tb.sv
       verification/uvmf/{rb_io.sv,rb_bfm.svh,rb_links.svh,ring_vip_pkg.sv}
       verification/dv/{api.f,dv.f,ring_dv_pkg.sv,ring_env_pkg.sv,ring_types.svh,ring_api.svh}
       verification/dv/{ring_observer.sv,ring_reference.svh,export.sh,run.sh,README.md,API.md,OBSERVE.md,RESULTS.md}
       verification/dv/ral/{ring_ral_pkg.sv,ring_backdoor.svh,prepare.sh,RAL.md}
       verification/dv/example/{contracts.sv,host.f,test.f,host_ports.svh,scenarios.svh,soc_top.sv,soc_pkg.sv})
cp --parents "${files[@]}" "$out"
sha256sum "${files[@]}" > "$out/SHA256SUMS"
(cd "$out" && sha256sum -c --quiet SHA256SUMS)
echo "Exported ${#files[@]} files to $out"
