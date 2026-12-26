"""Validate the reviewed top-level delivery manifest against a Yosys JSON netlist."""
import csv
import json
from pathlib import Path
import sys

manifest = Path(__file__).with_name("ports.tsv")
netlist = json.loads(Path(sys.argv[1]).read_text())['modules']['axi4_ring_dma']['ports']
width = int(sys.argv[2]) if len(sys.argv)>2 else 4
address_bits = int(sys.argv[3]) if len(sys.argv)>3 else 33
if not 1 <= width <= 16:
    raise ValueError("ID_WIDTH")
if not 20 <= address_bits <= 33:
    raise ValueError("AXI_BITS")
with manifest.open() as f:
    rows = list(csv.DictReader(f, delimiter='\t'))
names = [r['port'] for r in rows]
if len(set(names)) != len(rows) or set(names) != set(netlist):
    raise ValueError(f"port set mismatch {set(names) ^ set(netlist)}")
widths = {"ID_WIDTH": width, "AXI_BITS": address_bits}
for row in rows:
    key = row['port']
    port = netlist[key]
    expected = widths[row['bits']] if row['bits'] in widths else int(row['bits'])
    if row['direction'] != port['direction'] or len(port['bits']) != expected:
        raise ValueError(f"{key} wrong direction or width")
    valid = {'clk': 'clock', 'rst_n': 'sync_reset', 'irq': 'status', 'link_fault': 'status'}
    group = valid.get(key, key.split('_')[0])
    if row['budget'] != group:
        raise ValueError(f"{key} budget group")
for direction in ['input','output']:
    entries=[p for p in netlist.values() if p['direction']==direction]
    print(direction,len(entries),sum(len(p['bits']) for p in entries),'bits including clock if input')
print('PASS all ports classified; target delays not assessed')
