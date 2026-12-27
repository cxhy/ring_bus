"""Build the standalone consumer kit from one committed source revision."""
import argparse
import gzip
import hashlib
import io
import json
from pathlib import Path
import posixpath
import re
import subprocess
import tarfile
import tempfile

ROOT = Path(__file__).resolve().parents[1]
LIST = "rtl/axi4/axi4_ring_dma.f"
FILES = """
rtl/node_biu.sv
rtl/axi_dma/axi_ring_cpu.sv
rtl/axi_dma/axi_ring_reader.sv
rtl/axi_dma/axi_ring_writer.sv
rtl/axi_dma/axi_ring_channel.sv
rtl/axi_dma/axi_ring_dma.sv
rtl/axi4/axi4_ring_slave.sv
rtl/axi4/capacity.sv
rtl/axi4/axi4_ring_dma.sv
""".split()
PUBLIC = """
examples/vcs/README.md examples/vcs/Makefile examples/vcs/tb_top.sv
verification/dv/example/host.f verification/uvmf/rb_io.sv verification/uvmf/rb_bfm.svh
NOTICE LICENSE docs/verification.md docs/status/results.json integration/axi4_coverage.py
docs/status/sim.svg docs/status/line.svg docs/status/branch.svg docs/status/license.svg
README.md docs/ring-bus.svg docs/user/README.md docs/user/overview.md docs/user/start.md docs/user/concepts.md
docs/user/integrate.md docs/user/capacity.md docs/user/node.md docs/user/software.md
docs/user/dma.md docs/user/interfaces.md docs/user/registers.md docs/user/verify.md
docs/user/recovery.md docs/user/examples.md docs/user/limits.md tools/user_manual.py
examples/node/timing.sh examples/node/timing.sv examples/node/waves.py
docs/user/waves/csr.json5 docs/user/waves/csr.svg
docs/user/waves/rd.json5 docs/user/waves/rd.svg
docs/user/waves/wr.json5 docs/user/waves/wr.svg
docs/user/waves/response.json5 docs/user/waves/response.svg
examples/capacity/address.c examples/node/device.sv examples/node/tb.sv examples/node/run.sh
examples/dma/recover.cpp examples/dma/run.sh
verification/axi4/run.sh verification/axi4/example.cpp verification/axi4/regression.cpp
integration/README.md integration/check.py integration/check_pair.py integration/example.json
integration/capacity/README.md integration/capacity/board.sv integration/capacity/platform.json
integration/capacity/export.py integration/capacity/test_export.py tools/gen_dma_ralf.py verification/ral/dma_backdoor.svh
verification/axi4/axi4_tb.sv verification/axi4/bus.hpp
verification/capacity/README.md verification/capacity/parameters.py verification/capacity/run.sh
verification/capacity/negative.sh verification/capacity/regression.cpp verification/capacity/capacity_dut.svh
integration/verify.sh integration/ring_reset.sv integration/ring_dma_route.sv
docs/spec/axi4-bridge.md docs/spec/axi-dma.md docs/spec/ring49.md
ral/ring_dma.ralf sw/ring_dma.h sw/ring_dma_driver.c sw/ring_dma_driver.h sw/driver.md
verification/ip_review/lab/constraints.tcl verification/ip_review/lab/ports.tsv
verification/ip_review/lab/ports.py
verification/ip_review/integration/consumer.sv verification/ip_review/integration/host.cpp
verification/ip_review/integration/parameters.sh verification/ip_review/integration/registers.awk
verification/ip_review/integration/run.sh
verification/integration/policy/README.md verification/integration/policy/test.py
verification/integration/driver/run.sh verification/integration/driver/test.c
verification/integration/reset/README.md verification/integration/reset/reset_tb.sv
verification/integration/reset/reset_check.sv verification/integration/reset/run.sh
verification/integration/route/route.cpp verification/integration/route/run.sh
""".split()


def git(*args):
    return subprocess.check_output(["git", *args], cwd=ROOT)


def content(revision):
    names = [LIST, *FILES, *PUBLIC]
    git("diff", "--quiet", revision, "--", *names, "integration/package.py")
    files = {name: git("show", f"{revision}:{name}") for name in names}
    if files[LIST].decode().splitlines() != FILES:
        raise ValueError("review changed RTL file list before publishing")
    files["REVISION"] = (revision + "\n").encode()
    files["README.md"] = files["README.md"].split("\n## 开发文档".encode(), 1)[0]
    for path, data in files.items():
        if b"/home/" in data or b"/Users/" in data:
            raise ValueError(f"machine-specific path in {path}")
        if path.endswith(".md"):
            # Keep labels for project-only references outside the delivery set.
            def link(m):
                target = m[2].split("#", 1)[0]
                local = posixpath.normpath(posixpath.join(posixpath.dirname(path), target))
                if not target or target.startswith("https://") or local in files:
                    return m[0]
                if path == "README.md" or path.startswith("docs/user/"):
                    raise ValueError(f"missing manual link in {path}: {target}")
                return m[1]
            files[path] = re.sub(r"\[([^\]]+)\]\(([^)]+)\)", link, data.decode()).encode()
    return files


def dv_content(revision, ip):
    with tempfile.TemporaryDirectory() as tmp:
        snapshot = git("archive", revision, "rtl", "ral", "verification")
        subprocess.run(["tar", "-xf", "-"], input=snapshot, cwd=tmp, check=True)
        subprocess.run(["bash", "verification/dv/export.sh", "dv"], cwd=tmp,
                       check=True, stdout=subprocess.DEVNULL)
        root = Path(tmp) / "dv"
        dv = {p.relative_to(root).as_posix(): p.read_bytes()
              for p in root.rglob("*") if p.is_file() and p.name != "SHA256SUMS"}
    git("diff", "--quiet", revision, "--", *dv)
    for path in (LIST, *FILES, "ral/ring_dma.ralf"):
        if dv.get(path) != ip[path]:
            raise ValueError(f"missing or different DV input: {path}")
    dv["LICENSE"] = ip["LICENSE"]
    dv["NOTICE"] = ip["NOTICE"]
    dv["REVISION"] = ip["REVISION"]
    return dv


def write_archive(out, name, files):
    files = dict(files)
    hashes = {p: hashlib.sha256(data).hexdigest() for p, data in files.items()}
    files["SHA256SUMS"] = "".join(f"{hashes[p]}  {p}\n" for p in sorted(files)).encode()
    hashes["SHA256SUMS"] = hashlib.sha256(files["SHA256SUMS"]).hexdigest()
    archive = out / (name + ".tar.gz")
    with archive.open("wb") as raw, gzip.GzipFile(filename="", fileobj=raw, mode="wb", mtime=0) as zipped:
        with tarfile.open(fileobj=zipped, mode="w") as tar:
            for path, data in sorted(files.items()):
                item = tarfile.TarInfo(f"{name}/{path}")
                item.size = len(data)
                item.mode = 0o755 if path.endswith(".sh") else 0o644
                tar.addfile(item, io.BytesIO(data))
    digest = hashlib.sha256(archive.read_bytes()).hexdigest()
    (out / (archive.name + ".sha256")).write_text(f"{digest}  {archive.name}\n")
    return archive, hashes


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("out", type=Path)
    parser.add_argument("--with-dv", action="store_true", help="also build the matching DV kit and file manifest")
    args = parser.parse_args()
    revision = git("rev-parse", "HEAD").decode().strip()
    suffix = revision[:12]
    ip = content(revision)
    if args.with_dv:
        dv = dv_content(revision, ip)
    args.out.mkdir(parents=True, exist_ok=True)
    archive, ip_hashes = write_archive(args.out, "ring_bus-" + suffix, ip)
    if args.with_dv:
        _, dv_hashes = write_archive(args.out, "ring_dv-" + suffix, dv)
        pair = {"revision": revision, "ip": ip_hashes, "dv": dv_hashes}
        (args.out / f"ring_pair-{suffix}.json").write_text(json.dumps(pair, sort_keys=True, indent=2) + "\n")
    print(archive)


if __name__ == "__main__":
    main()
