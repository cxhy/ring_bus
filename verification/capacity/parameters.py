"""Exercise the production top with exact-width packed dev() overrides."""
import os
from pathlib import Path
import subprocess

ROOT = Path(__file__).resolve().parents[2]
KIB = 1 << 10
MIB = 1 << 20


def check(window, devices, error=None, *, nodes=63):
    command = [os.environ.get("VERILATOR", "verilator"), "--lint-only", "-Werror-USERFATAL",
               "--top-module", "axi4_ring_dma", "-f", "rtl/axi4/axi4_ring_dma.f",
               f"-GNODES={nodes}", f"-GWINDOW_BYTES=64'd{window}"]
    if devices:
        packed = "".join(f"{node:016x}{size:016x}" for node, size in devices)
        command.append(f"-GDEVICES={4 * len(packed)}'h{packed}")
    result = subprocess.run(command, cwd=ROOT, capture_output=True, text=True, timeout=30)
    if error is None:
        passed = result.returncode == 0
    else:
        passed = result.returncode != 0 and any(
            line.startswith("%Error-USERFATAL:") and error in line
            for line in result.stderr.splitlines())
    if not passed:
        raise SystemExit(f"{command} expected {error or 'success'}\n{result.stdout}{result.stderr}")


def main():
    for window in range(20, 34):
        for capacity in range(14, 28):
            error = "needs paging" if window == 20 and capacity > 14 else None
            check(1 << window, [(62, 1 << capacity)], error)
    check(2 * MIB, [(i, 128 * MIB) for i in range(3, 63)])
    check(8 * MIB, [], "Specify DEVICES")
    check(8 * MIB, [(4, MIB)], "must be below NODES", nodes=4)
    for window in [0, MIB // 2, 3 * MIB, 1 << 34]:
        check(window, [(3, MIB)], "must be a power of two")
    for size in [0, 8 * KIB, 132 * KIB, 3 * MIB, 256 * MIB]:
        check(8 * MIB, [(3, size)], f"capacity={size} bytes")
    for ids in [[0], [2], [63], [67], [3, 3], [7, 4]]:
        check(8 * MIB, [(i, MIB) for i in ids], "use unique increasing IDs")
    check(8 * MIB, [(i, MIB) for i in range(3, 64)], "1 to 60 dev() entries")
    print("PASS 14 window widths x 14 node sizes, full topology and illegal configurations")


if __name__ == "__main__":
    main()
