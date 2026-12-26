# /// script
# requires-python = ">=3.11"
# dependencies = ["pyslang==12.3.0"]
# ///
"""Exercise exported DMA drivers, page maps, instance selection and stale bundles."""
import csv
import json
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory
import unittest

sys.dont_write_bytecode = True
from export import ROOT, export

BOARD = ROOT / "integration/capacity/board.sv"
PLATFORM = BOARD.with_name("platform.json")


class Export(unittest.TestCase):
    def setUp(self):
        tmp = TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.folder = Path(tmp.name)
        self.src = self.folder / "chip.sv"
        self.out = self.folder / "out"

    def compile_run(self, program):
        subprocess.run(["gcc", "-std=c11", "-Wall", "-Wextra", "-Werror", "-I", self.out,
                        self.out / "ring_dma_driver.c", "-x", "c", "-", "-o", "host"],
                       cwd=self.folder, input=program, text=True, check=True)
        subprocess.run(["./host"], cwd=self.folder, check=True)

    def test_board(self):
        for action in ("build", "check"):
            export(action, "board.u_ring", self.out, [BOARD], PLATFORM)
        meta = json.loads((self.out / "manifest.json").read_text())
        self.assertEqual(meta["limits"], dict(cpu_first=0x800000000, cpu_last=0x8007fffff))
        dv = json.loads((self.out / "dv.json").read_text())
        self.assertEqual((dv["axi_bits"], dv["dma_in"], dv["dma_out"]), (23, 0x20000, 0x40000))
        config = (self.out / "rb_capacity.svh").read_text()
        self.assertIn("cfg.nodes = 8;", config)
        self.assertIn("cfg.window_bytes = 64'd8388608;", config)
        self.assertIn("cfg.capacity_bytes[4] = 28'd131072;", config)
        self.assertIn("cfg.capacity_bytes[7] = 28'd4194304;", config)
        self.assertEqual(config.count("cfg.capacity_bytes["), 2)
        self.assertEqual([(n["id"], n["base"], n["capacity"], n["word_bits"], n["page_bits"],
                           n["page_reg"]) for n in dv["nodes"]],
                         [(4, 0x80000, 131072, 15, 0, None), (7, 0xe0000, 4194304, 20, 6, 28)])
        with (self.out / "map.csv").open() as f:
            direct, paged = csv.DictReader(f)
        self.assertEqual((direct["fixed_last"], direct["window_first"]), ("0x9ffff", ""))
        self.assertEqual((paged["window_first"], paged["window_last"], paged["pages"]),
                         ("0xf0000", "0xfffff", "64"))
        ral = (self.out / "ring_dma.ralf").read_text()
        for fragment in ("block dma_channel=DMA_IN @0x00020000;", "block dma_channel=DMA_OUT @0x00040000;",
                         "block aperture=MAP @0x0;", "register PAGE_7 @0x1c",
                         "field PAGE @0 { bits 6; access rw; reset 1; }"):
            self.assertIn(fragment, ral)
        self.assertEqual(ral.count("register PAGE_"), 1)
        self.compile_run(r"""
#include "ring_dma_driver.h"
#include "rb_capacity.h"
#include <assert.h>
#include <stddef.h>

static bool yes(void *bus) { return bus != NULL; }
static void unlock(void *bus) { (void)bus; }
static bool load(void *bus, uint64_t addr, uint32_t *value) {
    assert(addr == 0x40004 || addr == 0x40028);
    ++*(int *)bus;
    *value = RB_BUSY;
    return true;
}
static bool store(void *bus, uint64_t addr, uint32_t value) {
    (void)bus; (void)addr; (void)value;
    return false;
}
static bool sync_op(void *bus, enum rb_dma_sync op, uint64_t addr, uint32_t bytes) {
    (void)bus; (void)op; (void)addr; (void)bytes;
    return false;
}

int main(void) {
    struct rb_location r;
    assert(rb_locate(4, 0x1fffc, &r) && r.offset == 0x9fffc && r.page == 0);
    assert(!rb_locate(4, 0x20000, &r) && !rb_locate(5, 0, &r));
    assert(!rb_locate(7, 1, &r) && !rb_locate(7, UINT64_C(1) << 32, &r));
    assert(rb_locate(7, 0xfffc, &r) && r.offset == 0xefffc && r.page == 0);
    assert(rb_locate(7, 0x10000, &r) && r.offset == 0xf0000 && r.page == 1);
    assert(rb_locate(7, 0x3ffffc, &r) && r.offset == 0xffffc && r.page == 63);
    assert(r.selector_offset == 0x1c && !rb_locate(7, 0x400000, &r));
    assert(rb_dma_offset(RB_DMA_IN, RB_STATUS) == 0x20004);

    int reads = 0;
    struct rb_dma_ops ops = {yes, unlock, load, store, sync_op, yes};
    struct rb_dma_driver d = {.ops=&ops, .bus=&reads, .channel=RB_DMA_OUT, .nodes=8,
                              .targets=1u << 7, .m0={0, 4095}, .m1={0, 4095}};
    struct rb_dma_job job = {.mode=RB_DIRECT};
    struct rb_dma_snapshot snap;
    assert(rb_capacity_prepare(&job.direct, 8, 7, 0xfffff, 0, 4));
    assert(job.direct.target == ((7u << 25) | 0xfffff));
    assert(rb_dma_run(&d, &job, 1, &snap) == RB_OCCUPIED && reads == 2);
    assert(!rb_capacity_prepare(&job.direct, 8, 7, 0xfffff, 0, 8));
    assert(rb_dma_prepare(&job.direct, 8, 7, 0xfffff, 0, 8));
    assert(rb_dma_run(&d, &job, 1, &snap) == RB_INVALID && reads == 2);
    uint8_t table[16];
    rb_dma_encode(table, &job.direct);
    job.mode = RB_LIST;
    job.table = table;
    job.table_ddr = 256;
    job.count = 1;
    assert(rb_dma_run(&d, &job, 1, &snap) == RB_INVALID && reads == 2);
    return 0;
}
""")

    def test_instances(self):
        self.src.write_text("""`timescale 1ns/1ps
        module chip;
            import capacity::*;
            board narrow();
            if (1) begin : region
                axi4_ring_dma #(.NODES(63), .DEVICES(dev(62,128,MiB))) wide();
            end
            if (0) begin : absent
                axi4_ring_dma #(.WINDOW_BYTES(size(3,MiB))) hidden();
            end
        endmodule
        """)
        files = [BOARD, self.src]
        export("build", "chip.region.wide", self.out, files)
        self.assertEqual((self.out / "ring_dma.ralf").read_bytes(), (ROOT / "ral/ring_dma.ralf").read_bytes())
        self.compile_run("""
#include "rb_capacity.h"
#include <assert.h>
int main(void) {
    struct rb_location r;
    assert(rb_locate(62, 0x7fffffc, &r) && !r.page && r.offset == UINT64_C(0x1f7fffffc));
    assert(!rb_locate(62, 0x8000000, &r));
    return 0;
}
""")
        with self.assertRaisesRegex(ValueError, "stale"):
            export("check", "chip.narrow.u_ring", self.out, files)
        for path in ("chip.narrow", "chip.absent.hidden", "chip.not_here", "axi4_ring_dma"):
            with self.subTest(path=path), self.assertRaisesRegex(ValueError, "instance"):
                export("check", path, self.out, files)

    def test_window_and_device_sizes(self):
        for a in range(20, 34):
            for b in range(14, 28):
                with self.subTest(window_bits=a, device_bits=b):
                    self.src.write_text(f"""`timescale 1ns/1ps
                    module chip;
                        import capacity::*;
                        axi4_ring_dma #(.NODES(63), .ID_WIDTH(16), .WINDOW_BYTES(size({1 << (a-20)},MiB)),
                                        .DEVICES(dev(62,{1 << (b-10)},KiB))) u();
                    endmodule
                    """)
                    if a == 20 and b > 14:
                        with self.assertRaisesRegex(ValueError, "2 MiB"):
                            export("build", "chip.u", self.out, [self.src])
                        continue
                    out = self.folder / f"{a}-{b}"
                    export("build", "chip.u", out, [self.src])
                    row, = json.loads((out / "dv.json").read_text())["nodes"]
                    bits = b - a + 7 if b > a - 6 else 0
                    self.assertEqual((row["page_bits"], row["pages"], row["base"]),
                                     (bits, 1 << bits, 62 << (a - 6)))

    def test_all_nodes(self):
        devices = ", ".join(f"dev({i},128,MiB)" for i in range(3, 63))
        self.src.write_text(f"""`timescale 1ns/1ps
        module chip;
            import capacity::*;
            axi4_ring_dma #(.NODES(63), .WINDOW_BYTES(size(2,MiB)), .DEVICES({{{devices}}})) u();
        endmodule
        """)
        export("build", "chip.u", self.out, [self.src])
        self.assertEqual((self.out / "ring_dma.ralf").read_text().count("register PAGE_"), 60)
        self.compile_run("""
#include "rb_capacity.h"
#include <assert.h>
int main(void) {
    struct rb_location r;
    for (unsigned i = 3; i <= 62; ++i) {
        assert(rb_locate(i, 0x7fffffc, &r) && r.page == 8191 && r.selector_offset == 4 * i);
        assert(r.offset == (i + 1) * 32768 - 4);
    }
    return 0;
}
""")

    def test_reject(self):
        with self.assertRaisesRegex(ValueError, "DEVICES"):
            export("build", "axi4_ring_dma", self.out)
        for expression in ("dev(6'd68,128,KiB)", "dev(4,124,KiB)", "dev(4,'x,KiB)",
                           "dev(8,16,KiB)", "{dev(4,16,KiB),dev(4,1,MiB)}",
                           "{61{dev(3,16,KiB)}}", "{dev(4,16,KiB),1'b0}"):
            self.src.write_text(f"`timescale 1ns/1ps\nmodule chip; import capacity::*; "
                                f"axi4_ring_dma #(.NODES(8),.DEVICES({expression})) u(); endmodule")
            with self.subTest(expression=expression), self.assertRaises(ValueError):
                export("build", "chip.u", self.out, [self.src])
            self.assertFalse(self.out.exists())

    def test_shadowed_definition(self):
        self.src.write_text("""`timescale 1ns/1ps
        module chip;
            module axi4_ring_dma; endmodule
            axi4_ring_dma u();
        endmodule
        """)
        with self.assertRaisesRegex(ValueError, "axi4_ring_dma instance"):
            export("build", "chip.u", self.out, [self.src])

    def test_platform(self):
        bad = self.folder / "bad.json"
        for key, value in (("NODES", 9), ("ID_WIDTH", 5), ("cpu_addr_bits", 33),
                           ("m0", ["0x800000000", "0x800000003"]), ("devices", None)):
            config = json.loads(PLATFORM.read_text())
            if key == "devices":
                config[key][0]["id"] = 3
                for prefix in ("ack.", "clear.device."):
                    config["waits_for"][prefix + "3"] = config["waits_for"].pop(prefix + "4")
            else:
                config[key] = value
            bad.write_text(json.dumps(config))
            with self.subTest(key=key), self.assertRaisesRegex(ValueError, key):
                export("build", "board.u_ring", self.out, [BOARD], bad)
            self.assertFalse(self.out.exists())

    def test_drift(self):
        self.src.write_bytes(BOARD.read_bytes())
        export("build", "board.u_ring", self.out, [self.src])
        self.assertEqual({p.name for p in self.out.iterdir()},
                         {"dv.json", "ring_dma.ralf", "map.csv", "manifest.json", "ring_dma_driver.h",
                          "ring_dma.h", "rb_capacity.h", "rb_capacity.svh", "ring_dma_driver.c"})
        for file in sorted(self.out.iterdir()):
            data = file.read_bytes()
            file.unlink()
            with self.assertRaisesRegex(ValueError, file.name):
                export("check", "board.u_ring", self.out, [self.src])
            file.write_bytes(data + b"old")
            with self.assertRaisesRegex(ValueError, file.name):
                export("check", "board.u_ring", self.out, [self.src])
            file.write_bytes(data)
        with self.assertRaisesRegex(ValueError, "exists"):
            export("build", "board.u_ring", self.out, [self.src])
        extra = self.out / "old.h"
        extra.touch()
        with self.assertRaisesRegex(ValueError, "old.h"):
            export("check", "board.u_ring", self.out, [self.src])
        extra.unlink()
        self.src.write_text(self.src.read_text().replace("dev(4, 128", "dev(4, 256"))
        with self.assertRaisesRegex(ValueError, "ring_dma.ralf"):
            export("check", "board.u_ring", self.out, [self.src])
        fresh = self.folder / "fresh"
        export("build", "board.u_ring", fresh, [self.src])
        old, new = [json.loads((d / "dv.json").read_text())["nodes"] for d in (self.out, fresh)]
        self.assertEqual(old[1], new[1])
        self.assertEqual((old[0]["base"], old[0]["page_bits"]), (new[0]["base"], 0))
        self.assertEqual(new[0]["page_bits"], 2)
        self.assertIn("register PAGE_4 @0x10", (fresh / "ring_dma.ralf").read_text())


if __name__ == "__main__":
    unittest.main(verbosity=2)
