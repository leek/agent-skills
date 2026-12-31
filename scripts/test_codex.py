"""Offline compatibility tests. No real profile, cloud calls, or paid model turns."""
import json
import os
import shlex
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import tomllib
import unittest

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "hooks"))
import test_push_guard


class Codex(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.home = Path(tmp.name).resolve() / "two words"
        self.codex = self.home / ".codex"
        self.app = self.codex / "leek-skills"
        self.codex.mkdir(parents=True)
        self.env = dict(os.environ, HOME=str(self.home), CODEX_HOME=str(self.codex))
        self.config = self.codex / "config.toml"
        self.config.write_text('[mcp_servers.other]\ncommand = "keep"\nenabled = false\n')
        self.hooks = self.codex / "hooks.json"
        self.hooks.write_text('{"hooks":{"Stop":[{"hooks":[{"type":"command","command":"true"}]}]}}')
        self.repo = self.home / "project"
        self.repo.mkdir()
        self.call("git", "init", "-q")
        self.call(ROOT / "scripts/sync-installs", "--codex")

    def call(self, *args, data="", code=0):
        p = subprocess.run(args, env=self.env, input=data, capture_output=True, text=True,
                           cwd=self.repo, timeout=30)
        self.assertEqual(p.returncode, code, p.stderr)
        return p.stdout

    def hook(self, kind, code=0, **args):
        return self.call(sys.executable, self.app / "hooks/codex_hook.py", code=code,
                         data=json.dumps(dict(hook_event_name=kind, cwd=str(self.repo), **args)))

    def test_install(self):
        roles = {p.stem: tomllib.loads(p.read_text()) for p in (self.codex / "agents").glob("*.toml")}
        self.assertEqual(set(roles), {p.stem for p in (ROOT / "agents").glob("*.md")})
        for name, role in roles.items():
            self.assertEqual(role["name"], name)
            self.assertTrue(role["description"])
            self.assertIn((ROOT / "agents" / (name+".md")).read_text().split("---\n",2)[2].strip(),
                          role["developer_instructions"])
        self.assertIn("tdd/SKILL.md", roles["implementer"]["developer_instructions"])
        self.assertEqual(roles["implementer"]["model_reasoning_effort"], "high")
        self.assertIn("leek-skills-session-miner/", roles["session-miner"]["developer_instructions"])
        self.assertFalse((self.home / ".claude").exists())
        self.assertEqual(tomllib.loads(self.config.read_text())["mcp_servers"]["other"]["command"],"keep")
        self.assertIn("Stop", json.loads(self.hooks.read_text())["hooks"])
        self.assertEqual(json.loads(self.call(ROOT / "scripts/sync-installs", "--codex","-n"))["changed"],0)
        role = self.codex / "agents/pr-reviewer.toml"
        role.write_text("local")
        self.call(ROOT / "scripts/sync-installs","--codex",code=1)
        self.assertEqual(role.read_text(),"local")

    @unittest.skipUnless(shutil.which("codex"), "optional local Codex CLI smoke test")
    def test_live_catalog(self):
        # Inspect the installed tool definitions without a model call.
        prompt = self.call("codex","debug","prompt-input","inspect")
        self.assertTrue('"agent_type"' in prompt, "CLI did not advertise typed agents")
        for role in (self.codex/"agents").glob("*.toml"):
            self.assertTrue(role.stem+": {" in prompt, role.stem)
        self.assertTrue(json.loads(self.call("codex","mcp","get","leek-skills","--json"))["enabled"])

    def test_installed_role_scripts(self):
        log = self.repo / "sample.jsonl"
        log.write_text(json.dumps({"type": "user", "message": {"role": "user", "content": "hello"}}) + "\n")
        for role, rel, arg in [
            ("session-miner", "retro/scripts/extract-signal.sh", str(log)),
            ("dependency-auditor", "dependency-audit/scripts/audit.sh", "npm"),
        ]:
            script = self.home / ".agents/skills" / rel
            self.assertTrue(script.is_file())
            command = ["bash", str(script), arg]
            def check(argv, code):
                self.hook("PreToolUse", code, agent_type=role, tool_name="Bash",
                          tool_input={"command": shlex.join(argv)})
            check(command, 0)
            if role == "session-miner":
                self.assertEqual(json.loads(self.call(*command))["text"], "hello")
            fake = self.repo / "skills" / rel
            fake.parent.mkdir(parents=True)
            shutil.copyfile(script, fake)
            check(["bash", str(fake), arg], 2)
            check(command + ["extra"], 2)
            tilde = f"~/.agents/skills/{rel}"
            for word in (f"'{tilde}'", "\\" + tilde, tilde, os.path.relpath(script, self.repo)):
                self.hook("PreToolUse", 2, agent_type=role, tool_name="Bash",
                          tool_input={"command": f"bash {word} {shlex.quote(arg)}"})
            script.unlink()
            script.symlink_to(fake)
            check(command, 2)

    def test_hooks(self):
        cmd = dict(tool_name="Bash",tool_input=dict(command="touch example"))
        self.hook("SubagentStart",agent_id="child",agent_type="pr-reviewer",session_id="parent")
        self.hook("PreToolUse",session_id="parent",**cmd)
        self.hook("PreToolUse",2,session_id="child",**cmd)
        self.hook("PreToolUse",2,agent_type="browser-tester",**cmd)
        self.hook("PreToolUse",agent_type="pr-reviewer",tool_name="Bash",tool_input=dict(command="git diff"))
        self.hook("PostToolUse",session_id="child",**cmd)
        self.hook("SubagentStop",agent_id="child")
        out = self.call("bun",self.app / "scripts/codex-board.ts","show")
        self.assertIn("pr-reviewer",out)
        self.assertIn("stopped",out)
        self.assertIn("1 tool · Bash",out)
        self.assertNotIn("touch example",out)
        self.assertIn("CLAUDE.md",self.guidance())

    def guidance(self):
        (self.repo / "AGENTS.md").write_text("codex rules")
        (self.repo / "CLAUDE.md").write_text("other rules\n"*12)
        return self.hook("SessionStart")

    def test_patch_boundaries(self):
        def patch(target, code):
            self.hook("PreToolUse",code,agent_type="finding-verifier",tool_name="apply_patch",
                      tool_input={"command":"*** Begin Patch\n*** Add File: "+target+"\n+text\n*** End Patch"})
        base = ".claude/agent-memory/leek-skills-finding-verifier/"
        patch(base+"notes.md",0)
        patch(base+"notes.md\n+ok\n*** Add File: outside",2)
        patch(base+"notes.md\n*** Move to: outside",2)
        patch(base+"../other/file",2)
        patch("../"+base+"notes.md",2)
        patch("bad\n*** Begin Patch",2)
        (self.repo/base).mkdir(parents=True)
        (self.repo/base/"escape").symlink_to(self.repo)
        patch(base+"escape/file",2)

    def test_user_notes_and_worktree(self):
        note = self.home / ".claude/agent-memory/leek-skills-session-miner/retro_patterns.md"
        for location, code in ((note,0), (note.with_name("secrets.md"),2),
                               ("~/.claude/agent-memory/leek-skills-session-miner/retro_patterns.md",2)):
            self.hook("PreToolUse",code,agent_type="session-miner",tool_name="apply_patch",
                      tool_input={"command":f"*** Begin Patch\n*** Add File: {location}\n+name\n*** End Patch"})
        linked = self.home / "linked"
        linked.mkdir()
        (linked/".git").write_text(f"gitdir: {self.repo}/.git/worktrees/linked\n")
        (linked/"artisan").touch()
        (linked/"composer.json").write_text("{}")
        self.repo = linked
        self.assertIn("Bootstrap a bare worktree",self.hook("SessionStart"))

    def test_board(self):
        script = self.app / "scripts/codex-board.ts"
        key = dict(board="demo",kind="spec")
        def update(**values):
            return self.call("bun",script,"update",data=json.dumps(dict(key,**values)))
        update(tickets=[dict(number="01",title="Fix",status="running")])
        update(stage="review",findings=[dict(id="a",title="Bug",status="open")],
               open=[dict(id="q",kind="your-decision",title="Question",where="ticket")],
               stack=[dict(number=12,position=1,status="safe"),dict(number=13,position=2,status="not-safe")])
        self.assertIn("a: Bug",update())
        self.assertIn("q (your-decision)",update())
        (self.repo / ".scratch/demo").mkdir(parents=True)
        (self.repo / ".scratch/demo/spec.md").write_text("---\nstatus: open\n---\n")
        out = self.call("bun",script,"show")
        self.assertIn("Safe to merge  #12",out)
        self.assertNotIn("→ #13",out)
        self.assertIn("Fix",out)
        self.assertIn("| "+chr(96)+"demo"+chr(96),out)
        update(open=[dict(id="q",done=True)],findings=[dict(id="a",status="fixed")])
        self.assertNotIn("Still open",update())
        rpc = [{"id":1,"method":"initialize"},{"id":2,"method":"tools/list"},
               {"id":3,"method":"tools/call","params":{"name":"ticket_board","arguments":key}}]
        lines = self.call("bun",script,"mcp",data="".join(json.dumps(dict(r,jsonrpc="2.0"))+"\n" for r in rpc))
        responses = [json.loads(line)["result"] for line in lines.splitlines()]
        self.assertEqual(responses[1]["tools"][0]["name"],"ticket_board")
        self.assertIn("review",responses[2]["content"][0]["text"])

    def test_review_sandbox(self):
        fake = self.home / "codex"
        fake.write_text('#!/bin/bash\nset -e\nprintf "%s\\n" "$@"\ncat\n')
        fake.chmod(0o700)
        self.env["PATH"] = str(self.home)+os.pathsep+self.env["PATH"]
        out = self.call(self.app / "scripts/codex-review","pr-reviewer",data="Review range")
        self.assertIn("--sandbox\nread-only",out)
        self.assertIn("independent reviewer",out)
        self.assertIn("Review range",out)
        self.call(self.app / "scripts/codex-review","implementer",data="Edit",code=2)

    def test_push(self):
        fixture = test_push_guard.MergedPrPushGuardTest()
        fixture.setUp()
        self.addCleanup(fixture.tearDown)
        # Reuse the same fake gh and real local git fixture as Claude's guard.
        self.env["PATH"] = fixture.env["PATH"]
        fixture.prs.write_text(json.dumps(test_push_guard.MERGED))
        self.repo = fixture.repo
        self.hook("PreToolUse",2,tool_name="Bash",tool_input={"command":"git push"})


if __name__ == "__main__":
    unittest.main()
