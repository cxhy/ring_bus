import re
from pathlib import Path

from branches import SCOPES, conditions

here = Path(__file__).parent
rows = (here / "fsm.tsv").read_text().splitlines()
if len(rows) != 57 or len(set(rows)) != len(rows):
    raise ValueError("Expected 57 distinct DUT transitions")

rtl = Path("rtl/axi4/axi4_ring_dma.sv").read_text()
ports = rtl.split(") (", 1)[1].split(");", 1)[0].splitlines()
inputs = "\n".join(line for line in ports if "input " in line)
outputs = "\n".join(
    line.rstrip(",").replace("output ", "") + ";" for line in ports if "output " in line
)
print(f"""`timescale 1ns/1ps
module fsm #(parameter int ID_WIDTH=4, localparam int AXI_BITS=33) (
{inputs}
    output logic [{len(rows) - 1}:0] hit,
    output logic invariant, witness_in, witness_out,
    output logic guards, bounds, legal_last, branch_hit, fetch_in, fetch_out
);
{outputs}
    axi4_ring_dma #(.NODES(5), .ID_WIDTH(ID_WIDTH)) dut (.*);
""")

# YoWASP 0.72 read_slang cannot resolve a hierarchical enum literal such as dut.core.dma_in.IDLE.
enums = {}
pattern = r"typedef enum logic (\[\d+:0\]) \{([^}]+)\} (\w+)_t;"
for source in ["rtl/node_biu.sv", "rtl/axi_dma/axi_ring_channel.sv", "rtl/axi4/axi4_ring_slave.sv"]:
    for width, body, key in re.findall(pattern, Path(source).read_text()):
        names = [name.strip() for name in body.split(",")]
        enums[key] = width, names
        for index, name in enumerate(names):
            if not name.isidentifier():
                raise ValueError(f"Expected implicit enum encoding in {source}: {name}")
            print(f"    localparam logic {width} {name} = {index};")

seen = set()
for i, line in enumerate(rows):
    instance, var, src, dst = line.split("\t")
    width, names = enums[var]
    if src not in names or dst not in names:
        raise ValueError(line)
    signal = instance.removeprefix("rb_top.fixture.") + "." + var
    prev = "prev_" + signal.removeprefix("dut.core.").replace(".", "_")
    if signal not in seen:
        seen.add(signal)
        print(f"    logic {width} {prev};")
        print(f"    always_ff @(posedge clk) {prev} <= {signal};")
    print(f"    assign hit[{i}] = {prev} == {src} && {signal} == {dst};")
print((here / "fsm.svh").read_text())
print((here / "branches.svh").read_text())
paths = conditions()
for direction in ("in", "out"):
    expr = paths.pop((SCOPES[direction], "11.9"))
    print(f"    assign fetch_{direction} = {expr};")
print("    assign branch_hit = " + " ||\n        ".join(f"({p})" for p in sorted(set(paths.values()))) + ";")
print("endmodule")
