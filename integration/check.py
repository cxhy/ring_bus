"""Check ring_bus integration constraints before elaboration."""
import argparse
import graphlib
import json
import re
import tempfile
from pathlib import Path


def unique_keys(pairs):
    result = {}
    for key, value in pairs:
        if key in result:
            raise ValueError(f"duplicate key {key!r}")
        result[key] = value
    return result


def fields(obj, expected, name):
    if not isinstance(obj, dict) or obj.keys() != expected:
        raise ValueError(f"{name} requires exactly {sorted(expected)}")


def integer(value, low, high, name):
    if type(value) is not int or not low <= value <= high:
        raise ValueError(f"{name} requires integer {low}..{high}")
    return value


def check_waits(devices, waits):
    required = {"fabric.cpu", "fabric.m0", "fabric.m1", "ddr.r", "ddr.b",
                "clear.cpu", "clear.m0", "clear.m1"}
    graph = {
        "cpu": ["fabric.cpu"],
        "m0": ["fabric.m0", "ddr.r", "release"],
        "m1": ["fabric.m1", "ddr.b", "release"],
        "release": ["clear.cpu", "clear.m0", "clear.m1"],
    }
    for node in devices:
        required.update([f"ack.{node}", f"clear.device.{node}"])
        graph["release"].append(f"clear.device.{node}")
        graph["cpu"].append(f"csr.{node}")
        graph[f"csr.{node}"] = [f"queue.{node}"]
        graph[f"queue.{node}"] = [f"ack.{node}", "release"]

    if not isinstance(waits, dict):
        raise ValueError("waits_for requires an object")
    if missing := required - waits.keys():
        raise ValueError(f"missing waits_for entries {sorted(missing)}")
    for name, dependencies in waits.items():
        if name not in required and not re.fullmatch(r"soc\.[A-Za-z0-9_.-]+", name):
            raise ValueError(f"unexpected waits_for entry {name}")
        if not isinstance(dependencies, list) or not all(isinstance(d, str) for d in dependencies):
            raise ValueError(f"{name} requires a list of event names")
    graph.update(waits)
    for name, dependencies in graph.items():
        if unknown := set(dependencies) - graph.keys():
            raise ValueError(f"{name} waits for undefined events {sorted(unknown)}")
    try:
        graphlib.TopologicalSorter(graph).prepare()
    except graphlib.CycleError as exc:
        cycle = " -> ".join(reversed(exc.args[1]))
        raise ValueError(f"wait cycle: {cycle}") from exc


def address(value, name):
    if not isinstance(value, str) or not re.fullmatch(r"0[xX][0-9a-fA-F]{1,16}", value):
        raise ValueError(f"{name} requires a 64-bit hex string")
    return int(value, 16)


def check_routes(config, cpu_addr_bits=33):
    bits = integer(config["cpu_addr_bits"], cpu_addr_bits, cpu_addr_bits, "cpu_addr_bits")
    base = address(config["cpu_base"], "cpu_base")
    end = base + (1 << bits) - 1
    if base % 4096 or end >= 1 << 64:
        raise ValueError("CPU aperture must be 4 KiB aligned and fit in 64 bits")
    params = {"CPU_BASE": base}
    for port in ("m0", "m1"):
        window = config[port]
        if not isinstance(window, list) or len(window) != 2:
            raise ValueError(f"{port} requires [first, last]")
        first, last = (address(value, port) for value in window)
        if first > last or first % 4 or last % 4 != 3:
            raise ValueError(f"{port} requires an inclusive range of whole words")
        if first <= end and base <= last:
            raise ValueError(f"{port} overlaps CPU aperture")
        params[f"{port.upper()}_FIRST"] = first
        params[f"{port.upper()}_LAST"] = last
    return params


def check(config, *, cpu_addr_bits=33):
    fields(config, {"NODES", "ID_WIDTH", "devices", "waits_for",
                    "cpu_addr_bits", "cpu_base", "m0", "m1"}, "config")
    nodes = integer(config["NODES"], 4, 63, "NODES")
    integer(config["ID_WIDTH"], 1, 16, "ID_WIDTH")
    if not isinstance(config["devices"], list) or not config["devices"]:
        raise ValueError("devices requires at least one business node")
    devices = []
    for device in config["devices"]:
        fields(device, {"id", "DEV_TIMEOUT_CYCLES"}, "device")
        node = integer(device["id"], 3, nodes - 1, "device id")
        integer(device["DEV_TIMEOUT_CYCLES"], 0, 2**31 - 1, "DEV_TIMEOUT_CYCLES")
        if devices and node <= devices[-1]:
            raise ValueError("device IDs must increase strictly in ring order")
        devices.append(node)
    check_waits(devices, config["waits_for"])
    return check_routes(config, integer(cpu_addr_bits, 20, 33, "instance address width"))


def write_include(path, config, params, c_header):
    constants = {key: config[key] for key in ("NODES", "ID_WIDTH")}
    for i, device in enumerate(config["devices"]):
        constants[f"NODE_{i}"] = device["id"]
        constants[f"TIMEOUT_{i}"] = device["DEV_TIMEOUT_CYCLES"]
    if c_header:
        targets = sum(1 << device["id"] for device in config["devices"])
        lines = ["#ifndef RB_SOC_H", "#define RB_SOC_H", "#include <stdint.h>"]
        lines.extend(f"#define RB_SOC_{key} {v}" for key, v in constants.items())
        lines.extend(f"#define RB_SOC_{key} UINT64_C(0x{v:016x})"
                     for key, v in dict(params, TARGETS=targets).items())
        lines.append("#endif")
    else:
        lines = [f"localparam int CONFIG_{key} = {v};" for key, v in constants.items()]
        lines.extend(f"localparam logic [63:0] {key} = 64'h{v:016x};" for key, v in params.items())
    with tempfile.TemporaryDirectory(dir=path.parent) as work:
        output = Path(work, "config.svh")
        output.write_text("\n".join(lines) + "\n", encoding="ascii")
        output.replace(path)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("config", type=Path)
    outputs = parser.add_mutually_exclusive_group()
    outputs.add_argument("--c", type=Path, metavar="FILE", help="write checked C constants")
    outputs.add_argument("--sv", type=Path, metavar="FILE", help="write checked SystemVerilog parameters")
    args = parser.parse_args()
    try:
        config = json.loads(args.config.read_text(encoding="utf-8"), object_pairs_hook=unique_keys)
        params = check(config)
        dest = args.sv or args.c
        if dest:
            if dest.resolve() == args.config.resolve():
                raise ValueError("output would overwrite the input manifest")
            write_include(dest, config, params, bool(args.c))
    except (OSError, ValueError) as exc:
        parser.error(str(exc))
    print(f"PASS {args.config} NODES={config['NODES']} ID_WIDTH={config['ID_WIDTH']}")


if __name__ == "__main__":
    main()
