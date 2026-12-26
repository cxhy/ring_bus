"""Check the Chinese user manual. Run Bash examples only in a trusted tree."""
import argparse
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
from textwrap import dedent

sys.dont_write_bytecode = True
import gen_dma_ralf as dma

ROOT = Path(__file__).resolve().parents[1]
GUIDE = ROOT / "docs/user"
CASES = ("start", "integrate", "node", "driver", "page", "dma", "export")


def registers(update):
    offsets = dma.offsets()
    if dma.ralf(offsets) != (ROOT / "ral/ring_dma.ralf").read_text():
        raise ValueError("default RALF differs from RTL/C register definitions")
    rows = ["| 相对字节 | 寄存器 | 字段 [位] 与访问 |", "|---|---|---|"]
    for name, offset in offsets:
        fields = []
        pos = 0
        for field in dma.FIELDS[name]:
            bits = str(pos) if field.bits == 1 else f"{pos + field.bits - 1}:{pos}"
            fields.append(f"{field.name} [{bits}] {field.access.upper()}")
            pos += field.bits
        rows.append(f"| 0x{offset:02x} | {name} | {', '.join(fields)} |")
    path = GUIDE / "registers.md"
    text = path.read_text()
    before, table = text.split("<!-- generated -->\n")
    actual, after = table.split("<!-- end -->")
    expected = "\n".join(rows) + "\n"
    if actual != expected:
        if not update:
            raise ValueError("register table drift in registers.md (review, then use --update)")
        path.write_text(before + "<!-- generated -->\n" + expected + "<!-- end -->" + after)


def links(path, text):
    for ref in re.findall(r"\[[^\]]+\]\(([^)]+)\)", text):
        name, _, fragment = ref.partition("#")
        target = (path.parent / name).resolve() if name else path
        if not target.is_relative_to(ROOT) or not target.is_file():
            raise ValueError(f"{path.name}: missing local file {ref}")
        if fragment:
            titles = re.findall(r"^#+ (.+)$", target.read_text(), re.M)
            if fragment not in [title.lower().replace(" ", "-") for title in titles]:
                raise ValueError(f"{path.name}: missing anchor {ref}")


def examples():
    board = (ROOT / "integration/capacity/board.sv").read_text()
    instance = dedent(board[board.index("    import"):board.index("endmodule")])
    if f"```systemverilog\n{instance}```" not in (GUIDE / "capacity.md").read_text():
        raise ValueError("capacity.md differs from board.sv")
    home = (ROOT / "README.md").read_text().split("\n## 开发文档", 1)[0]
    links(ROOT / "README.md", home)
    index = (GUIDE / "README.md").read_text()
    cases = {}
    for path in sorted(GUIDE.glob("*.md")):
        if path.name != "README.md" and f"]({path.name})" not in index:
            raise ValueError(f"not in manual index: {path.name}")
        text = path.read_text()
        links(path, text)
        for section in text.split("\n## "):
            match = re.search(r"<!-- check: (\w+) -->\n```bash\n(.*?)\n```", section, re.S)
            if not match:
                continue
            key, command = match.groups()
            if key in cases:
                raise ValueError(f"duplicate example: {key}")
            expected = re.findall(r"(?:^|`)(PASS [^`\n]+)", section, re.M)
            if len(expected) != (4 if key == "dma" else 1):
                raise ValueError(f"{path.name}: check the expected PASS output for {key}")
            if key == "start" and (command not in home or expected[0] not in home):
                raise ValueError("README.md differs from start.md")
            cases[key] = command, expected
    if set(cases) != set(CASES):
        raise ValueError(f"missing or unknown examples: {set(CASES) ^ set(cases)}")
    return cases


def compile_programming_examples():
    def snippets(page):
        return re.findall(r"```c\n(.*?)\n```", (GUIDE / page).read_text(), re.S)

    config, direct = snippets("software.md")
    listing, = snippets("dma.md")
    source = f"""
#include "ring_dma_driver.h"
extern const struct rb_dma_ops ops;
extern int in_bus;
{config}
enum rb_dma_result single(void) {{
    {direct}
    return rc;
}}
enum rb_dma_result submit(uint8_t *table) {{
    {listing}
    return rc;
}}
"""
    subprocess.run(["gcc", "-std=c11", "-Wall", "-Wextra", "-Werror", "-pedantic",
                    "-Isw", "-fsyntax-only", "-x", "c", "-"],
                   input=source, text=True, cwd=ROOT, check=True)
    print("PASS C11 driver and descriptor snippets")


def run(key, command, expected):
    print(f"Running {key}", flush=True)
    with tempfile.TemporaryDirectory() as work:
        result = subprocess.run(["bash", "-euo", "pipefail", "-c", command],
                                cwd=ROOT, env=dict(os.environ, TMPDIR=work),
                                stdout=subprocess.PIPE, text=True, check=False)
    print(result.stdout, end="")
    result.check_returncode()
    if key == "dma":
        recovery = (GUIDE / "recovery.md").read_text()
        trace = re.search(r"```text\n(IN status=.*?)\n```", recovery, re.S)
        if not trace or trace[1] + "\n" not in result.stdout:
            raise ValueError("recovery.md differs from the DMA status snapshots")
    for line in expected:
        if not any(s == line or (key == "page" and s.startswith(line + " cycles="))
                   for s in result.stdout.splitlines()):
            raise ValueError(f"{key}: missing output {line!r}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--update", action="store_true", help="rewrite the generated table in registers.md")
    parser.add_argument("--run", action="store_true", help="execute the six offline Bash examples")
    parser.add_argument("--export", action="store_true", help="execute the uv and GCC example")
    args = parser.parse_args()
    try:
        registers(args.update)
        cases = examples()
        print("PASS manual links, board parameters, DMA offsets, fields and RALF")
        if args.run:
            compile_programming_examples()
            for key in CASES:
                if key != "export":
                    run(key, *cases[key])
        if args.export:
            run("export", *cases["export"])
    except (ValueError, OSError, subprocess.CalledProcessError) as exc:
        parser.error(str(exc))


if __name__ == "__main__":
    main()
