"""Replay stable RTL samples through the synthesized IN block planner, without delays."""
from collections import Counter
from pathlib import Path
import json
import sys

root = Path(sys.argv[1])
traces = {}
for file in sorted((root/'activity').glob('[0-9]*.txt')):
    rows = [tuple(map(int, line.split())) for line in file.read_text().splitlines()]
    traces[file.stem] = [r for i, r in enumerate(rows) if not i or rows[i-1] != r]
    print(file.stem, 'cycles', len(rows), 'samples after dropping repeats', len(traces[file.stem]))
if len(traces) != 5:
    raise ValueError("Expected five seeds")


def analyze(variant):
    top = json.loads((root/variant/'map-1/map.json').read_text())['modules']['axi4_ring_dma']
    nets = top['netnames']
    sinks = Counter()
    gates = {}
    for c in top['cells'].values():
        pins = c['connections']
        for port, bits in pins.items():
            if c['port_directions'][port] == 'input':
                sinks.update(b for b in bits if isinstance(b,int))
        if 'Y' in pins:
            gates[pins['Y'][0]] = (c['type'], {p:v[0] for p,v in pins.items() if p != 'Y'})
    named = {}
    for key, info in sorted(nets.items(),key=lambda item:len(item[0]),reverse=True):
        for bit in info['bits']:
            if not key.startswith('$'):
                named[bit] = key
    for bit, count in sinks.most_common(8):
        users = Counter()
        for c in top['cells'].values():
            for pin, bits in c['connections'].items():
                if bit in bits and c['port_directions'][pin]=='input':
                    users[(c['type'],pin)]+=1
        print(variant, 'fanout',named.get(bit,bit),count,users.most_common(2))
    get = lambda field: nets['core.dma_in.'+field]['bits']
    out = get('planned_words')
    sources = {b:(i,j) for i,f in enumerate(['remaining','ddr','ring_word']) for j,b in enumerate(get(f))}
    cone = {}
    def visit(bit):
        if bit in sources or bit in cone or bit in ('0','1'):
            return
        op, ports = gates[bit]
        for b in ports.values():
            visit(b)
        cone[bit] = op, ports
    for bit in out:
        visit(bit)
    counts=[]
    for seed, values in traces.items():
        switches=0
        prev=None
        for row in values:
            v = {b: (row[i] >> j)&1 for b,(i,j) in sources.items()}
            v.update({'0':0,'1':1})
            for bit,(op,p) in cone.items():
                a = v[p['A']]
                if op == '$_NOT_':
                    v[bit] = 1-a
                else:
                    b = v[p['B']]
                    if op == '$_MUX_': v[bit] = b if v[p['S']] else a
                    elif op == '$_AND_': v[bit] = a & b
                    elif op == '$_OR_': v[bit] = a | b
                    elif op == '$_XOR_': v[bit] = a ^ b
                    else: raise ValueError(op)
            result = sum(v[b]<<i for i,b in enumerate(out))
            if result != row[3]:
                raise ValueError((seed,variant,row,result))
            if prev is not None:
                switches += sum(v[b]!=prev[b] for b in cone)
            prev = v
        counts.append(switches)
    print(variant, 'cone gates',len(cone),'transitions',counts,'total',sum(counts))


for variant in ['base','min4','parallel']:
    analyze(variant)
