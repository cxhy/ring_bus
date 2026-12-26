import csv
import gzip
import sys
import xml.etree.ElementTree as ET
from pathlib import Path

SCOPES = {
    "slave": "dut.slave",
    "cpu": "dut.core.cpu",
    "in": "dut.core.dma_in",
    "out": "dut.core.dma_out",
    "n0": "dut.core.cpu.cpu_node",
    "n1": "dut.core.dma_in.dma_node",
    "n2": "dut.core.dma_out.dma_node",
}
BASE_SHAPES = {
    "dut": "3843171943",
    "slave": "377660347",
    "cpu": "4185952644",
    "reader": "1425242287",
    "writer": "3872143888",
    "cpu_node": "1693762956",
    "dma_node": "1693762956",
    "dma_in": "1602921023",
    "dma_out": "1602921023",
}

BRIDGE_SHAPES = dict(BASE_SHAPES, cpu_node="1523909287", dma_node="1523909287",
                     dma_in="3351464924", dma_out="3351464924")
MIN4_SHAPES = dict(BRIDGE_SHAPES, dma_in="1846057062", dma_out="1846057062")
J_SHAPES = dict(BRIDGE_SHAPES, dma_in="4238698760", dma_out="4238698760")
BRIDGE_SPECS = {"8": ("8", "3276181290"), "11": ("11", "4217669620"), "12": ("12", "1103868717")}
MIN4_SPECS = {"8": ("10", "3276181290"), "11": ("13", "4217669620"), "12": ("14", "1103868717")}
J_SPECS = {"8": ("12", "3013079597"), "11": ("16", "4217669620"), "12": ("17", "1103868717")}
J_FSM_BITS = {"10": "8", "11": "9", "12": "10", "16": "14", "17": "15",
              "19": "17", "20": "18", "21": "19"}


def conditions():
    result = {}
    with Path(__file__).with_suffix(".tsv").open() as f:
        for row in csv.DictReader(f, delimiter="\t"):
            for key in row["scope"].split(","):
                scope = SCOPES[key]
                for vector in row["spec.vector"].split(","):
                    if (scope, vector) in result:
                        raise ValueError(f"Duplicate {scope} {vector}")
                    result[scope, vector] = row["necessary_condition"].replace("x.", scope + ".")
    if len(result) != 119:
        raise ValueError("Expected 119 branch vectors")
    return result


def uncovered(path):
    root = path.resolve() / "snps/coverage/db"

    def read(name):
        with gzip.open(root / name) as src:
            return ET.parse(src)

    shape = read("shape/branch.verilog.shape.xml")
    if shape.find("ucapi_version").get("patch_str") != "W-2024.09-SP1":
        raise ValueError("Unverified VDB format")
    definitions = {}
    for definition in shape.iter("branch_def"):
        specs = list(definition.iter("branch_spec"))
        definitions[definition.get("chksum")] = [
            spec.get("id") + "." + vector.get("id")
            for spec in reversed(specs)
            for vector in spec.iter("branch_vector")
        ]

    for shapes, count, specs in (
        (J_SHAPES, 674, J_SPECS),
        (MIN4_SHAPES, 656, MIN4_SPECS),
        (BRIDGE_SHAPES, 648, BRIDGE_SPECS),
        (BASE_SHAPES, 639, {}),
    ):
        if set(shapes.values()) <= definitions.keys():
            break
    else:
        raise ValueError("Review changed VDB module shapes")
    if specs:
        checksums = {spec.get("id"): spec.get("chksum")
                     for block in shape.iter("branch_def") if block.get("chksum") == shapes["dma_in"]
                     for spec in block.iter("branch_spec")}
        for old, (new, digest) in specs.items():
            if checksums.get(new) != digest:
                raise ValueError(f"Changed DMA branch expression {old}")
    merged = {}
    tests = sorted((root / "testdata").glob("seed_*"))
    if not tests:
        raise ValueError("No seed results")
    for test in tests:
        current = {}
        for item in read(test / "branch.verilog.data.xml").iter("instance_data"):
            name = item.get("name").removeprefix("rb_top.fixture.")
            if name != "dut" and not name.startswith("dut."):
                continue
            leaf = name.split(".")[-1]
            digest = shapes[leaf]
            if item.get("chksum", digest) != digest:
                raise ValueError(f"Review changed branch definition for {name}")
            ids = definitions[digest]
            bits = item.get("value")
            if len(ids) != len(bits) or set(bits) - {"0", "1"}:
                raise ValueError(f"Invalid branch data for {name}")
            for vector, bit in zip(ids, reversed(bits)):
                if (name, vector) in current:
                    raise ValueError(f"Duplicate VDB entry for {name} {vector}")
                current[name, vector] = bit == "1"
        if len(current) != count or (merged and current.keys() != merged.keys()):
            raise ValueError(f"Unexpected DUT shape for {test.name}")
        for key, hit in current.items():
            merged[key] = hit or merged.get(key, False)
    return count, {key for key, hit in merged.items() if not hit}


if __name__ == "__main__":
    expected = set(conditions())
    total, missing = uncovered(Path(sys.argv[1]))
    if total in (656, 674):
        specs = J_SPECS if total == 674 else MIN4_SPECS
        for scope, vector in list(expected):
            if scope in (SCOPES["in"], SCOPES["out"]):
                spec, bit = vector.split(".")
                expected.remove((scope, vector))
                if total == 674 and spec == "8":
                    bit = J_FSM_BITS[bit]
                expected.add((scope, specs[spec][0] + "." + bit))
    if total == 639:
        expected = {(scope, v) for scope, v in expected if not v.startswith("13.")}
    if expected != missing:
        raise SystemExit(f"Review uncovered {missing - expected} and newly covered {expected - missing}")
    print(f"PASS {total-len(missing)}/{total} hit, all {len(missing)} missing vectors matched")
