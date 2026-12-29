#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
mapfile -t rtl < rtl/axi4/axi4_ring_dma.f
root=$PWD
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cd "$work"

compile() {
    timeout -k 5s 90s vcs -full64 -sverilog -top capacity_test \
        "${rtl[@]/#/$root/}" capacity_test.sv >build.log 2>&1
}

cat > capacity_test.sv <<'SV'
module capacity_test;
    import capacity::*;
    axi4_ring_dma #(.WINDOW_BYTES(size(8, MiB)), .DEVICES(dev(3, 4, MiB))) dut ();
    initial begin
        if (size(8, GiB) !== 64'd8589934592 || size(9, GiB) !== 0 ||
            size(64'hx, MiB) !== 0 || size(64'hz, MiB) !== 0 ||
            size(1, unit_t'('x)) !== 0 || size(1, unit_t'('z)) !== 0)
            $fatal(1, "capacity size mismatch");
        $display("PASS capacity size and valid bridge");
        $finish;
    end
endmodule
SV
compile || { cat build.log; exit 1; }
timeout 15s ./simv | tee run.log
grep -qx 'PASS capacity size and valid bridge' run.log

reject() {
    printf 'module capacity_test; axi4_ring_dma #(%s) dut (); endmodule\n' "$1" > capacity_test.sv
    if compile || ! grep -Fq 'Error-[FEST]' build.log || ! grep -Fq "msg: $2" build.log; then
        cat build.log
        echo "FAIL expected $2 for $1" >&2
        exit 1
    fi
    echo "PASS rejected $1"
}

for bit in x z; do
    reject ".DEVICES(1'b$bit)" 'DEVICES must contain'
    reject ".WINDOW_BYTES(64'h0080000$bit), .DEVICES({64'd3,64'd65536})" 'WINDOW_BYTES='
    reject ".DEVICES({64'h${bit}3,64'd65536})" 'Device #1 ID='
    reject ".DEVICES({64'd3,64'h1000$bit})" 'Node 3 capacity='
done
