import json
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

GUARD = Path(__file__).with_name("pre_tool_guard.py")

MERGED = [{"number": 7, "state": "MERGED", "url": "https://github.com/o/r/pull/7",
           "baseRefName": "main", "mergedAt": "2026-12-01T10:00:00Z", "headRefOid": "abc999"}]


class MergedPrPushGuardTest(unittest.TestCase):
    """End to end through the entrypoint: a real git repo, and a fake `gh` that logs its calls."""

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        root = Path(self.tmp.name)
        self.repo = root / "repo"
        self.repo.mkdir()
        git = lambda *a: subprocess.run(["git", "-C", str(self.repo), *a], check=True,  # noqa: E731
                                        capture_output=True)
        git("init", "-q", "-b", "main")
        git("-c", "user.email=t@t", "-c", "user.name=t", "commit", "-q", "--allow-empty", "-m", "init")
        git("checkout", "-q", "-b", "feature/x")
        bin_dir = root / "bin"
        bin_dir.mkdir()
        self.calls = root / "gh-calls"
        self.prs = root / "prs.json"
        self.prs.write_text("[]")
        self.protected = root / "protected"
        self.protected.write_text("false")
        fake = bin_dir / "gh"
        fake.write_text(f'#!/bin/sh\necho "$@" >> "{self.calls}"\n'
                        f'if [ "$1" = api ]; then cat "{self.protected}"; else cat "{self.prs}"; fi\n')
        fake.chmod(0o755)
        self.env = {**os.environ, "PATH": f"{bin_dir}{os.pathsep}{os.environ['PATH']}"}

    def tearDown(self):
        self.tmp.cleanup()

    def run_guard(self, command, prs=None, cwd=None, agent=None, tool="Bash"):
        if prs is not None:
            self.prs.write_text(json.dumps(prs))
        payload = {"tool_name": tool, "tool_input": {"command": command}, "cwd": cwd or str(self.repo)}
        if agent:
            payload["agent_type"] = agent
        return subprocess.run([sys.executable, str(GUARD)], input=json.dumps(payload), text=True,
                              capture_output=True, env=self.env)

    def gh_branches(self):
        if not self.calls.exists():
            return []
        return [line.split("--head ")[1].split()[0] for line in self.calls.read_text().splitlines()
                if "--head " in line]

    def api_calls(self):
        if not self.calls.exists():
            return []
        return [line for line in self.calls.read_text().splitlines() if line.startswith("api ")]

    def test_blocks_plain_push_of_current_branch_with_merged_pr(self):
        result = self.run_guard("git push", prs=MERGED)
        self.assertEqual(result.returncode, 2)
        self.assertIn("PR #7", result.stderr)
        self.assertIn("ALLOW_MERGED_PR_PUSH=1", result.stderr)
        self.assertIn("git log --oneline abc999..HEAD", result.stderr)
        self.assertIn("gh pr create --base main", result.stderr)

    def test_protected_long_lived_branch_passes(self):
        self.protected.write_text("true")
        self.assertEqual(self.run_guard("git push origin HEAD:production", prs=MERGED).returncode, 0)
        self.assertEqual(self.api_calls(), ["api repos/{owner}/{repo}/branches/production --jq .protected"])

    def test_unprotected_branch_with_merged_pr_still_blocks(self):
        self.assertEqual(self.run_guard("git push origin HEAD:feature/x", prs=MERGED).returncode, 2)
        self.assertEqual(self.api_calls(), ["api repos/{owner}/{repo}/branches/feature%2Fx --jq .protected"])

    def test_protection_is_checked_only_after_a_merged_pr(self):
        self.assertEqual(self.run_guard("git push", prs=[]).returncode, 0)
        self.assertEqual(self.api_calls(), [])

    def test_open_pr_beside_an_old_merged_one_passes(self):
        reopened = MERGED + [{"number": 9, "state": "OPEN", "url": "u", "baseRefName": "main"}]
        self.assertEqual(self.run_guard("git push", prs=reopened).returncode, 0)

    def test_no_pr_or_closed_only_passes(self):
        self.assertEqual(self.run_guard("git push -u origin feature/x", prs=[]).returncode, 0)
        closed = [{"number": 3, "state": "CLOSED", "url": "u", "baseRefName": "main"}]
        self.assertEqual(self.run_guard("git push", prs=closed).returncode, 0)

    def test_refspec_destination_is_the_branch_checked(self):
        self.assertEqual(self.run_guard("git push origin HEAD:refs/heads/other", prs=MERGED).returncode, 2)
        self.assertEqual(self.gh_branches(), ["other"])

    def test_dash_c_and_cd_resolve_the_repo(self):
        elsewhere = str(Path(self.tmp.name))
        self.assertEqual(self.run_guard(f"git -C {self.repo} push", prs=MERGED, cwd=elsewhere).returncode, 2)
        self.assertEqual(self.run_guard(f"cd {self.repo} && git push", prs=MERGED, cwd=elsewhere).returncode, 2)
        self.assertEqual(self.gh_branches(), ["feature/x", "feature/x"])

    def test_force_with_lease_form_from_stacked_prs(self):
        command = ("git push --force-with-lease=refs/heads/feature/x:abc123 origin "
                   "HEAD:refs/heads/feature/x")
        self.assertEqual(self.run_guard(command, prs=MERGED).returncode, 2)

    def test_applies_to_agents_too(self):
        result = self.run_guard("git push", prs=MERGED, agent="leek-skills:implementer")
        self.assertEqual(result.returncode, 2)

    def test_default_branch_is_never_checked(self):
        self.assertEqual(self.run_guard("git push origin main", prs=MERGED).returncode, 0)
        self.assertEqual(self.gh_branches(), [])

    def test_deletes_tags_and_non_pushes_pass_without_gh(self):
        for command in ("git push origin --delete feature/x", "git push origin :feature/x",
                        "git push --tags", "git push origin refs/tags/v1", "git stash push -m wip",
                        "git commit -m 'git push later'", "echo push"):
            self.assertEqual(self.run_guard(command, prs=MERGED).returncode, 0, command)
        self.assertEqual(self.gh_branches(), [])

    def test_override_lets_the_push_through(self):
        self.assertEqual(self.run_guard("ALLOW_MERGED_PR_PUSH=1 git push", prs=MERGED).returncode, 0)

    def test_gh_failure_fails_open(self):
        self.prs.write_text("not json")
        self.assertEqual(self.run_guard("git push").returncode, 0)
        env = dict(self.env)
        self.env = {**env, "PATH": "/usr/bin:/bin"}  # no gh at all (git still found)
        self.assertEqual(self.run_guard("git push").returncode, 0)

    def test_non_shell_tool_is_ignored(self):
        self.assertEqual(self.run_guard("git push", prs=MERGED, tool="Write").returncode, 0)


if __name__ == "__main__":
    unittest.main()
