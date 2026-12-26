"""Build a two-copy miter using the baseline's reachable-state predicates."""
from pathlib import Path
import re
import subprocess
import sys
import tempfile

BASE = sys.argv[3] if len(sys.argv) > 3 else "pre-csr"
print(f"Reference RTL: {BASE}", file=sys.stderr)
out = Path(sys.argv[1])
root = Path(sys.argv[2])
listing = Path("rtl/axi4/axi4_ring_dma.f")
files = (root / listing).read_text().splitlines()
if BASE in ("pre-csr", "pre-min4", "pre-j"):
    with tempfile.TemporaryDirectory() as tmp:
        src = Path(tmp) / "reference"
        subprocess.run(["bash", "verification/reference/restore.sh", BASE, src],
                       check=True, stdout=sys.stderr)
        ref = {f: (src / f).read_text() for f in (src / listing).read_text().splitlines()}
elif re.fullmatch("[0-9a-f]{40}", BASE):
    previous = subprocess.check_output(["git", "show", f"{BASE}:{listing}"], text=True)
    ref = {f: subprocess.check_output(["git", "show", f"{BASE}:{f}"], text=True)
           for f in previous.splitlines()}
else:
    raise ValueError("Expected pre-csr, pre-min4, pre-j or a full Git commit hash")
modules = re.compile(r"\b(" + "|".join(Path(f).stem for f in ref) + r")\b")
for f in files:
    (out / Path(f).name).write_bytes((root / f).read_bytes())
for f in ref:
    (out / ("ref_" + Path(f).name)).write_text(modules.sub(r"ref_\1", ref[f]))

# Keep the invariant and enum encodings on the reference copy alone.
wrapper = subprocess.check_output([sys.executable, "-B", "verification/axi_formal/fsm.py"], text=True)


def default_ports(source):
    return source.split(") (", 1)[1].split(");", 1)[0].replace("[AXI_BITS-1:0]", "[32:0]")


ports = default_ports(ref["rtl/axi4/axi4_ring_dma.sv"])
if ports != default_ports((root / "rtl/axi4/axi4_ring_dma.sv").read_text()):
    raise ValueError("AXI4 top ports changed")
header = "`timescale 1ns/1ps\nmodule fsm #(parameter int ID_WIDTH=4) (\n"
header += "".join(line + "\n" for line in ports.splitlines() if "input " in line)
outputs = re.findall(r"^    output logic (?:\[.*?\] )?(.*)$", ports, re.M)
names = [n.strip() for row in outputs for n in row.rstrip(",").split(",")]
if len(set(names)) != 42:
    raise ValueError("Expected exactly 42 AXI4 / ring / IRQ output ports")
pins = ", ".join(f".{n}()" for n in names)
print(header + """    output logic same, related, guards, retained
);
    wire invariant;
""")
for mod, inst in (("ref_axi4_ring_dma", "dut"), ("axi4_ring_dma", "candidate")):
    print(f"    {mod} #(.NODES(5), .ID_WIDTH(ID_WIDTH)) {inst} ({pins}, .*);")
for line in wrapper.splitlines():
    if "localparam logic" in line:
        print(line)
for inc in ["fsm.svh", "branches.svh"]:
    text = (Path(__file__).resolve().parents[1] / inc).read_text()
    print(text.split("    assign witness_in")[0].split("    assign legal_last")[0])

groups = {
    "slave": """wstate w_left w_mask w_buffered w_last w_strb w_failed s_axi_bid
                lite_awaddr lite_wdata lite_awvalid lite_wvalid rstate r_left r_mask
                s_axi_rid s_axi_rresp s_axi_rdata lite_araddr""",
    "core.cpu": """cmd_valid rsp_ready have_aw have_w have_ar full_strobe awaddr araddr
                   wdata write_turn s_axi_bvalid s_axi_bresp s_axi_rvalid s_axi_rresp s_axi_rdata""",
    "core.reader": """owner_out m0_axi_araddr m0_axi_arlen m0_axi_arvalid m0_axi_rready
                      beat_index earlier_error""",
    "core.writer": "active m1_axi_awvalid m1_axi_wvalid beat_index",
}
channels = ["core.dma_in", "core.dma_out"]
for ch in channels:
    groups[ch] = """cfg_ddr cfg_node cfg_word cfg_length desc_base desc_count irq_enable
                    state list_mode desc_index ddr reserved target ring_word remaining progress
                    block_words block_data done pending error_code"""
storage = []
for node in ["core.cpu.cpu_node", *(ch + ".dma_node" for ch in channels)]:
    groups[node] = """link_fault return_age source rsp_rdata rsp_status broadcast outstanding
                      rx rx_index rx_len head tail queued executor wait_count mem_quarantined
                      exec_index reply_status tx tx_index ring_out time_ticks prefer_reply"""
    # OUT cannot send a write or enter RETURN_IN. Its unused write_words can be X.
    if node != "core.dma_out.dma_node":
        storage.append(f"{node}.write_words")
    if node != "core.cpu.cpu_node":
        storage.append(f"{node}.read_words[0]")
    for i in range(4):
        storage.append(f"{node}.requests[{i}]")
        if node != "core.cpu.cpu_node":
            storage.append(f"{node}.payload[{i}][0]")


def equal(fields):
    return " &&\n        ".join(f"(dut.{f} == candidate.{f})" for f in fields)


print("    assign same = " + equal(names) + ";")
print("    assign retained = " + equal(storage) + ";")
print("    assign related = retained && " +
      equal(f"{inst}.{field}" for inst, fields in groups.items() for field in fields.split()) + ";")
print("endmodule")
