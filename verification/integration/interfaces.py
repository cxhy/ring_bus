"""Compare review-sensitive public sources with a Git baseline, without updating it."""
import argparse
import difflib
from pathlib import Path
import re
import subprocess

ROOT = Path(__file__).resolve().parents[2]
MODULES = (
    "rtl/axi4/axi4_ring_dma.sv", "rtl/node_biu.sv",
    "integration/ring_reset.sv", "integration/ring_dma_route.sv",
)
INPUTS = """
rtl/axi4/axi4_ring_dma.f ral/ring_dma.ralf sw/ring_dma.h sw/ring_dma_driver.h
rtl/axi4/capacity.sv integration/capacity/export.py tools/gen_dma_ralf.py
verification/dv/api.f verification/dv/dv.f verification/dv/ring_api.svh
verification/dv/ring_types.svh verification/dv/ring_observer.sv
verification/dv/ring_env_pkg.sv verification/dv/ring_dv_pkg.sv
verification/dv/ring_reference.svh verification/dv/ral/ring_ral_pkg.sv
integration/example.json integration/check.py integration/package.py integration/verify.sh
integration/check_pair.py verification/integration/ci.sh verification/integration/package.sh
verification/axi4/run.sh verification/dv/export.sh verification/dv/run.sh
docs/spec/ring49.md docs/spec/axi-dma.md docs/spec/axi4-bridge.md
""".split()


def surface(path, text):
    if path not in MODULES:
        return text.splitlines()
    declaration = re.search(r"^module\s+\w+.*?\)\s*;", text, re.M | re.S)
    if not declaration:
        raise ValueError(f"cannot read module declaration in {path}")
    lines = declaration.group().splitlines()
    if path == "rtl/node_biu.sv":
        wire = re.search(r"localparam logic \[2:0\] IDLE.*?endfunction", text, re.S)
        if not wire:
            raise ValueError("cannot identify ring header encoding")
        lines.extend(wire.group().splitlines())
    return lines


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("base", help="previously reviewed Git commit")
    args = parser.parse_args()
    base = subprocess.check_output(
        ["git", "rev-parse", "--verify", "--end-of-options", args.base + "^{commit}"],
        cwd=ROOT, text=True).strip()
    changed = []
    previous = set(subprocess.check_output(
        ["git", "ls-tree", "-r", "--name-only", base], cwd=ROOT, text=True).splitlines())
    for path in (*MODULES, *INPUTS):
        if path not in previous or not (ROOT / path).is_file():
            print(f"Missing from baseline or checkout: {path}")
            changed.append(path)
            continue
        old = subprocess.check_output(["git", "show", f"{base}:{path}"], cwd=ROOT, text=True)
        before = surface(path, old)
        after = surface(path, (ROOT / path).read_text())
        if before != after:
            changed.append(path)
            print("\n".join(difflib.unified_diff(before, after, f"{base}:{path}", path, lineterm="")))
    if changed:
        raise SystemExit(f"REVIEW public source changes: {', '.join(changed)}")
    print(f"PASS selected public sources match {base}")


if __name__ == "__main__":
    main()
