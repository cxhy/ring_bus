"""在临时检出的项目中测试，不修改 ring_bus 经验库。"""

import json
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest


class LibraryTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name) / "checkout"
        self.rtl = self.root / "src/rtl"
        self.rtl.mkdir(parents=True)
        self.lib = self.root / "hardware-knowledge"
        self.lib.mkdir()
        self.tool = self.lib / "knowledge.py"
        shutil.copyfile(Path(__file__).with_name("knowledge.py"), self.tool)
        self.rule = self.lib / "principles/RTL-TEST"
        self.book = self.lib / "generated/principles.json"
        self.cli("build")

    def cli(self, *args, cwd=None, fails=False):
        proc = subprocess.run([sys.executable, self.tool, *args], text=True, capture_output=True,
                              cwd=cwd or self.root)
        self.assertEqual(proc.returncode != 0, fails, (args, proc.stdout, proc.stderr))
        return proc.stderr if fails else proc.stdout

    def draft(self, kind="functional"):
        self.cli("new", "RTL-TEST", kind)
        path = self.rule / "principle.toml"
        self.assertIn('project = "ring_bus"', path.read_text())
        path.write_text(f"""project = "ring_bus"
kind = "{kind}"
level = "SHOULD"
title = "背压"
topics = ["stall", "握手"]
applies = "保持协议"
rule = "等待期间保持数据"
exceptions = "复位"
source = "INTERNAL-SOURCE rev1 §7"
evidence = []
""")
        (self.rule / "rationale.md").write_text("PRIVATE RATIONALE")

    def case(self):
        self.cli("case", "RTL-TEST", "counterexample", cwd=self.rtl)
        folder = self.rule / "cases/ring_bus/counterexample"
        (folder / "README.md").write_text("INTERNAL-CASE reproduces input 0 vs 1")
        script = folder / "run.sh"
        script.write_text('echo "reproduced"\n')
        path = self.rule / "principle.toml"
        path.write_text(path.read_text().replace("evidence = []", 'evidence = ["ring_bus/counterexample"]'))
        return script

    def approve_fixture(self):
        digest = (self.rule / "verified.sha256").read_text().strip()
        (self.rule / "approval.toml").write_text(
            f'reviewer = "TEST-REVIEWER"\nrecord = "TEST-RECORD"\nrevision = "{digest}"\n')

    decision = ("--reviewer", "TEST-REVIEWER", "--record", "TEST-DECISION", "--reason", "复核完成")
    refutation = '{"verdict":"refuted","control_passed":true,"expected":"A","observed":"B"}'

    def publish(self):
        self.draft()
        script = self.case()
        self.cli("verify", self.rule.name)
        self.approve_fixture()
        self.cli("build")
        return script

    def publish_other(self):
        first = self.rule
        self.rule = first.with_name("RTL-OTHER")
        shutil.copytree(first, self.rule)
        self.cli("verify", self.rule.name)
        self.approve_fixture()
        self.cli("build")
        other, self.rule = self.rule, first
        return other

    def challenge_case(self):
        self.cli("case", self.rule.name, "challenge", cwd=self.rtl)
        folder = self.rule / "cases/ring_bus/challenge"
        revision = (self.rule / "verified.sha256").read_text().strip()
        (folder / "README.md").write_text("PRIVATE counterexample")
        (folder / "counterexample.toml").write_text(
            f'revision = "{revision}"\nreason = "PRIVATE refutation"\nscope = "保持协议"\n')
        (folder / "run.sh").write_text(f"echo '{self.refutation}' > verdict.json\n")
        return folder

    def test_review_alert_does_not_interrupt_use(self):
        script = self.publish()
        approval = self.rule / "approval.toml"
        original = approval.read_text()
        approval.write_text(original + 'review_on = "2000-01-01"\n')
        self.assertIn("待复核", self.cli("status"))
        self.assertIn("RTL-TEST", self.cli("list", cwd=self.rtl))
        approval.write_text(original)
        script.write_text("exit 127\n")
        self.cli("verify", "RTL-TEST", fails=True)
        self.assertIn("待复核", self.cli("status"))
        self.assertIn("等待期间保持数据", self.cli("read", "stall", cwd=self.rtl))
        script.unlink()
        self.assertIn("待复核", self.cli("status"))
        self.assertIn("RTL-TEST", self.cli("list"))

    def test_local_trial_uses_the_same_version_and_exit_checks(self):
        self.publish()
        approval = self.rule / "approval.toml"
        approval.write_text(approval.read_text() + 'scope = "ring_bus-trial"\n')
        self.cli("build")
        self.assertIn("RTL-TEST 本地试用", self.cli("status"))
        self.assertIn("等待期间保持数据", self.cli("read", "RTL-TEST"))
        self.assertNotIn("ring_bus-trial", self.book.read_text())
        (self.rule / "rationale.md").write_text("changed")
        self.cli("verify", "RTL-TEST")
        self.cli("build", fails=True)
        self.assertIn("待复核", self.cli("status"))
        self.cli("retire", "RTL-TEST", *self.decision)
        self.assertEqual("", self.cli("read", "RTL-TEST"))

    def test_challenge_requires_fresh_conclusive_result_for_published_revision(self):
        self.publish()
        folder = self.challenge_case()
        meta = folder / "counterexample.toml"
        script = folder / "run.sh"
        valid = script.read_text()
        metadata = meta.read_text()
        revision = (self.rule / "verified.sha256").read_text().strip()
        for reason, body in (
            ("wrong revision", valid),
            ("no verdict", "exit 0"),
            ("tool failure", valid + "exit 1"),
            ("invalid control", valid.replace("true", "false")),
            ("no difference", valid.replace('"B"', '"A"')),
            ("inconclusive", valid.replace("refuted", "unknown")),
        ):
            with self.subTest(reason=reason):
                if reason == "wrong revision":
                    meta.write_text(metadata.replace(revision, "0" * 64))
                script.write_text(body)
                self.cli("challenge", "RTL-TEST", "ring_bus/challenge", cwd=self.rtl, fails=True)
                self.assertIn("RTL-TEST", self.cli("read", "stall"))
                meta.write_text(metadata)
        stale = folder / "verdict.json"
        stale.write_text(self.refutation)
        script.write_text("exit 0\n")
        self.cli("challenge", "RTL-TEST", "ring_bus/challenge", fails=True)
        self.assertIn("RTL-TEST", self.cli("list"))
        stale.unlink()
        script.write_text(valid)
        self.cli("challenge", "RTL-TEST", "ring_bus/challenge")
        self.assertNotIn("RTL-TEST", self.cli("list"))

    def test_suspension_and_reviewed_resume_across_directories(self):
        self.publish()
        self.challenge_case()
        snapshot = self.book.read_bytes()
        self.cli("challenge", "RTL-TEST", "ring_bus/challenge", cwd=self.rtl)
        self.assertIn("暂停", self.cli("status"))
        self.assertNotIn("RTL-TEST", json.loads(self.book.read_text()))
        self.assertTrue((self.rule / "approval.toml").is_file())
        self.assertNotIn("RTL-TEST", self.cli("list"))
        self.book.write_bytes(snapshot)
        self.assertNotIn("RTL-TEST", self.cli("read", "stall", cwd=self.rtl))
        self.cli("build")
        self.cli("resume", "RTL-TEST", fails=True)
        self.assertNotIn("RTL-TEST", self.cli("list"))
        self.cli("resume", "RTL-TEST", *self.decision)
        self.cli("challenge", "RTL-TEST", "ring_bus/challenge", fails=True)
        self.cli("check")
        result = self.cli("read", "stall", cwd=self.rtl)
        self.assertIn("等待期间保持数据", result)
        self.assertNotIn("PRIVATE", result)

    def test_decisions_trace_the_case_and_only_requeue_changed_material(self):
        self.publish()
        folder = self.challenge_case()
        ref = "ring_bus/challenge"
        self.assertIn("待评案例 " + ref, self.cli("status"))
        self.cli("challenge", self.rule.name, ref)
        self.cli("resume", self.rule.name, *self.decision)
        log = self.lib / "decisions" / self.rule.name
        pause, resume = [json.loads(p.read_text()) for p in sorted(log.glob("*.json"))]
        self.assertEqual(pause["case"], ref)
        self.assertRegex(pause["case_sha256"], r"^[0-9a-f]{64}$")
        self.assertEqual(pause["revision"], (self.rule / "verified.sha256").read_text().strip())
        self.assertEqual((pause["expected"], pause["observed"]), ("A", "B"))
        self.assertEqual((resume["reviewer"], resume["record"]), ("TEST-REVIEWER", "TEST-DECISION"))
        self.assertNotIn(ref, self.cli("status"))
        (folder / "README.md").write_text("PRIVATE revised evidence")
        self.assertIn("待评案例 " + ref, self.cli("status"))
        shutil.rmtree(folder)
        self.assertIn("待复核", self.cli("status"))
        self.assertIn(self.rule.name, self.cli("list"))

    def test_timeout_and_failed_recheck_never_authorize_a_transition(self):
        script = self.publish()
        challenge = self.challenge_case() / "run.sh"
        valid = challenge.read_text()
        challenge.write_text("exec sleep 5\n")
        args = ("challenge", self.rule.name, "ring_bus/challenge")
        self.assertIn("待复核", self.cli(*args, "--timeout", "1", fails=True))
        self.assertIn(self.rule.name, self.cli("list"))
        challenge.write_text(valid)
        self.cli(*args)
        original = script.read_text()
        script.write_text("exit 1\n")
        self.cli("resume", self.rule.name, *self.decision, fails=True)
        self.assertIn("暂停", self.cli("status"))
        self.assertNotIn(self.rule.name, self.cli("list"))
        script.write_text(original)
        self.cli("retire", self.rule.name, *self.decision)
        self.cli("resume", self.rule.name, *self.decision, fails=True)
        self.cli("build")
        self.assertIn("已归档", self.cli("status"))
        self.assertNotIn(self.rule.name, self.cli("read", "stall"))

    def test_counterexample_bound_to_actual_published_revision(self):
        self.publish()
        (self.rule / "rationale.md").write_text("reviewed evidence, not published yet")
        self.cli("verify", self.rule.name)
        self.approve_fixture()
        self.challenge_case()
        self.cli("challenge", self.rule.name, "ring_bus/challenge", fails=True)
        self.assertIn(self.rule.name, self.cli("list"))
        self.cli("build")
        self.cli("challenge", self.rule.name, "ring_bus/challenge")
        self.assertNotIn(self.rule.name, self.cli("list"))

    def test_retirement_is_independent_of_other_broken_entries(self):
        script = self.publish()
        self.cli("retire", "RTL-TEST", fails=True)
        self.assertIn("RTL-TEST", self.cli("list"))
        other = self.publish_other()
        snapshot = self.book.read_bytes()
        other_script = other / script.relative_to(self.rule)
        other_script.write_text("exit 1\n")
        self.cli("verify", other.name, fails=True)
        self.cli("retire", self.rule.name, *self.decision)
        self.cli("build", fails=True)
        self.book.write_bytes(snapshot)
        self.assertNotIn(self.rule.name, self.cli("list", cwd=self.rtl))
        self.assertIn(other.name, self.cli("read", "stall"))
        self.assertIn("已归档", self.cli("status"))
        self.assertTrue((self.rule / "approval.toml").is_file())
        self.assertTrue(script.is_file())
        shutil.copyfile(script, other_script)
        self.cli("verify", other.name)
        self.cli("build")
        self.assertNotIn(self.rule.name, self.cli("list"))

    def test_only_a_published_rule_can_replace_another(self):
        self.publish()
        args = ("retire", "RTL-TEST", *self.decision, "--replacement")
        self.cli(*args, "RTL-TEST", fails=True)
        self.cli(*args, "RTL-OTHER", fails=True)
        other = self.publish_other()
        self.cli(*args, other.name)
        self.assertIn("已替代", self.cli("status"))
        self.assertNotIn(self.rule.name, self.cli("read", "stall"))
        self.assertIn(other.name, self.cli("list", cwd=self.rtl))

    def test_local_contribution_and_small_read_view(self):
        self.draft()
        self.assertIn("RTL-TEST", self.cli("status", cwd=self.rtl))
        script = self.case()
        self.cli("new", "RTL-TEST", "ppa", cwd=self.rtl, fails=True)
        self.cli("case", "RTL-TEST", "counterexample", cwd=self.rtl, fails=True)
        self.assertIn("reproduced", self.cli("verify", "RTL-TEST"))
        self.cli("build")
        self.assertNotIn("RTL-TEST", self.cli("list"))
        self.approve_fixture()
        self.cli("check", fails=True)
        self.cli("build")
        self.cli("check")
        self.assertIn("等待期间保持数据", self.cli("read", "STALL", cwd=self.rtl))
        self.assertIn("复位", self.cli("read", "RTL-TEST"))
        self.assertNotIn("RTL-TEST", self.cli("read", "unknown"))
        snapshot = self.book.read_bytes()
        self.cli("case", "RTL-TEST", "alternative")
        self.assertIn("ring_bus/alternative", self.cli("status", cwd=self.rtl))
        for value in ("PRIVATE", "INTERNAL", "TEST-REVIEWER", "TEST-RECORD", "ring_bus"):
            self.assertNotIn(value, snapshot.decode())
        self.cli("build")
        self.assertEqual(snapshot, self.book.read_bytes())
        script.write_text("exit 7\n")
        self.cli("verify", "RTL-TEST", fails=True)
        self.cli("build", fails=True)
        self.assertEqual(snapshot, self.book.read_bytes())

    def test_function_requires_reproducer(self):
        self.draft()
        self.cli("verify", "RTL-TEST", fails=True)
        self.assertFalse((self.rule / "verified.sha256").exists())

    def test_no_approval_reuse_after_rename_or_evidence_change(self):
        self.draft()
        script = self.case()
        self.cli("verify", "RTL-TEST")
        self.approve_fixture()
        self.cli("build")
        script.write_text("echo changed\n")
        self.cli("build", fails=True)
        script.write_text('echo "reproduced"\n')
        self.cli("check")
        self.rule.rename(self.rule.with_name("RTL-OTHER"))
        self.cli("build", fails=True)

    def test_ppa_rejects_missing_and_failing_evidence(self):
        self.draft("ppa")
        self.cli("verify", "RTL-TEST", fails=True)
        script = self.case()
        script.write_text("exit 1\n")
        self.cli("verify", "RTL-TEST", fails=True)
        self.assertFalse((self.rule / "verified.sha256").exists())
        script.unlink()
        self.cli("verify", "RTL-TEST", fails=True)

    def test_source_and_approval_bound_to_content(self):
        self.draft("practice")
        path = self.rule / "principle.toml"
        content = path.read_text()
        path.write_text(content.replace("INTERNAL-SOURCE rev1 §7", ""))
        self.cli("verify", "RTL-TEST", fails=True)
        path.write_text(content)
        self.cli("verify", "RTL-TEST")
        self.approve_fixture()
        self.cli("build")
        path.write_text(content.replace("SHOULD", "MUST"))
        self.cli("verify", "RTL-TEST")
        self.cli("build", fails=True)
        self.assertIn("SHOULD", self.cli("read", "握手"))
        self.assertNotIn("MUST", self.cli("read", "握手"))
        (self.rule / "approval.toml").unlink()
        self.cli("build", fails=True)
        self.assertIn("待复核", self.cli("status"))
        self.assertIn("SHOULD", self.cli("read", "握手"))
        self.cli("retire", "RTL-TEST", *self.decision)
        self.cli("build")
        self.assertEqual(json.loads(self.book.read_text()), {})

    def test_no_implicit_source_lookup_or_path_escape(self):
        self.cli("new", "../outside", "functional", fails=True)
        self.draft()
        self.cli("case", "RTL-TEST", "../bad", fails=True)
        script = self.case()
        script.unlink()
        script.symlink_to("/bin/false")
        self.cli("verify", "RTL-TEST", fails=True)
        shutil.rmtree(self.lib / "principles")
        self.cli("list")
        self.cli("read", "握手")

    def test_origin_is_stable_in_root_and_subdirectories(self):
        for cwd in (self.root, self.rtl):
            with self.subTest(cwd=cwd):
                key = f"RTL-{cwd.name}"
                folder = self.rule.with_name(key)
                self.cli("new", key, "practice", cwd=cwd)
                self.assertIn('project = "ring_bus"', (folder / "principle.toml").read_text())
                self.cli("case", key, "example", cwd=cwd)
                self.assertTrue((folder / "cases/ring_bus/example/README.md").is_file())

    def test_outside_working_directory_cannot_change_the_library(self):
        self.draft()
        sibling = self.root.with_name("checkout-other")
        sibling.mkdir()
        for cwd in (self.root.parent, sibling):
            with self.subTest(cwd=cwd):
                self.cli("new", "RTL-EXTERNAL", "practice", cwd=cwd, fails=True)
                self.cli("case", self.rule.name, "external", cwd=cwd, fails=True)
                self.cli("build", cwd=cwd, fails=True)
        self.assertFalse(self.rule.with_name("RTL-EXTERNAL").exists())
        self.assertFalse((self.rule / "cases").exists())

    def test_external_directory_cannot_supply_or_receive_the_book(self):
        external = self.root.parent / "generated"
        self.book.parent.rename(external)
        self.book.parent.symlink_to(external)
        for command in ("list", "build", "check"):
            self.cli(command, fails=True)
        self.assertEqual((external / self.book.name).read_text(), "{}\n")

    def test_empty_and_missing_publications_do_not_fall_back_to_another_library(self):
        self.publish()
        external = self.root.parent / "hardware-knowledge/generated"
        shutil.copytree(self.book.parent, external)
        self.book.write_text("{}\n")
        self.assertEqual(self.cli("read", "stall", cwd=self.rtl), "")
        self.assertEqual(self.cli("list"), "")
        self.book.unlink()
        self.cli("read", "stall", cwd=self.rtl, fails=True)
        self.cli("list", fails=True)


if __name__ == "__main__":
    unittest.main()
