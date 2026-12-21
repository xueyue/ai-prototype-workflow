"""Offline integration tests. Run with python3 -B -m unittest discover -s tests."""

import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[1]
SKILLS = {"shadcn", "ant-design", "ui-ux-pro-max", "web-design-guidelines",
          "extract-design-md", "frontend-design"}


class WorkflowTest(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name).resolve()
        self.project = self.root / "sample app"
        self.skill = self.project / ".agents/skills/ai-prototype-workflow"
        for folder in ("scripts", "playbook"):
            shutil.copytree(ROOT / folder, self.skill / folder)
        self.lock = self.skill / "playbook/lock.json"
        self.config = json.loads(self.lock.read_text())
        self.tmp = self.root / "temp"
        self.tmp.mkdir()
        self.env = dict(os.environ, TMPDIR=str(self.tmp), TEMP=str(self.tmp), TMP=str(self.tmp),
                        GIT_CONFIG_GLOBAL=os.devnull, GIT_CONFIG_NOSYSTEM="1",
                        GIT_ALLOW_PROTOCOL="file", GIT_TERMINAL_PROMPT="0")

    def run_cli(self, *args, failure=False):
        p = subprocess.run([sys.executable, str(self.skill / "scripts/workflow.py"), *args],
                           cwd=self.project, env=self.env, capture_output=True, text=True)
        if failure:
            self.assertNotEqual(p.returncode, 0)
            self.assertNotIn("Traceback", p.stderr)
            self.assertFalse(p.stdout)
            self.assertFalse(list(self.tmp.glob("ai-prototype-workflow.*")))
            return p.stderr
        self.assertEqual(p.returncode, 0, p.stderr)
        return json.loads(p.stdout)

    def fixture(self):
        repo = self.root / "upstream"
        repo.mkdir()

        def git(*args):
            return subprocess.check_output(["git", *args], cwd=repo, env=self.env,
                                           text=True).strip()

        git("init", "-q")
        for directory in ("base", "setup", "restore"):
            entry = repo / directory / "SKILL.md"
            entry.parent.mkdir()
            entry.write_text(f"# {directory}")
        git("add", ".")
        git("-c", "user.name=Test", "-c", "user.email=test@example.invalid",
            "commit", "-qm", "Test")
        git("tag", "v1")
        self.config["source"] = dict(fetchUrl=repo.as_uri(), ref="refs/tags/v1",
                                     commit=git("rev-parse", "HEAD"))
        self.config["entrypoints"] = dict(always=["base/SKILL.md"],
                                          whenScaffolding=["setup/SKILL.md"],
                                          whenRestoringReference=["restore/SKILL.md"])
        self.lock.write_text(json.dumps(self.config))

    def test_catalog_and_blank_project(self):
        self.assertEqual(self.run_cli()["skill"], "ui-ux-pro-max")
        catalog = json.loads((self.skill / "playbook/public-skills.json").read_text())
        self.assertEqual(set(catalog), SKILLS)
        for key in SKILLS:
            plan = self.run_cli("--public", key)
            self.assertEqual(plan["entries"], [catalog[key]["entrypoint"]])
            self.assertEqual(plan["commit"], catalog[key]["commit"])
            self.assertNotIn("checkout", plan)
        self.run_cli("--public", "unknown", failure=True)

    def test_library_detection_and_conflict(self):
        components = self.project / "components.json"
        components.write_text('{"$schema":"https://ui.shadcn.com/schema.json"}')
        self.assertEqual(self.run_cli()["skill"], "shadcn")
        (self.project / "package.json").write_text('{"dependencies":{"antd":"^6"}}')
        self.assertIn("both", self.run_cli(failure=True))
        self.assertEqual(self.run_cli("--public", "ant-design")["skill"], "ant-design")
        components.unlink()
        self.assertEqual(self.run_cli()["skill"], "ant-design")

    def test_local_precedence_and_supplement(self):
        alt = self.project / ".stitch/DESIGN.md"
        alt.parent.mkdir()
        alt.write_text("# Extracted")
        self.assertEqual(self.run_cli("--fetch")["entries"], [str(alt)])
        primary = self.project / "DESIGN.md"
        primary.write_text("# Project rules")
        self.assertEqual(self.run_cli("--fetch")["entries"], [str(primary)])
        self.assertEqual(self.run_cli("--public", "web-design-guidelines")["supplementTo"], "local")
        primary.write_text("  ")
        self.run_cli("--fetch", failure=True)

    @unittest.skipIf(os.name == "nt", "creating symlinks can require Windows privileges")
    def test_symlink_escape(self):
        other = self.root / "outside.md"
        other.write_text("# Outside")
        (self.project / "DESIGN.md").symlink_to(other)
        self.run_cli("--fetch", failure=True)

    def test_partial_lock_blocks_local(self):
        (self.project / "DESIGN.md").write_text("# Local")
        self.config["source"]["fetchUrl"] = (self.root / "missing").as_uri()
        self.lock.write_text(json.dumps(self.config))
        self.assertIn("commit", self.run_cli(failure=True))
        self.lock.write_text("{")
        self.run_cli(failure=True)

    def test_custom_wins_and_selects_scenarios(self):
        self.fixture()
        (self.project / "DESIGN.md").write_text("# Local")
        self.assertEqual(self.run_cli()["entries"], ["base/SKILL.md"])
        plan = self.run_cli("--fetch", "--scenario", "whenRestoringReference",
                            "--scenario", "whenScaffolding")
        self.assertEqual(plan["mode"], "custom")
        self.assertEqual([Path(p).read_text() for p in plan["entries"]],
                         ["# base", "# restore", "# setup"])
        self.assertIn(self.tmp, Path(plan["checkout"]).parents)

    def test_failed_custom_does_not_fall_back(self):
        self.fixture()
        (self.project / "DESIGN.md").write_text("# Local")
        self.config["source"]["commit"] = "1" * 40
        self.lock.write_text(json.dumps(self.config))
        self.assertIn("loader failed", self.run_cli("--fetch", failure=True))

    def test_invalid_entries(self):
        self.fixture()
        for paths in ([], ["../SKILL.md"], ["/SKILL.md"], ["missing/SKILL.md"]):
            self.config["entrypoints"]["always"] = paths
            self.lock.write_text(json.dumps(self.config))
            self.run_cli("--fetch", failure=True)

    def test_sparse_public_loader(self):
        self.fixture()
        source = self.config["source"]
        args = (source["fetchUrl"], "@public", source["commit"])
        for directory in ("../base", "missing", "/absolute", "base/*"):
            failure = self.native(*args, directory)
            self.assertNotEqual(failure.returncode, 0)
            self.assertFalse(list(self.tmp.glob("ai-prototype-workflow.*")))
        result = self.native(*args, "base")
        self.assertEqual(result.returncode, 0, result.stderr)
        checkout = Path(result.stdout.strip())
        self.assertEqual((checkout / ".git/HEAD").read_text().strip(), source["commit"])
        self.assertTrue((checkout / "base/SKILL.md").is_file())
        self.assertFalse((checkout / "setup").exists())

    def test_public_request_cannot_skip_missing_custom_entry(self):
        self.fixture()
        self.config["entrypoints"]["always"] = ["missing/SKILL.md"]
        self.lock.write_text(json.dumps(self.config))
        problem = self.run_cli("--public", "shadcn", "--fetch", failure=True)
        self.assertIn("missing", problem)
        self.assertNotIn("transport", problem)

    def test_public_preview_keeps_primary_scenarios(self):
        self.fixture()
        plan = self.run_cli("--public", "web-design-guidelines", "--scenario", "whenScaffolding")
        self.assertEqual(plan.get("primary", {}).get("entries"), ["base/SKILL.md", "setup/SKILL.md"])
        self.assertNotIn("checkout", plan["primary"])

    def test_supplement_failure_cleans_primary(self):
        self.fixture()
        # The test environment permits only local Git transfers.
        self.assertIn("loader failed", self.run_cli("--public", "shadcn", "--fetch", failure=True))

    def test_scenario_requires_configured_playbook(self):
        self.run_cli("--scenario", "whenScaffolding", failure=True)

    def test_incomplete_template_does_not_enable_public_fetch(self):
        del self.config["entrypoints"]
        self.lock.write_text(json.dumps(self.config))
        self.run_cli(failure=True)

    def test_reject_ambiguous_configuration(self):
        original = self.lock.read_text()
        for invalid in (original.replace('"schemaVersion": 1', '"schemaVersion": true'),
                        '{"source": {},' + original[1:]):
            with self.subTest(invalid=invalid[:30]):
                self.lock.write_text(invalid)
                self.run_cli(failure=True)

    def test_reject_invalid_or_credential_bearing_git_urls_in_preview(self):
        self.fixture()
        for url in ("not a repository", "https://demo:sample@host.invalid/r.git",
                    "https://host.invalid/r.git?token=sample", "ssh://demo:sample@host.invalid/r"):
            with self.subTest(url=url):
                self.config["source"]["fetchUrl"] = url
                self.lock.write_text(json.dumps(self.config))
                error = self.run_cli(failure=True)
                self.assertNotIn("sample@", error)

    def test_unrelated_schema_does_not_select_shadcn(self):
        (self.project / "components.json").write_text(json.dumps({
            "$schema": "https://docs.example.invalid/ui.shadcn.com/schema.json",
            "aliases": {}, "tailwind": {}
        }))
        self.assertEqual(self.run_cli()["skill"], "ui-ux-pro-max")

    def test_invalid_dependencies_do_not_select_a_library(self):
        (self.project / "package.json").write_text('{"dependencies":["antd"]}')
        self.run_cli(failure=True)

    @unittest.skipIf(os.name == "nt", "creating symlinks can require Windows privileges")
    def test_skill_configuration_stays_inside_installation(self):
        outside = self.project / "unrelated.json"
        self.lock.rename(outside)
        self.lock.symlink_to(outside)
        self.run_cli(failure=True)

    def test_invalid_public_repository_rejected_before_fetch(self):
        catalog = self.skill / "playbook/public-skills.json"
        data = json.loads(catalog.read_text())
        data["shadcn"]["fetchUrl"] = "https://github.com/../ui.git"
        catalog.write_text(json.dumps(data))
        self.run_cli("--public", "shadcn", failure=True)

    def test_temporary_checkout_never_created_inside_non_git_project(self):
        self.fixture()
        local_tmp = self.project / "temp"
        local_tmp.mkdir()
        self.env.update(TMPDIR=str(local_tmp), TEMP=str(local_tmp), TMP=str(local_tmp))
        self.run_cli("--fetch", failure=True)
        self.assertFalse(list(local_tmp.glob("ai-prototype-workflow.*")))

    @unittest.skipIf(os.name == "nt", "the PowerShell loader clears GIT_CONFIG_GLOBAL")
    def test_combined_fetch_returns_two_verified_sources(self):
        self.fixture()
        data = json.loads((self.skill / "playbook/public-skills.json").read_text())
        url = data["shadcn"]["fetchUrl"]
        data["shadcn"].update(commit=self.config["source"]["commit"], entrypoint="setup/SKILL.md")
        (self.skill / "playbook/public-skills.json").write_text(json.dumps(data))
        # Redirect this test's public URL to the local Git fixture only.
        config = self.root / "gitconfig"
        config.write_text(f'[url "{self.config["source"]["fetchUrl"]}"]\n    insteadOf = {url}\n')
        self.env.update(GIT_CONFIG_GLOBAL=str(config))
        plan = self.run_cli("--public", "shadcn", "--fetch")
        self.assertEqual(Path(plan["primary"]["entries"][0]).read_text(), "# base")
        self.assertEqual(Path(plan["entries"][0]).read_text(), "# setup")
        self.assertNotEqual(plan["checkout"], plan["primary"]["checkout"])

    def native(self, *args):
        loader = self.skill / "scripts/fetch-pinned-skill"
        command = (["powershell.exe", "-NoProfile", "-File", str(loader)+".ps1"]
                   if os.name == "nt" else ["sh", str(loader)+".sh"])
        return subprocess.run(command + list(args), cwd=self.project, env=self.env,
                              capture_output=True, text=True)

    def test_native_loader_rejects_credentials_before_git(self):
        for url in ("https://demo:sample@host.invalid/r", "https://host.invalid/r?token=sample"):
            result = self.native(url, "refs/tags/v1", "1"*40)
            self.assertNotEqual(result.returncode, 0)
            self.assertNotIn("transport", result.stderr)
            self.assertNotIn("sample@", result.stderr)

    def test_native_loader_rejects_directory_as_public_entry(self):
        self.fixture()
        repo = self.root / "upstream"
        entry = repo / "base/SKILL.md"
        entry.unlink()
        entry.mkdir()
        (entry / "nested").write_text("invalid")
        subprocess.run(["git", "add", "."], cwd=repo, env=self.env, check=True)
        subprocess.run(["git", "-c", "user.name=Test", "-c", "user.email=test@example.invalid",
                        "commit", "-qm", "Directory"], cwd=repo, env=self.env, check=True)
        sha = subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=repo, env=self.env,
                                      text=True).strip()
        result = self.native(repo.as_uri(), "@public", sha, "base")
        self.assertNotEqual(result.returncode, 0)
        self.assertFalse(list(self.tmp.glob("ai-prototype-workflow.*")))

    def test_native_loader_respects_non_git_project_boundary(self):
        self.fixture()
        local_tmp = self.project / "temp"
        local_tmp.mkdir()
        self.env.update(TMPDIR=str(local_tmp), TEMP=str(local_tmp), TMP=str(local_tmp))
        spec = self.config["source"]
        result = self.native(spec["fetchUrl"], spec["ref"], spec["commit"])
        self.assertNotEqual(result.returncode, 0)
        self.assertFalse(list(local_tmp.glob("ai-prototype-workflow.*")))

    def test_posix_relative_path_resolves_from_project(self):
        self.fixture()
        self.config["source"]["fetchUrl"] = "../upstream"
        self.lock.write_text(json.dumps(self.config))
        plan = self.run_cli("--fetch")
        self.assertEqual(Path(plan["entries"][0]).read_text(), "# base")
