"""Build the standalone consumer kit from one committed source revision."""
import argparse
import gzip
import hashlib
import io
from pathlib import Path
import posixpath
import re
import subprocess
import tarfile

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
rtl/axi4/axi4_ring_dma.sv
""".split()
PUBLIC = """
integration/README.md integration/check.py integration/example.json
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


def content():
    revision = git("rev-parse", "HEAD").decode().strip()
    names = [LIST, *FILES, *PUBLIC]
    git("diff", "--quiet", revision, "--", *names, "integration/package.py")
    files = {name: git("show", f"{revision}:{name}") for name in names}
    if files[LIST].decode().splitlines() != FILES:
        raise ValueError("review changed RTL file list before publishing")
    files["REVISION"] = (revision + "\n").encode()
    files["README.md"] = "接入说明见 [integration/README.md](integration/README.md)。在包根目录运行 bash integration/verify.sh。\n".encode()
    for path, data in files.items():
        if b"/home/" in data or b"/Users/" in data:
            raise ValueError(f"machine-specific path in {path}")
        if path.endswith(".md"):
            # Keep labels for project-only references outside the delivery set.
            def link(m):
                target = m[2].split("#", 1)[0]
                local = posixpath.normpath(posixpath.join(posixpath.dirname(path), target))
                return m[0] if target.startswith("https://") or local in files else m[1]
            files[path] = re.sub(r"\[([^\]]+)\]\(([^)]+)\)", link, data.decode()).encode()
    files["SHA256SUMS"] = "".join(f"{hashlib.sha256(files[p]).hexdigest()}  {p}\n"
                                  for p in sorted(files)).encode()
    return files


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("out", type=Path)
    args = parser.parse_args()
    files = content()
    args.out.mkdir(parents=True, exist_ok=True)
    name = "ring_bus-" + files["REVISION"].decode()[:12]
    archive = args.out / (name + ".tar.gz")
    with archive.open("wb") as raw, gzip.GzipFile(filename="", fileobj=raw, mode="wb", mtime=0) as zipped:
        with tarfile.open(fileobj=zipped, mode="w") as tar:
            for path, data in sorted(files.items()):
                item = tarfile.TarInfo(f"{name}/{path}")
                item.size = len(data)
                item.mode = 0o755 if path.endswith(".sh") else 0o644
                tar.addfile(item, io.BytesIO(data))
    digest = hashlib.sha256(archive.read_bytes()).hexdigest()
    (args.out / (archive.name + ".sha256")).write_text(f"{digest}  {archive.name}\n")
    print(archive)


if __name__ == "__main__":
    main()
