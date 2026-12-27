"""Convert timing.sh EDGE samples on stdin to WaveDrom source files."""
import json
from pathlib import Path
import sys

names = ("cmd_valid cmd_ready rsp_valid rsp_ready rsp_rdata bmi_wr_node bmi_rd_node "
         "bmi_addr_node bmi_wr_data_node bmi_rd_data_node bmi_wr bmi_rd mem_addr "
         "mem_wr_data mem_rd_data dev_ack dev_rsp").split()
rows = []
for line in sys.stdin:
    if line.startswith("EDGE "):
        _, edge, *values = line.split()
        if int(edge) != len(rows):
            raise ValueError("Nonconsecutive samples")
        rows.append(dict(zip(names, values, strict=True)))
    if line.startswith("PASS timing "):
        break
else:
    raise ValueError("Missing PASS timing")

def draw(name, start, end, lanes):
    samples = rows[start:end + 1]
    count = end - start + 1
    if len(samples) != count:
        raise ValueError("Missing samples")
    signals = [{"name": "EDGE", "wave": "=" * count, "data": list(map(str, range(start, end + 1)))},
               {"name": "clk", "wave": "n" + "." * (count - 1)}]
    for signal, enable in lanes:
        wave, labels, previous = "", [], None
        for row in samples:
            value = row[signal]
            if enable and row[enable] != "1":
                value = "x"
            if signal == "rsp_rdata" and value != "x":
                value = str(int(value, 16))
            if value == previous:
                wave += "."
            elif enable and value != "x":
                wave += "3"
                labels.append(value)
            else:
                wave += value
            previous = value
        lane = {"name": signal, "wave": wave}
        if labels:
            lane["data"] = labels
        signals.append(lane)
    Path(name + ".json5").write_text(json.dumps({"signal": signals}, indent=2) + "\n")

draw("csr", 4, 16, [("bmi_wr_node", None), ("bmi_wr_data_node", "bmi_wr_node"),
                    ("bmi_rd_node", None), ("bmi_rd_data_node", "bmi_rd_node")])
draw("response", 11, 22, [(s, None) for s in names[:4]] + [("rsp_rdata", "rsp_valid")])
for op, start, end in [("wr", 28, 34), ("rd", 44, 49)]:
    req = "bmi_" + op
    draw(op, start, end, [(req, None), ("mem_addr", req), ("dev_ack", None),
                          ("mem_" + op + "_data", req if op == "wr" else "dev_ack"),
                          ("dev_rsp", "dev_ack")])
