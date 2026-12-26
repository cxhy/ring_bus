"""Collect Verilator line and branch points for the unmodified AXI4 test sequence."""
import json
import os
from pathlib import Path
import re
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
TB = ROOT / "verification/axi4"
LIST = "rtl/axi4/axi4_ring_dma.f"
SEEDS = (301, 302, 303)


def summarize(path):
    inputs = set((ROOT / LIST).read_text().splitlines())
    points = {metric: [0, 0] for metric in ("line", "branch")}
    files = {}
    with path.open() as data:
        if next(data).strip() != "# SystemC::Coverage-3":
            raise ValueError("Unexpected Verilator coverage format")
        for line in data:
            entry = re.fullmatch(r"C '(.*)' (\d+)\n?", line)
            if not entry:
                raise ValueError(f"Bad coverage entry: {line[:70]}")
            fields = dict(pair.split("\x02", 1) for pair in entry[1].split("\x01") if pair)
            name, kind = fields["f"], fields["t"]
            if name == "verification/axi4/axi4_tb.sv":
                continue
            if name not in inputs or kind not in points:
                raise ValueError(f"Review coverage inputs: {name} {kind}")
            by_file = files.setdefault(name, {k: [0, 0] for k in points})
            for counts in (by_file[kind], points[kind]):
                counts[0] += int(int(entry[2]) > 0)
                counts[1] += 1
    if not all(n for _, n in points.values()):
        raise ValueError("Missing RTL instrumentation")
    return {"hit_total": points, "by_file": files}


def main():
    v = os.getenv("VERILATOR", "verilator")
    cov = str(Path(v).with_name("verilator_coverage"))
    version = subprocess.check_output([v, "--version"], text=True).strip()
    if not version.startswith("Verilator 5.052 "):
        raise SystemExit(f"Use Verilator 5.052 for this snapshot, found {version}")
    with tempfile.TemporaryDirectory() as tmp:
        out = Path(tmp).resolve()
        cpp = out / "regression.cpp"
        code = (TB / cpp.name).read_text()
        anchor = '    std::cout << "PASS axi4 '
        if code.count(anchor) != 1:
            raise ValueError("Review the test completion point")
        write = '    Verilated::threadContextp()->coveragep()->write("coverage.dat");\n'
        cpp.write_text('#include "verilated_cov.h"\n' + code.replace(anchor, write + anchor))
        obj = out / "obj"
        build = [v, "--cc", "--exe", "--build", "-j", "4", "--assert", "-DRING_ASSERT",
                 "--coverage-line", "--top-module", "axi4_tb", "--Mdir", obj, "-GID_WIDTH=4",
                 "-CFLAGS", f"-std=c++17 -DAXI_ID_WIDTH=4 -I{TB} -I{ROOT / 'sw'}",
                 "-f", LIST, "verification/axi4/axi4_tb.sv", cpp]
        subprocess.run(build, cwd=ROOT, check=True)
        traces = []
        for seed in SEEDS:
            result = subprocess.check_output([obj / "Vaxi4_tb", str(seed)], cwd=out, text=True)
            print(result, end="")
            if not re.search(fr"^PASS axi4 ID_WIDTH=4 seed={seed} ", result, re.M):
                raise ValueError(f"No PASS for seed {seed}")
            traces.append((out / "coverage.dat").rename(out / f"{seed}.dat"))
        merged = out / "merge.dat"
        subprocess.run([cov, "--write", merged, *traces], cwd=out, check=True)
        print(json.dumps({"version": version, "seeds": SEEDS, **summarize(merged)}, sort_keys=True))


if __name__ == "__main__":
    main()
