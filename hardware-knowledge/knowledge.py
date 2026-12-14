#!/usr/bin/env -S uv run --no-project --python 3.12
"""ring_bus 硬件经验库。查阅只用已发布清单和退出状态。"""

import argparse
from contextlib import contextmanager
from datetime import UTC, date, datetime
import fcntl
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile
import tomllib

ROOT = Path(__file__).resolve().parent
PROJECT = "ring_bus"
RULES = ROOT / "principles"
BOOK = ROOT / "generated/principles.json"
KINDS = ("functional", "ppa", "practice")
PUBLIC = ("title", "topics", "level", "applies", "rule", "exceptions")
DECISIONS = ROOT / "decisions"
INACTIVE = {"suspended": "已暂停", "retired": "已归档", "superseded": "已替代"}


def name(value):
    if not re.fullmatch(r"[a-zA-Z0-9][a-zA-Z0-9_-]*", value):
        raise ValueError(f"无效名称 {value!r}，请用字母、数字、连字符或下划线")
    return value


def local(path):
    if path.resolve() != path:
        raise ValueError(f"经验库条目须使用普通目录和文件 {path}")
    return path


def create(folder, kind):
    folder.mkdir(parents=True)
    (folder / "principle.toml").write_text(f'''project = "{PROJECT}"
kind = "{kind}"
title = ""
topics = []
level = ""
applies = ""
rule = ""
exceptions = ""
source = ""
evidence = []
''')
    (folder / "rationale.md").touch()
    print(folder)


def add_case(folder, slug):
    if not (folder / "principle.toml").is_file():
        raise ValueError(f"找不到原则 {folder.name}")
    case = local(folder / "cases" / PROJECT / name(slug))
    case.mkdir(parents=True)
    (case / "README.md").touch()
    print(case)
    print(f'选用这个案例时，将 "{case.relative_to(folder / "cases")}" 加入 evidence')


def required(mapping, *keys):
    if not isinstance(mapping, dict):
        raise ValueError("结果必须是字段对象")
    for key in keys:
        value = mapping.get(key)
        if not isinstance(value, str) or not value.strip():
            raise ValueError(f"缺少 {key}")


def case_path(folder, ref):
    origin, slug = ref.split("/")
    case = local(folder / "cases" / name(origin) / name(slug))
    for entry in ("README.md", "run.sh"):
        path = local(case / entry)
        if not path.is_file() or not path.read_text().strip():
            raise ValueError(f"案例 {ref} 缺少 {entry}")
    return case


def case_files(case):
    for path in sorted(case.rglob("*")):
        if path.is_symlink() or not (path.is_dir() or path.is_file()):
            raise ValueError(f"案例只接受普通文件与目录 {path}")
        if path.is_file():
            yield path


def fingerprint(files, manifest=None):
    manifest = dict(manifest or {})
    for path in files:
        with path.open("rb") as stream:
            manifest[str(path.relative_to(ROOT))] = hashlib.file_digest(stream, "sha256").hexdigest()
    return hashlib.sha256(json.dumps(manifest, sort_keys=True).encode()).hexdigest()


def load_revision(folder):
    spec = local(folder / "principle.toml")
    raw = spec.read_bytes()
    data = tomllib.loads(raw.decode())
    required(data, "project", "source", "kind", "title", "level", "applies", "rule", "exceptions")
    if data["kind"] not in KINDS or data["level"] not in ("MUST", "SHOULD", "MAY"):
        raise ValueError("检查 kind 与 level")
    topics = data.get("topics")
    if not isinstance(topics, list) or not topics or not all(isinstance(t, str) and t.strip() for t in topics):
        raise ValueError("topics 需要至少一个主题词")
    reason = local(folder / "rationale.md")
    if not reason.read_text().strip():
        raise ValueError("缺少设计依据 rationale.md")
    refs = data.get("evidence")
    if not isinstance(refs, list) or not all(isinstance(r, str) for r in refs):
        raise ValueError("evidence 应是案例路径列表")
    if data["kind"] in ("functional", "ppa") and not refs:
        raise ValueError("功能和 PPA 原则须提供最小复现案例")
    cases = [case_path(folder, ref) for ref in sorted(set(refs))]
    files = [reason]
    for case in cases:
        files.extend(case_files(case))
    # 待评案例不改变既有审核范围。
    manifest = {str(spec.relative_to(ROOT)): hashlib.sha256(raw).hexdigest()}
    return {k: data[k] for k in PUBLIC}, cases, fingerprint(files, manifest)


def replace(path, text):
    path.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=path.parent) as tmp:
        new = Path(tmp) / path.name
        new.write_text(text)
        new.replace(path)


def reproduce(folder):
    _, cases, digest = load_revision(folder)
    for case in cases:
        print(f"复现 {case.relative_to(ROOT)}", flush=True)
        with tempfile.TemporaryDirectory() as tmp:
            work = shutil.copytree(case, Path(tmp) / "case")
            subprocess.run(["bash", "run.sh"], cwd=work, check=True)
    if load_revision(folder)[2] != digest:
        raise ValueError("复现期间材料发生变化，请重新核对")
    return digest


def verify(folder):
    stamp = folder / "verified.sha256"
    stamp.unlink(missing_ok=True)
    digest = reproduce(folder)
    replace(stamp, digest + "\n")
    print(f"待人工审核的版本 {digest}")


@contextmanager
def publishing():
    # 只对清单和裁决的短写入加锁，仿真在锁外运行。
    fd = os.open(ROOT, os.O_RDONLY | os.O_DIRECTORY)
    try:
        fcntl.flock(fd, fcntl.LOCK_EX)
        yield
    finally:
        os.close(fd)


def history(key):
    return sorted(local(DECISIONS / name(key)).glob("*.json"))


def state(key):
    events = history(key)
    if not events:
        return None
    action = events[-1].stem.partition("-")[2]
    if action not in INACTIVE and action != "restored":
        raise ValueError(f"无法识别退出记录 {events[-1]}")
    return action


def reviewed_cases(events):
    """仅在原则已恢复时使用。每次暂停都对应后续的人工恢复记录。"""
    cases = {}
    for path in events:
        if path.name.endswith("-suspended.json"):
            event = json.loads(local(path).read_text())
            required(event, "case", "case_sha256")
            cases.setdefault(event["case"], set()).add(event["case_sha256"])
    return cases


def snapshot():
    return json.loads(BOOK.read_text()) if local(BOOK).exists() else {}


def encode(data):
    return json.dumps(data, ensure_ascii=False, indent=2, sort_keys=True) + "\n"


def approved(folder):
    review = tomllib.loads(local(folder / "approval.toml").read_text())
    required(review, "reviewer", "record", "revision")
    item, _, digest = load_revision(folder)
    if local(folder / "verified.sha256").read_text().strip() != digest:
        raise ValueError("当前材料未通过验证")
    if review["revision"] != digest:
        raise ValueError("批准记录与当前材料不匹配")
    return {**item, "_revision": digest}


def compile_book():
    items = {}
    keys = set(snapshot()) | {p.parent.name for p in local(RULES).glob("*/approval.toml")}
    for key in sorted(keys):
        if state(key) in INACTIVE:
            continue
        try:
            items[key] = approved(local(RULES / key))
        except (OSError, ValueError) as exc:
            raise ValueError(f"{key} 待复核，保留原清单。{exc}") from exc
    return encode(items)


def decide(key, action, detail, *, restored=None):
    """持锁调用。退出先写裁决，恢复先写已复核的清单，避免中途露出失效条目。"""
    events = history(key)
    sequence = int(events[-1].stem.partition("-")[0]) + 1 if events else 1
    path = DECISIONS / key / f"{sequence:06d}-{action}.json"
    event = {"action": action, "at": datetime.now(UTC).isoformat(), **detail}
    book = snapshot()
    if restored is not None:
        book[key] = restored
        replace(BOOK, encode(book))
        replace(path, encode(event))
    else:
        replace(path, encode(event))
        book.pop(key, None)
        replace(BOOK, encode(book))
    print(key, INACTIVE.get(action, "已恢复"), path.relative_to(ROOT))


def challenge(folder, ref, timeout):
    key = folder.name
    if state(key) in INACTIVE:
        raise ValueError("已退出日常使用，不能重复暂停")
    item = approved(folder)
    if snapshot().get(key) != item:
        raise ValueError("反例必须针对当前已发布的版本")
    case = case_path(folder, ref)
    digest = fingerprint(case_files(case))
    prior = history(key)
    if digest in reviewed_cases(prior).get(ref, ()):
        raise ValueError("该版本的相同反例已经过人工裁决，请提供新依据")
    hypothesis = tomllib.loads((case / "counterexample.toml").read_text())
    required(hypothesis, "revision", "reason", "scope")
    if hypothesis["revision"] != item["_revision"]:
        raise ValueError("反例针对的版本与生效版本不符")
    if (case / "verdict.json").exists():
        raise ValueError("不能使用预先保存的运行判定")
    with tempfile.TemporaryDirectory() as tmp:
        work = shutil.copytree(case, Path(tmp) / "case")
        subprocess.run(["bash", "run.sh"], cwd=work, check=True, timeout=timeout)
        result = json.loads(local(work / "verdict.json").read_text())
    required(result, "expected", "observed")
    if (result.get("verdict") != "refuted" or result.get("control_passed") is not True
            or result["expected"].strip() == result["observed"].strip()):
        raise ValueError("反例未能同时证明对照正常和预期不符")
    with publishing():
        if (history(key) != prior or state(key) in INACTIVE or snapshot().get(key) != item or approved(folder) != item
                or fingerprint(case_files(case)) != digest):
            raise ValueError("复现期间原则或反例发生变化")
        decide(key, "suspended", {
            "revision": item["_revision"], "case": ref, "case_sha256": digest,
            "scope": hypothesis["scope"], "reason": hypothesis["reason"],
            "expected": result["expected"], "observed": result["observed"],
            "control_passed": True,
        })


def adjudicate(folder, args):
    key = folder.name
    decision = {"reviewer": args.reviewer, "record": args.record, "reason": args.reason}
    required(decision, "reviewer", "record", "reason")
    if args.cmd == "resume":
        prior = history(key)
        if state(key) != "suspended":
            raise ValueError("仅暂停的条目可以恢复")
        item = approved(folder)
        digest = reproduce(folder)
        with publishing():
            if history(key) != prior or item["_revision"] != digest or approved(folder) != item:
                raise ValueError("复核期间裁决或版本发生变化")
            decide(key, "restored", {**decision, "revision": digest}, restored=item)
        return
    with publishing():
        book = snapshot()
        current = state(key)
        if key not in book and not current and not (folder / "principle.toml").is_file():
            raise ValueError("找不到该原则")
        if current in ("retired", "superseded"):
            raise ValueError("已有正式退出记录")
        decision["revision"] = book.get(key, {}).get("_revision")
        if current == "suspended":
            decision["revision"] = json.loads(local(history(key)[-1]).read_text())["revision"]
        if args.replacement:
            target = name(args.replacement)
            if key == target or state(target) in INACTIVE or target not in book:
                raise ValueError("替代项必须是另一条生效原则")
            decision["replacement"] = target
        decide(key, "superseded" if args.replacement else "retired", decision)


def read(terms):
    for key, item in json.loads(local(BOOK).read_text()).items():
        if state(key) in INACTIVE:
            continue
        title = f"{key} {item['title']} [{item['level']}]"
        tags = " ".join(item["topics"])
        if not terms:
            print(title, tags)
        elif any(t.casefold() in f"{key} {item['title']} {tags}".casefold() for t in terms):
            print(f"{title}\n适用　{item['applies']}\n原则　{item['rule']}\n例外　{item['exceptions']}")


def review_status(folder, published):
    review = folder / "approval.toml"
    if published is None and not review.exists():
        return "候选"
    try:
        item = approved(folder)
        if item != published:
            return "待发布" if not published else "待复核，发布版本与当前材料不同"
        decision = tomllib.loads(review.read_text())
        due = decision.get("review_on")
        if due is not None and date.fromisoformat(str(due)) <= date.today():
            return f"待复核，复核日期 {due}"
        if decision.get("scope") == "ring_bus-trial":
            return "本地试用"
        return "正式生效"
    except (OSError, ValueError) as exc:
        return f"待复核，{exc}"


def status():
    book = snapshot()
    keys = set(book) | {p.parent.name for p in local(RULES).glob("*/principle.toml")}
    keys.update(p.parent.name for p in local(DECISIONS).glob("*/*.json"))
    for key in sorted(keys):
        folder = local(RULES / name(key))
        action = state(key)
        if action in INACTIVE:
            print(key, INACTIVE[action], history(key)[-1].relative_to(ROOT))
            continue
        label = review_status(folder, book.get(key))
        try:
            data = tomllib.loads(local(folder / "principle.toml").read_text())
        except (OSError, ValueError) as exc:
            print(key, "待复核", exc)
            continue
        print(folder.name, label, data.get("title", ""))
        selected = data.get("evidence", [])
        try:
            reviewed = reviewed_cases(history(key))
        except (OSError, ValueError) as exc:
            print("  裁决记录待复核", exc)
            reviewed = {}
        for ref, versions in reviewed.items():
            try:
                if fingerprint(case_files(case_path(folder, ref))) not in versions:
                    print("  待评案例", ref)
            except (OSError, ValueError) as exc:
                print("  反例待复核", ref, exc)
        for brief in sorted((folder / "cases").glob("*/*/README.md")):
            ref = str(brief.parent.relative_to(folder / "cases"))
            if ref not in reviewed and (not isinstance(selected, list) or ref not in selected):
                print("  待评案例", ref)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    cmds = parser.add_subparsers(dest="cmd", required=True)
    cmds.add_parser("list", help="列出已发布原则")
    cmds.add_parser("read", help="按主题、标题或 ID 查询").add_argument("terms", nargs="+")
    cmds.add_parser("status", help="查看候选与批准记录")
    sub = cmds.add_parser("challenge", help="复现已审阅的反例，结论明确时自动暂停")
    sub.add_argument("id")
    sub.add_argument("case", help=f"{PROJECT}/案例")
    sub.add_argument("--timeout", type=int, default=300, help="反例运行超时秒数")
    for cmd, desc in (("resume", "复验并执行人工恢复决定"), ("retire", "按人工决定归档或替代")):
        sub = cmds.add_parser(cmd, help=desc)
        sub.add_argument("id")
        for field in ("reviewer", "record", "reason"):
            sub.add_argument("--" + field, required=True)
        if cmd == "retire":
            sub.add_argument("--replacement", help="替代原则 ID")
    for cmd, help_text in (("new", "新建候选"), ("case", "追加本项目的案例"), ("verify", "显式运行已审阅的案例")):
        sub = cmds.add_parser(cmd, help=help_text)
        sub.add_argument("id")
        if cmd == "new":
            sub.add_argument("kind", choices=KINDS)
        elif cmd == "case":
            sub.add_argument("slug")
    cmds.add_parser("build", help="从已验证和批准的版本生成查阅清单")
    cmds.add_parser("check", help="检查查阅清单与批准版本是否一致")
    args = parser.parse_args()
    if args.cmd not in ("list", "read", "status", "check") and not Path.cwd().is_relative_to(ROOT.parent):
        raise ValueError(f"请从 {PROJECT} 项目根目录或子目录运行写命令")
    if args.cmd in ("list", "read"):
        read(getattr(args, "terms", []))
    elif args.cmd == "status":
        status()
    elif args.cmd in ("build", "check"):
        with publishing():
            text = compile_book()
            if args.cmd == "build":
                replace(BOOK, text)
            elif BOOK.read_text() != text:
                raise ValueError("查阅清单与批准版本不一致")
        print(f"{BOOK.name} 共 {len(json.loads(text))} 条")
    else:
        folder = local(RULES / name(args.id))
        if args.cmd == "new":
            create(folder, args.kind)
        elif args.cmd == "case":
            add_case(folder, args.slug)
        elif args.cmd == "challenge":
            try:
                challenge(folder, args.case, args.timeout)
            except (OSError, ValueError, subprocess.SubprocessError) as exc:
                raise ValueError(f"反例待复核，{exc}") from exc
        elif args.cmd in ("resume", "retire"):
            adjudicate(folder, args)
        else:
            verify(folder)


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        raise SystemExit(str(error))
