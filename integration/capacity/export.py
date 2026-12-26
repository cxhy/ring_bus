# /// script
# requires-python = ">=3.11"
# dependencies = ["pyslang==12.3.0"]
# ///
"""Export one elaborated axi4_ring_dma instance with explicit DEVICES."""
import argparse
from dataclasses import dataclass
from hashlib import sha256
import json
from pathlib import Path
import sys
import tempfile

import pyslang as sl

ROOT = Path(__file__).resolve().parents[2]
sys.dont_write_bytecode = True
sys.path.insert(0, str(ROOT))
from integration import check as soc
from tools import gen_dma_ralf as dma


@dataclass(frozen=True)
class Node:
    id: int
    size: int
    slot: int

    @property
    def base(self):
        return self.id * self.slot

    @property
    def dynamic(self):
        return self.slot // 2 if self.size > self.slot else 0

    @property
    def pages(self):
        return self.size // self.dynamic if self.dynamic else 1

    @property
    def selector(self):
        return (self.pages - 1).bit_length()

    def row(self):
        return dict(id=self.id, capacity=self.size, base=self.base, slot_end=self.base + self.slot - 1,
                    local_last=self.size - 1, word_bits=(self.size // 4 - 1).bit_length(),
                    fixed=self.dynamic or self.size, dynamic=self.dynamic,
                    pages=self.pages, page_bits=self.selector,
                    page_reg=self.id * 4 if self.dynamic else None)


@dataclass(frozen=True)
class Map:
    total: int
    node_limit: int
    id_width: int
    nodes: tuple[Node, ...]

    @property
    def slot(self):
        return self.total // 64

    @property
    def width(self):
        return (self.total - 1).bit_length()

    def row(self):
        return dict(window_bytes=self.total, axi_bits=self.width, slot_bytes=self.slot,
                    dma_in=self.slot, dma_out=self.slot * 2, nodes=[n.row() for n in self.nodes])


def read_map(body):
    def number(name):
        symbol = body.find(name)
        if symbol is None or symbol.value.hasUnknown() or not isinstance(symbol.value.value, sl.SVInt):
            raise ValueError(f"{name} must be a known integral constant")
        return int(symbol.value.value)

    limit = soc.integer(number("NODES"), 4, 63, "NODES")
    id_width = soc.integer(number("ID_WIDTH"), 1, 16, "ID_WIDTH")
    total = number("WINDOW_BYTES")
    if not (1 << 20) <= total <= (1 << 33) or total & (total - 1):
        raise ValueError("WINDOW_BYTES must be a power of two in [1 MiB, 8 GiB]")
    count, packed = number("DEVICE_COUNT"), number("DEVICES")
    if not 1 <= count <= 60 or body.find("DEVICES").value.bitstreamWidth() != 128 * count:
        raise ValueError("export requires explicit DEVICES with 1..60 dev() entries")
    mask = (1 << 64) - 1
    nodes = []
    for i in reversed(range(count)):
        entry = packed >> (128 * i)
        node = Node((entry >> 64) & mask, entry & mask, total // 64)
        if not 3 <= node.id < limit or (nodes and node.id <= nodes[-1].id):
            raise ValueError(f"node {node.id}: require increasing IDs in [3, NODES)")
        if not (1 << 14) <= node.size <= (1 << 27) or node.size & (node.size - 1):
            raise ValueError(f"node {node.id}: require a power of two in [16 KiB, 128 MiB]")
        if node.dynamic and node.dynamic < 16384:
            raise ValueError(f"node {node.id}: paging needs at least a 2 MiB window")
        nodes.append(node)
    m = Map(total, limit, id_width, tuple(nodes))
    expected = dict(AXI_BITS=m.width, SHIFT=m.width - 7,
                    CAP_BYTES=sum(n.size << (28 * n.id) for n in nodes),
                    SEL_BITS=sum(n.selector << (4 * n.id) for n in nodes))
    for name, value in expected.items():
        if number(name) != value:
            raise ValueError(f"{body.hierarchicalPath}.{name} disagrees with the capacity map")
    return m


def elaborate(instance, sources):
    top = instance.split(".", 1)[0]
    if not top or (top == "axi4_ring_dma" and sources):
        raise ValueError("specify a full instance path, e.g. board.u_ring")
    manager = sl.SourceManager()
    options = sl.ast.CompilationOptions()
    options.topModules = {top}
    compilation = sl.ast.Compilation(sl.Bag([options]))
    filelist = ROOT / "rtl/axi4/axi4_ring_dma.f"
    files = [ROOT / name for name in filelist.read_text().splitlines()]
    for path in [*files, *sources]:
        compilation.addSyntaxTree(sl.syntax.SyntaxTree.fromFile(str(path), manager))
    root = compilation.getRoot()
    overflow = {sl.Diags.VectorLiteralOverflow, sl.Diags.ConstantConversion, sl.Diags.WidthTruncate,
                sl.Diags.SignedIntegerOverflow, sl.Diags.ShiftCountOverflow, sl.Diags.PortWidthTruncate,
                sl.Diags.PortWidthExpand}
    failures = [d for d in compilation.getAllDiagnostics() if d.isError() or d.code in overflow]
    if failures:
        raise ValueError(sl.DiagnosticEngine.reportAll(manager, failures))
    target = root.lookupName(instance)
    if (not isinstance(target, sl.ast.InstanceSymbol) or target.definition.name != "axi4_ring_dma"
            or target.hierarchicalPath != instance
            or manager.getFullPath(target.definition.location.buffer).resolve() != ROOT / "rtl/axi4/axi4_ring_dma.sv"):
        raise ValueError(f"{instance!r} is not an elaborated axi4_ring_dma instance")
    inputs = [dict(file=filelist.name, sha256=sha256(filelist.read_bytes()).hexdigest())]
    for buf in manager.getAllBuffers():
        file = manager.getFullPath(buf)
        if file.is_absolute():
            content = manager.getSourceText(buf).removesuffix("\x00").encode()
            inputs.append(dict(file=file.name, sha256=sha256(content).hexdigest()))
    return read_map(target.body), inputs


def check_platform(m, platform):
    params = soc.check(platform, cpu_addr_bits=m.width)
    for key, expected in (("NODES", m.node_limit), ("ID_WIDTH", m.id_width)):
        if platform[key] != expected:
            raise ValueError(f"platform {key} disagrees with instance value {expected}")
    if [d["id"] for d in platform["devices"]] != [n.id for n in m.nodes]:
        raise ValueError("platform devices disagree with DEVICES")
    return dict(cpu_first=params["CPU_BASE"], cpu_last=params["CPU_BASE"] + m.total - 1)


def header(m):
    entries = [f"    [{n.id}] = {n.size}u," for n in m.nodes]
    return """#ifndef RB_CAPACITY_H
#define RB_CAPACITY_H
#include <stdbool.h>
#include <stdint.h>
#include "ring_dma.h"
""" + f"""#define RB_WINDOW_BYTES UINT64_C({m.total})
static const uint32_t rb_capacity[64] = {{
""" + "\n".join(entries) + """
};

static inline bool rb_capacity_prepare(struct rb_dma_desc *desc, unsigned nodes,
    unsigned id, uint32_t word, uint64_t ddr, uint32_t bytes)
{
    return desc && id < 64 && (uint64_t)word * 4 + bytes <= rb_capacity[id] &&
           rb_dma_prepare(desc, nodes, id, word, ddr, bytes);
}

/* Relative MMIO byte offsets. page == 0 means no selector write. */
struct rb_location { uint64_t offset; uint32_t selector_offset, page; };
static inline bool rb_locate(unsigned id, uint64_t offset, struct rb_location *loc)
{
    if (!loc || id >= 64 || offset >= rb_capacity[id] || (offset & 3)) return false;
    uint64_t half = RB_SLOT_BYTES / 2;
    struct rb_location r = {id * RB_SLOT_BYTES + offset, 0, 0};
    if (rb_capacity[id] > RB_SLOT_BYTES && offset >= half) {
        r.page = (uint32_t)(offset / half);
        r.selector_offset = id * 4;
        r.offset = id * RB_SLOT_BYTES + half + offset % half;
    }
    *loc = r;
    return true;
}
#endif
"""


def address_table(m):
    rows = ["id,slot_first,slot_last,capacity_bytes,word_bits,mode,fixed_first,fixed_last,"
            "window_first,window_last,pages,selector_bits,selector_offset,last_page_bytes"]
    for n in m.nodes:
        row = n.row()
        cells = [n.id, hex(n.base), hex(row["slot_end"]), n.size, row["word_bits"],
                 "window" if n.dynamic else "direct", hex(n.base), hex(n.base + row["fixed"] - 1),
                 hex(n.base + n.dynamic) if n.dynamic else "", hex(row["slot_end"]) if n.dynamic else "",
                 n.pages, n.selector, hex(row["page_reg"]) if n.dynamic else "", row["fixed"]]
        rows.append(",".join(map(str, cells)))
    return "\n".join(rows) + "\n"


def dv_config(m):
    lines = ["function automatic void apply_ring_capacity(ring_config cfg);",
             f"    cfg.nodes = {m.node_limit};",
             f"    cfg.window_bytes = 64'd{m.total};",
             "    cfg.capacity_bytes = '0;"]
    lines.extend(f"    cfg.capacity_bytes[{n.id}] = 28'd{n.size};" for n in m.nodes)
    return "\n".join([*lines, "endfunction", ""])


def artifacts(m, meta):
    driver = (ROOT / "sw/ring_dma.h").read_text()
    default = "#define RB_SLOT_BYTES UINT64_C(134217728)"
    if driver.count(default) != 1:
        raise ValueError("ring_dma.h default RB_SLOT_BYTES changed")
    configured = f"#define RB_SLOT_BYTES UINT64_C({m.slot})\n#define RB_DMA_HAS_CAPACITY 1"
    pages = [(n.id, n.selector) for n in m.nodes if n.dynamic]
    files = {
        "map.csv": address_table(m).encode(),
        "dv.json": (json.dumps(m.row(), indent=2) + "\n").encode(),
        "rb_capacity.svh": dv_config(m).encode(),
        "ring_dma.ralf": dma.ralf(dma.offsets(), m.slot, pages).encode(),
        "ring_dma.h": driver.replace(default, configured).encode(),
        "rb_capacity.h": header(m).encode(),
        "ring_dma_driver.c": (ROOT / "sw/ring_dma_driver.c").read_bytes(),
        "ring_dma_driver.h": (ROOT / "sw/ring_dma_driver.h").read_bytes(),
    }
    hashes = {name: sha256(data).hexdigest() for name, data in files.items()}
    files["manifest.json"] = (json.dumps(dict(meta, sha256=hashes), indent=2, sort_keys=True) + "\n").encode()
    return files


def export(action, instance, out, sources=(), platform=None):
    if action not in ("build", "check"):
        raise ValueError("choose build or check")
    if out.is_symlink():
        raise ValueError("refusing symlink as artifact directory")
    if action == "check" and not out.is_dir():
        raise ValueError(f"missing artifact directory: {out}")
    if action == "build" and out.exists():
        raise ValueError(f"{out} exists, use check or a new directory")

    m, inputs = elaborate(instance, sources)
    config = json.loads(platform.read_text(), object_pairs_hook=soc.unique_keys) if platform else None
    limits = check_platform(m, config) if platform else None
    meta = dict(format=4, instance=instance, inputs=inputs, NODES=m.node_limit, ID_WIDTH=m.id_width,
                platform=config, limits=limits, pyslang=sl.__version__)
    files = artifacts(m, meta)
    if action == "check":
        diff = {p.name for p in out.iterdir()} - files.keys()
        for name, data in files.items():
            path = out / name
            if path.is_symlink() or not path.is_file() or path.read_bytes() != data:
                diff.add(name)
        if diff:
            raise ValueError("missing, stale or extra outputs: " + ", ".join(sorted(diff)))
    else:
        out.parent.mkdir(parents=True, exist_ok=True)
        with tempfile.TemporaryDirectory(dir=out.parent) as tmp:
            bundle = Path(tmp) / "bundle"
            bundle.mkdir()
            for name, data in files.items():
                (bundle / name).write_bytes(data)
            bundle.rename(out)
    return m


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=["build", "check"])
    parser.add_argument("instance", help="full instance path such as board.u_ring")
    parser.add_argument("out", type=Path)
    parser.add_argument("--source", type=Path, action="append", default=[],
                        help="additional SV source in compilation order, repeat for multiple files")
    parser.add_argument("--platform", type=Path)
    args = parser.parse_args()
    try:
        result = export(args.action, args.instance, args.out, args.source, args.platform)
    except (OSError, ValueError, RuntimeError) as exc:
        parser.error(str(exc))
    print(f"{args.action} OK {args.instance} -> {args.out} AXI={result.width}")
