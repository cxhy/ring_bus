import json
import re
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
CHECK = ROOT / "integration/check.py"
EXAMPLE = ROOT / "integration/example.json"


def profile(nodes, width, *ids):
    config = json.loads(EXAMPLE.read_text())
    config.update(NODES=nodes, ID_WIDTH=width)
    config["devices"] = [{"id": node, "DEV_TIMEOUT_CYCLES": 0} for node in ids]
    waits = config["waits_for"]
    del waits["ack.4"], waits["clear.device.4"]
    for node in ids:
        waits[f"ack.{node}"] = []
        waits[f"clear.device.{node}"] = []
    return config


class PolicyTest(unittest.TestCase):
    def invoke(self, config, error=None):
        with tempfile.TemporaryDirectory() as work:
            src = Path(work, "config.json")
            src.write_text(config if isinstance(config, str) else json.dumps(config))
            result = subprocess.run([sys.executable, CHECK, src], capture_output=True, text=True)
            if error is None:
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertIn("PASS", result.stdout)
            else:
                self.assertEqual(result.returncode, 2, result.stderr)
                self.assertIn(error, result.stderr)
                self.assertNotIn("PASS", result.stdout)

    def test_supported(self):
        self.invoke(EXAMPLE.read_text())
        self.invoke(profile(4, 1, 3))
        config = profile(63, 16, 3, 31, 62)
        config["devices"][2]["DEV_TIMEOUT_CYCLES"] = 1024
        config["waits_for"].update({"ack.62": ["soc.ram"], "soc.ram": ["soc.clock"], "soc.clock": []})
        self.invoke(config)

    def test_parameters(self):
        for nodes, width in [(3, 4), (64, 4), (5, 0), (5, 17), (5, True), (5.0, 4)]:
            self.invoke(profile(nodes, width, 3), "requires integer")
        for ids in [[], [2], [5], [4, 4], [4, 3]]:
            self.invoke(profile(5, 4, *ids), "device")
        config = profile(5, 4, 4)
        for invalid in [-1, 2**31]:
            config["devices"][0]["DEV_TIMEOUT_CYCLES"] = invalid
            self.invoke(config, "DEV_TIMEOUT_CYCLES")

    def test_missing_and_ambiguous(self):
        config = profile(5, 4, 3, 4)
        for event in list(config["waits_for"]):
            del config["waits_for"][event]
            self.invoke(config, "missing waits_for")
            config["waits_for"][event] = []
        config["waits_for"]["ack.3"] = ["csr.5"]
        self.invoke(config, "undefined events")
        config["waits_for"]["queue.3"] = []
        self.invoke(config, "unexpected waits_for")
        self.invoke('{"NODES": 5, "NODES": 4}', "duplicate key")

    def test_cpu_aperture(self):
        for width in [32, 34, "33"]:
            self.invoke(dict(profile(5, 4, 4), cpu_addr_bits=width), "cpu_addr_bits")
        for base in ["0x10000000000000000", 0x800000000, "800000000", "0x-1"]:
            self.invoke(dict(profile(5, 4, 4), cpu_base=base), "64-bit hex")
        for base in ["0x800000004", "0xfffffffe00001000"]:
            self.invoke(dict(profile(5, 4, 4), cpu_base=base), "CPU aperture")
        for base in ["0x300001000", "0xfffffffe00000000"]:
            self.invoke(dict(profile(5, 4, 4), cpu_base=base))

    def test_ddr_windows(self):
        for port in ("m0", "m1"):
            for invalid in [
                ["0x4", "0x3"], ["0x1", "0x3"], ["0x4", "0x6"],
                ["0x4", "0x10000000000000003"], ["0x0"], None,
            ]:
                self.invoke({**profile(5, 4, 4), port: invalid}, port)
            for overlap in [
                ["0x7fffffffc", "0x800000003"],
                ["0x9fffffffc", "0xa00000003"],
                ["0x800000000", "0x9ffffffff"],
                ["0x0", "0xffffffffffffffff"],
            ]:
                self.invoke({**profile(5, 4, 4), port: overlap}, "overlaps CPU")
        self.invoke(dict(profile(5, 4, 4), m0=["0x0", "0x7ffffffff"],
                         m1=["0xa00000000", "0xffffffffffffffff"]))

    def test_generated_parameters(self):
        sparse = profile(63, 16, 3, 31, 62)
        sparse["devices"][1]["DEV_TIMEOUT_CYCLES"] = 7
        sparse["devices"][2]["DEV_TIMEOUT_CYCLES"] = 2**31 - 1
        sparse["cpu_base"] = "0x300001000"
        sparse["m0"] = ["0x1000", "0x1fff"]
        sparse["m1"] = ["0xfffffffffffffffc", "0xffffffffffffffff"]
        for config in (profile(4, 1, 3), json.loads(EXAMPLE.read_text()), sparse):
            with self.subTest(nodes=config["NODES"]), tempfile.TemporaryDirectory() as work:
                src = Path(work, "soc.json")
                sv = Path(work, "config.svh")
                header = Path(work, "soc.h")
                src.write_text(json.dumps(config))
                for flag, out in [("--sv", sv), ("--c", header)]:
                    cmd = [sys.executable, CHECK, src, flag, out]
                    subprocess.run(cmd, check=True, stdout=subprocess.PIPE)

                params = {"NODES": config["NODES"], "ID_WIDTH": config["ID_WIDTH"]}
                targets = 0
                for i, device in enumerate(config["devices"]):
                    params[f"NODE_{i}"] = device["id"]
                    params[f"TIMEOUT_{i}"] = device["DEV_TIMEOUT_CYCLES"]
                    targets |= 1 << device["id"]
                addresses = {"CPU_BASE": int(config["cpu_base"], 16)}
                for port in ("m0", "m1"):
                    first, last = config[port]
                    addresses[f"{port.upper()}_FIRST"] = int(first, 16)
                    addresses[f"{port.upper()}_LAST"] = int(last, 16)

                sv_text = sv.read_text()
                c_text = header.read_text()
                sv_params = re.findall(r"^localparam int CONFIG_(\w+)\s*=\s*(\d+);$", sv_text, re.M)
                c_params = re.findall(r"^#define RB_SOC_(\w+)[ \t]+(\d+)$", c_text, re.M)
                self.assertCountEqual([(k, int(v)) for k, v in sv_params], params.items(), "SV")
                self.assertCountEqual([(k, int(v, 0)) for k, v in c_params], params.items(), "C")
                sv_words = re.findall(r"^localparam logic \[63:0\] (\w+)\s*=\s*64'h(\w+);$", sv_text, re.M)
                c_words = re.findall(r"^#define RB_SOC_(\w+)[ \t]+UINT64_C\((\w+)\)$", c_text, re.M)
                self.assertCountEqual([(k, int(v, 16)) for k, v in sv_words], addresses.items(), "SV")
                self.assertCountEqual([(k, int(v, 0)) for k, v in c_words],
                                      (addresses | {"TARGETS": targets}).items(), "C")

    def test_sv_parameters(self):
        with tempfile.TemporaryDirectory() as work:
            src = Path(work, "soc.json")
            out = Path(work, "params.svh")
            config = profile(63, 16, 62)
            config["m1"] = ["0xfffffffffffffffc", "0xffffffffffffffff"]
            src.write_text(json.dumps(config))
            cmd = [sys.executable, CHECK, src, "--sv", out]
            subprocess.run(cmd, capture_output=True, check=True)
            expected = """localparam int CONFIG_NODES = 63;
localparam int CONFIG_ID_WIDTH = 16;
localparam int CONFIG_NODE_0 = 62;
localparam int CONFIG_TIMEOUT_0 = 0;
localparam logic [63:0] CPU_BASE = 64'h0000000800000000;
localparam logic [63:0] M0_FIRST = 64'h0000000100000000;
localparam logic [63:0] M0_LAST = 64'h00000002ffffffff;
localparam logic [63:0] M1_FIRST = 64'hfffffffffffffffc;
localparam logic [63:0] M1_LAST = 64'hffffffffffffffff;
"""
            self.assertEqual(out.read_text(), expected)
            result = subprocess.run([*cmd[:-1], src], capture_output=True, text=True)
            self.assertEqual(result.returncode, 2)
            self.assertIn("overwrite", result.stderr)
            self.assertEqual(json.loads(src.read_text()), config)
            src.write_text(json.dumps(dict(config, cpu_addr_bits=32)))
            result = subprocess.run(cmd, capture_output=True, text=True)
            self.assertEqual(result.returncode, 2)
            self.assertIn("cpu_addr_bits", result.stderr)
            self.assertEqual(out.read_text(), expected)
            out.unlink()
            self.assertEqual(subprocess.run(cmd, capture_output=True).returncode, 2)
            self.assertFalse(out.exists())

    def test_reverse_waits(self):
        for additions in [
            {"ack.4": ["csr.4"]},
            {"ack.4": ["soc.wake"], "soc.wake": ["queue.4"]},
            {"ack.4": ["csr.3"], "ack.3": ["csr.4"]},
            {"clear.cpu": ["cpu"]},
            {"clear.device.3": ["soc.ctrl"], "soc.ctrl": ["csr.4"]},
            {"clear.m0": ["m0"]},
            {"fabric.m0": ["m1"], "ddr.b": ["m0"]},
            {"fabric.m1": ["cpu"], "ack.3": ["m1"]},
            {"ddr.r": ["ddr.r"]},
        ]:
            config = profile(5, 4, 3, 4)
            config["devices"][1]["DEV_TIMEOUT_CYCLES"] = 4
            config["waits_for"].update(additions)
            self.invoke(config, "wait cycle")


if __name__ == "__main__":
    unittest.main()
