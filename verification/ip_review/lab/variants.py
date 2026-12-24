"""Build isolated RTL experiments from the audited eight-file design."""
from pathlib import Path
import argparse
import shutil
import subprocess

ROOT = Path(__file__).resolve().parents[3]
VARIANTS = "base cap1 cap4 min4 parallel start range low33 last bitmap watch".split()


def change(p, old, new):
    text = p.read_text()
    if text.count(old) != 1:
        raise ValueError(f"Anchor changed in {p}: {old}")
    p.write_text(text.replace(old, new))


def build(variant, out):
    out.parent.mkdir(parents=True, exist_ok=True)
    subprocess.run(["bash", ROOT / "verification/reference/restore.sh", "pre-min4", out], check=True)
    for name in ["verification/axi_formal/resource/measure.sh", "verification/axi4/axi4_tb.sv"]:
        (out / name).parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(ROOT / name, out / name)
    rtl = out / "rtl"
    channel = rtl / "axi_dma/axi_ring_channel.sv"
    top = rtl / "axi4/axi4_ring_dma.sv"
    core = rtl / "axi_dma/axi_ring_dma.sv"
    tb = out / "verification/axi4/axi4_tb.sv"
    if variant.startswith("cap"):
        n = int(variant[3:])
        change(channel, "32'd32 ? 4'd8", f"32'd{4*n} ? 4'd{n}")
    if variant in ("min4", "parallel"):
        text = channel.read_text()
        block = text[text.index("    assign ddr_room"):text.index("    assign cmd_len")]
        original = block[:block.index("    always_comb")]
        change(channel, "    logic [10:0] ddr_room;\n    logic [12:0] ring_room;",
               "    logic [3:0] ddr_limit, ring_limit, by_length, by_page;")
        change(channel, "`ifdef RING_ASSERT", """`ifdef RING_ASSERT
    logic [10:0] ddr_room;
    logic [12:0] ring_room;
""" + original)
        compact = """    assign by_length = |remaining[31:5] ? 4'd8 : {1'b0, remaining[4:2]};
    assign ddr_room = &ddr[11:5] ? 4'd8 - {1'b0, ddr[4:2]} : 4'd8;
    assign ring_room = &ring_word[11:3] ? 4'd8 - {1'b0, ring_word[2:0]} : 4'd8;
    assign by_page = ddr_room < ring_room ? ddr_room : ring_room;
"""
        if variant == "min4":
            compact += "    assign planned_words = by_length < by_page ? by_length : by_page;\n"
        else:
            compact += """    assign planned_words = by_length <= ddr_room && by_length <= ring_room
                            ? by_length : by_page;
"""
        change(channel, block, compact.replace("ddr_room", "ddr_limit").replace("ring_room", "ring_limit"))
    if variant in ("start", "range", "low33"):
        for trigger, address, end in [("bad_list", "desc_base", "list_end"),
                                      ("bad_task", "ddr", "ddr_end")]:
            check = f"{address}[63:32] != 32'd1 || "
            if variant == "range":
                check += f"{end} > 65'h2_0000_0000 || "
            elif variant == "low33":
                check += f"(!{end}[32] && |{end}[31:0]) || "
            change(channel, f"assign {trigger} = ", f"assign {trigger} = {check}")
    if variant == "last":
        change(rtl / "axi_dma/axi_ring_reader.sv", "earlier_error || m0_axi_rresp != 0;",
               """earlier_error || m0_axi_rresp != 0 ||
                         (m0_axi_rlast != (beat_index == m0_axi_arlen[2:0]));""")
    if variant in ("bitmap", "watch"):
        for path in [tb, top, core]:
            change(path, "output logic link_fault,", "output logic [2:0] fault_map,\n    output logic link_fault,")
        change(tb, "    input  logic clk, rst_n,", "    input  logic clk, rst_n, inject,")
        change(tb, "assign ring_in = target_tx;", "assign ring_in = target_tx ^ {48'b0, inject};")
        change(core, "assign link_fault = |faults;", "assign link_fault = |faults;\n    assign fault_map = faults;")
    if variant == "watch":
        for path in [tb, top]:
            change(path, "output logic link_fault,", "output logic [4:0] stalled,\n    output logic link_fault,")
        change(top, "endmodule", """    wire [4:0] waiting = {m1_axi_bready && !m1_axi_bvalid,
                          m1_axi_wvalid && !m1_axi_wready,
                          m1_axi_awvalid && !m1_axi_awready,
                          m0_axi_rready && !m0_axi_rvalid,
                          m0_axi_arvalid && !m0_axi_arready};
    for (genvar i = 0; i < 5; i++) begin : diagnostic
        logic [5:0] age;
        always_ff @(posedge clk) begin
            if (!rst_n) begin
                age <= '0;
                stalled[i] <= 1'b0;
            end else if (!waiting[i]) age <= '0;
            else if (&age) stalled[i] <= 1'b1;
            else age <= age + 6'd1;
        end
    end
endmodule""")


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("directory", type=Path)
    ap.add_argument("variants", nargs="*", default=VARIANTS)
    args = ap.parse_args()
    for name in args.variants:
        if name not in VARIANTS:
            ap.error(name)
        build(name, args.directory / name)
