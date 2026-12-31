"""Codex lifecycle adapter. Never persist prompts, commands, diffs or tool output."""
import json
import os
from pathlib import Path
import re
import sqlite3
import subprocess
import sys
import time

import pre_tool_guard as guard
import memory_write_guard
import review_guard
import agent_policies

# codex_install.skills() installs the collection separately from the hook runtime.
agent_policies.PLUGIN_ROOT = str(Path.home().resolve() / ".agents")

READERS = {"context-sweeper", "context-verifier", "smell-sweeper", "test-auditor",
           "module-designer", "chatter-verifier", "chatter-sweeper"}
GUARDED = guard.ALL_GUARDED | READERS


def targets(patch):
    # Codex sends the raw patch in tool_input.command. Reject any ambiguous header.
    lines = patch.splitlines()
    if not lines or lines[0] != "*** Begin Patch" or lines[-1] != "*** End Patch":
        raise ValueError("expected one Codex patch")
    paths = []
    for line in lines[1:-1]:
        if line == "*** End of File":
            continue
        if line.strip().startswith("***"):
            match = re.fullmatch(r"\*\*\* (?:Add File|Update File|Delete File|Move to): (.+)", line)
            if not match or match[1] != match[1].strip():
                raise ValueError("unsupported patch header")
            paths.append(match[1])
    if not paths:
        raise ValueError("missing patch target")
    return paths


def policy(event):
    role = guard._agent_name(event)
    tool = event.get("tool_name")
    if guard.merged_pr_push(event):
        return 2
    if role not in GUARDED:
        return 0
    try:
        command = event["tool_input"].get("command", "")
        if tool == "apply_patch":
            if role not in guard.MEMORY_ONLY:
                raise ValueError("file edits are disabled")
            scope = guard.MEMORY_ONLY[role]
            cwd = event["cwd"]
            root = Path.home() if scope == "user" else Path(subprocess.check_output(
                ["git", "rev-parse", "--show-toplevel"], cwd=cwd, timeout=3, text=True).strip())
            allowed = root.resolve() / ".claude" / "agent-memory" / ("leek-skills-" + role)
            for target in targets(command):
                memory_write_guard.check({"file_path": target}, cwd, scope, "leek-skills:" + role)
                # Patch paths are literal. In particular, a leading ~ is not shell-expanded.
                if allowed not in (Path(cwd) / target).resolve().parents:
                    raise ValueError("outside this role's memory in the current scope")
                if role == "session-miner" and Path(target).name != "retro_patterns.md":
                    raise ValueError("session-miner writes only retro_patterns.md")
            return 0
        if tool == "Bash" and command:
            if role in guard.BROWSER_GUARDED | guard.REVIEW_GUARDED | guard.POLICY_GUARDED:
                return guard.dispatch(event)
            review_guard.check(command)
            return 0
        if tool in {"update_plan", "view_image"}:
            return 0
        raise ValueError(f"unsupported tool {tool}")
    except Exception as error:
        print(f"BLOCKED: {role}: {error}", file=sys.stderr)
        return 2


def project(cwd):
    result = subprocess.run(["git", "rev-parse", "--path-format=absolute", "--git-common-dir"],
                            cwd=cwd, capture_output=True, text=True, timeout=3)
    return os.path.realpath(result.stdout.strip() if result.returncode == 0 else cwd)


def database():
    base = Path(os.environ.get("CODEX_HOME") or Path.home() / ".codex") / "leek-skills"
    return base / "state.db"


def identify(event):
    # Some clients identify the child thread only by session_id. Never infer a
    # role from a parent session, a task label, a worktree, or the last spawn.
    agent = event.get("agent_id") or event.get("session_id")
    if not agent or event.get("agent_type") or not database().exists():
        return
    with sqlite3.connect(database().as_uri()+"?mode=ro", uri=True) as db:
        if not db.execute("SELECT 1 FROM sqlite_master WHERE name='workers'").fetchone():
            return
        row = db.execute("SELECT role FROM workers WHERE id=? AND state='running' LIMIT 1",
                         (agent,)).fetchone()
        if row:
            event.update(agent_id=agent, agent_type=row[0])


def observe(event):
    kind = event["hook_event_name"]
    agent = event.get("agent_id")
    if kind == "PostToolUse" and not agent:
        return
    database().parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    now = int(time.time() * 1000)
    with sqlite3.connect(database()) as db:
        db.execute("""CREATE TABLE IF NOT EXISTS workers(
            project TEXT, id TEXT, role TEXT, started INTEGER, changed INTEGER,
            tools INTEGER, latest TEXT, state TEXT, PRIMARY KEY(project,id))""")
        key = project(event.get("cwd") or os.getcwd())
        if kind == "SubagentStart" and agent:
            db.execute("INSERT OR REPLACE INTO workers VALUES (?,?,?,?,?,0,'','running')",
                       (key, agent, event.get("agent_type", "worker"), now, now))
            db.execute("DELETE FROM workers WHERE changed < ?", (now - 7*86400000,))
            db.execute("CREATE INDEX IF NOT EXISTS worker_id ON workers(id)")
        elif kind == "SubagentStop":
            db.execute("UPDATE workers SET changed=?,state='stopped' WHERE project=? AND id=?",
                       (now, key, agent))
        elif kind == "PostToolUse":
            db.execute("UPDATE workers SET changed=?,tools=tools+1,latest=? WHERE project=? AND id=?",
                       (now, event.get("tool_name", ""), key, agent))
        elif kind == "SessionStart":
            db.execute("CREATE TABLE IF NOT EXISTS seen(project TEXT PRIMARY KEY, at INTEGER)")
            db.execute("INSERT OR REPLACE INTO seen VALUES (?,?)", (key, now))


def main(event):
    kind = event["hook_event_name"]
    if kind in {"PreToolUse", "PostToolUse"}:
        identify(event)
    if kind == "PreToolUse":
        if event.get("tool_name") in {"request_user_input", "request_user_input_async"}:
            subprocess.run(["sh", Path(__file__).with_name("terminal-bell.sh")], timeout=3)
            if os.getenv("LEEK_NOTIFY") == "1" and sys.platform == "darwin":
                subprocess.run(["osascript", "-e", 'display notification "A decision is waiting" with title "Codex"'])
        return policy(event)
    if kind == "SessionStart":
        cwd = Path(event.get("cwd") or os.getcwd())
        a, c = cwd / "AGENTS.md", cwd / "CLAUDE.md"
        if a.is_file() and c.is_file() and not a.samefile(c) and c.stat().st_size > 100:
            print("This checkout also has a separate CLAUDE.md. Check its project conventions "
                  "alongside AGENTS.md before edits. Follow AGENTS.md on conflicts.", flush=True)
        subprocess.run(["bash", Path(__file__).with_name("bare-worktree-notice.sh")],
                       input=json.dumps(event), text=True)
    observe(event)
    return 0


if __name__ == "__main__":
    os.umask(0o077)
    event = {}
    try:
        event = json.load(sys.stdin)
        sys.exit(main(event))
    except Exception as error:
        print(f"leek-skills hook: {error}", file=sys.stderr)
        sys.exit(2 if not isinstance(event, dict) or event.get("hook_event_name", "PreToolUse") == "PreToolUse" else 0)
