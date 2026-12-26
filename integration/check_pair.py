"""Check two unpacked, unmodified kits against an independently supplied manifest."""
import argparse
import hashlib
import json
from pathlib import Path
import re


def verify(root, expected, revision):
    files = {}
    for path in root.rglob("*"):
        if path.is_symlink():
            raise ValueError(f"unexpected symlink: {path}")
        if not path.is_dir():
            files[path.relative_to(root).as_posix()] = path
    if files.keys() != expected.keys():
        raise ValueError(f"{root}: file set differs: {sorted(files.keys() ^ expected.keys())}")
    if (root / "REVISION").read_bytes() != (revision + "\n").encode():
        raise ValueError(f"{root}: expected revision {revision}")
    for name, path in files.items():
        if hashlib.sha256(path.read_bytes()).hexdigest() != expected[name]:
            raise ValueError(f"{path}: digest differs from pair manifest")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("manifest", type=Path)
    parser.add_argument("ip", type=Path)
    parser.add_argument("dv", type=Path)
    args = parser.parse_args()
    try:
        pair = json.loads(args.manifest.read_text())
        revision = pair["revision"]
        if not re.fullmatch(r"[a-f0-9]{40}(?:[a-f0-9]{24})?", revision):
            raise ValueError("expected full Git revision")
        for kit in ("ip", "dv"):
            if not isinstance(pair[kit], dict) or not {"REVISION", "SHA256SUMS"} <= pair[kit].keys():
                raise ValueError(f"incomplete {kit} manifest")
        verify(args.ip, pair["ip"], revision)
        verify(args.dv, pair["dv"], revision)
        listing = "rtl/axi4/axi4_ring_dma.f"
        for name in [listing, *(args.ip / listing).read_text().splitlines(), "ral/ring_dma.ralf"]:
            if pair["ip"][name] != pair["dv"][name]:
                raise ValueError(f"mismatched shared file: {name}")
    except (ValueError, TypeError, KeyError, OSError) as error:
        parser.error(str(error))
    print(f"PASS IP and DV {revision}")


if __name__ == "__main__":
    main()
