"""Check the generated combinational expressions, including invalid inputs."""
from pathlib import Path
import subprocess
import sys

root = Path(sys.argv[1]).resolve()
units = []
variants = ['base', 'min4', 'parallel', 'range', 'low33', 'start']
pins = """input [63:0] desc_base, ddr, input [31:0] desc_count, remaining,
    input [24:0] ring_word, input [5:0] target, input reserved"""
wrapper = [f"module compare({pins}, output same, output witness);"]
for name in variants:
    rtl = (root/name/'rtl/axi_dma/axi_ring_channel.sv').read_text()
    start = rtl.index('    assign list_end')
    stop = rtl.index('    assign cmd_len',start)
    decl = rtl[rtl.index('    logic [31:0] block_bytes;') : rtl.index('    logic [2:0] cmd_len;')]
    units.append(f"""module v_{name}({pins}, output bad_list, bad_task, output logic [3:0] planned_words);
    localparam int NODES=5;
    logic [64:0] list_end, ddr_end;
    logic [30:0] ring_end;
{decl}{rtl[start:stop]}endmodule
""")
    wrapper.append(f"""    wire [3:0] p_{name};
    wire t_{name}, l_{name};
    v_{name} inst_{name}(.planned_words(p_{name}),.bad_task(t_{name}),.bad_list(l_{name}),.*);""")
wrapper.append("""    assign same = p_base==p_min4 && p_base==p_parallel &&
                  t_range==t_low33 && l_range==l_low33;
    assign witness = !t_start && t_range && !l_start && l_range;
endmodule""")
(root/'predicates.sv').write_text('\n'.join(units+wrapper))
cmd = """read_slang -j 1 --top compare predicates.sv;
prep -top compare -flatten; opt -full; check -assert;
sat -prove same 1 -verify;
sat -set witness 1 -set ddr 64'h00000001fffffffc -set remaining 8 -set desc_base 64'h00000001fffffff0 -set desc_count 2 -show-inputs -show witness"""
with (root/'predicates.log').open('w') as f:
    subprocess.run(['uv','run','--no-project','--python','3.13','--with','yowasp-yosys==0.72.0.0.post1310',
                    'yowasp-yosys','-Q','-T','-p',cmd],cwd=root,stdout=f,stderr=subprocess.STDOUT,check=True)
log = (root/'predicates.log').read_text()
for result in ['SAT proof finished - no model found: SUCCESS!', 'SAT solving finished - model found:']:
    if log.count(result) != 1:
        raise RuntimeError(result)
    print(result)
