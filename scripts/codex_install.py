"""Plan first, then merge only collection-owned files and additive Codex settings."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import shlex
import shutil
import sqlite3
import subprocess
import sys
import tempfile
import time
import tomllib

from codex_roles import ROOT, roles

HOME = Path.home()
CODEX = Path(os.environ.get("CODEX_HOME") or HOME / ".codex").absolute()
APP = CODEX / "leek-skills"
SKILLS = HOME / ".agents" / "skills"
MANIFEST = APP / "installed.json"
CONFIG = CODEX / "config.toml"
HOOKS = CODEX / "hooks.json"
EVENTS = ("SessionStart", "SubagentStart", "SubagentStop", "PreToolUse", "PostToolUse")
BUN = shutil.which("bun")


def digest(data):
    return hashlib.sha256(data).hexdigest()


def read(file):
    return file.read_bytes() if file.exists() else b""


def index(file):
    return json.loads(read(file) or b"{}")


def settings():
    text = read(CONFIG).decode()
    config = tomllib.loads(text)
    if "project_doc_fallback_filenames" not in config:
        text = 'project_doc_fallback_filenames = ["CLAUDE.md"]\n' + text
    if "project_doc_max_bytes" not in config:
        text = 'project_doc_max_bytes = 65536\n' + text
    server = {"command": BUN, "args": [str(APP / "scripts/codex-board.ts"), "mcp"]}
    existing = config.get("mcp_servers", {}).get("leek-skills")
    if existing is None:
        text += "\n[mcp_servers.leek-skills]\n" + "".join(
            f"{key} = {json.dumps(value)}\n" for key, value in server.items())
    elif any(existing.get(k) != v for k, v in server.items()):
        raise SystemExit("Existing leek-skills MCP server differs. Left config untouched.")
    tomllib.loads(text)
    return text.encode()


def registration():
    data = index(HOOKS)
    groups = data.setdefault("hooks", {})
    command = shlex.join([sys.executable, "-B", str(APP / "hooks/codex_hook.py")])
    for event in EVENTS:
        rules = groups.setdefault(event, [])
        if not any(any(h.get("command") == command for h in g["hooks"]) for g in rules):
            rules.append({"hooks": [{"type": "command", "command": command}]})
    return (json.dumps(data, indent=2, ensure_ascii=False) + "\n").encode() if data != index(HOOKS) else read(HOOKS)


def runtime():
    command = shlex.join([BUN, str(APP / "scripts/codex-board.ts")])
    yield APP / "board", ('#!/bin/bash\nset -e\nexec ' + command + ' "$@"\n').encode()
    for pattern in ("hooks/*.py", "hooks/*.sh", "hooks/mods/*.ts", "scripts/codex-board.ts", "scripts/codex-review"):
        for src in ROOT.glob(pattern):
            if not src.name.startswith("test_") and ".test." not in src.name:
                yield APP / src.relative_to(ROOT), src.read_bytes()
    for name, text in roles():
        yield CODEX / "agents" / (name + ".toml"), text.encode()


def skills():
    files = subprocess.check_output(["git", "ls-files", "-z", "--", "skills"], cwd=ROOT)
    for rel in files.decode().split("\0"):
        if rel:
            yield HOME / ".agents" / rel, (ROOT / rel).read_bytes()


def baseline(file, current):
    # First adoption of an npx copy, or a clean update from a released collection.
    if not file.is_relative_to(SKILLS):
        return False
    rel = file.relative_to(SKILLS.parent)
    result = subprocess.run(["git", "show", f"HEAD:{rel}"], cwd=ROOT, capture_output=True)
    return result.returncode == 0 and current == result.stdout


def plan():
    if not BUN:
        raise SystemExit("Bun is required for the Codex dashboard.")
    previous = index(MANIFEST)
    desired = dict(runtime())
    desired.update(skills())
    changes, conflicts, hashes = {}, [], {}
    for file, data in desired.items():
        hashes[str(file)] = digest(data)
        current = read(file)
        if file.is_symlink() or any(p.is_symlink() for p in file.parents if p != HOME and p.is_relative_to(HOME)):
            conflicts.append(str(file))
        elif not file.exists() or data != current:
            if file.exists() and previous.get(str(file)) != digest(current) and not baseline(file, current):
                conflicts.append(str(file))
            else:
                changes[file] = data
    for file, data in [(CONFIG, settings()), (HOOKS, registration()),
                       (MANIFEST, (json.dumps(hashes, sort_keys=True, indent=2) + "\n").encode())]:
        if file.is_symlink():
            conflicts.append(str(file))
        elif read(file) != data:
            changes[file] = data
    return changes, conflicts, hashes


def atomic(file, data, executable=False):
    file.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(dir=file.parent, delete=False) as handle:
        temp = Path(handle.name)
        try:
            handle.write(data)
            handle.flush()
            temp.chmod(0o700 if executable else 0o600)
            temp.replace(file)
        finally:
            temp.unlink(missing_ok=True)


def install(dry):
    changes, conflicts, hashes = plan()
    if conflicts:
        raise SystemExit("Local edits or unmanaged files, nothing installed:\n" + "\n".join(conflicts))
    backup = None
    if changes and not dry:
        backup = APP / "backups" / str(time.time_ns())
        backup.mkdir(parents=True, mode=0o700)
        records = []
        for file, data in changes.items():
            saved = str(len(records)) if file.exists() else None
            if saved:
                shutil.copy2(file, backup / saved)
            records.append({"path": str(file), "before": saved, "after": digest(data)})
        atomic(backup / "index.json", json.dumps(records, indent=2).encode())
        for record, (file, data) in zip(records, changes.items()):
            saved = record["before"]
            if (saved and read(file) != read(backup / saved)) or (not saved and file.exists()):
                raise SystemExit(f"Concurrent edit: {file}. See {backup}")
            src = ROOT / file.relative_to(SKILLS.parent) if file.is_relative_to(SKILLS) else None
            atomic(file, data, file.name in {"codex-review","board"} or src and os.access(src, os.X_OK))
    print(json.dumps({"dry_run": dry, "changed": len(changes), "managed": len(hashes),
                      "backup": str(backup) if backup else None}))


def audit(root):
    files = subprocess.check_output(["git", "-C", root, "ls-files", "-z", "--",
                                    "CLAUDE.md", "*/CLAUDE.md", "AGENTS.md", "*/AGENTS.md"])
    dirs = {Path(f).parent for f in files.decode().split("\0") if f} | {Path(".")}
    result = {}
    for folder in sorted(dirs):
        a, c = (root / folder / n for n in ("AGENTS.md", "CLAUDE.md"))
        if a.exists() and c.exists():
            result[str(folder)] = "shared" if read(a) == read(c) or b"AGENTS.md" in read(c) and c.stat().st_size < 100 else "divergent"
        else:
            result[str(folder)] = "fallback" if c.exists() else "native" if a.exists() else "missing"
    return result


def cli_roles():
    try:
        prompt = subprocess.run(["codex","debug","prompt-input","list roles"],capture_output=True,
                                timeout=20,check=True,text=True).stdout
        return [name for name, _ in roles() if name + ": {" not in prompt]
    except (OSError,subprocess.SubprocessError):
        return ["could not inspect CLI roles"]


def doctor(root):
    changes, conflicts, hashes = plan()
    config = tomllib.loads(read(CONFIG).decode())
    duplicates = [p.name for p in (CODEX / "skills").glob("*") if (ROOT / "skills" / p.name / "SKILL.md").exists()]
    if config.get("plugins", {}).get("leek-skills@leek-agent-skills", {}).get("enabled"):
        duplicates.append("leek-skills plugin")
    db = APP / "state.db"
    seen = None
    if db.exists():
        with sqlite3.connect(db.as_uri()+"?mode=ro", uri=True) as conn:
            if conn.execute("SELECT 1 FROM sqlite_master WHERE name='seen'").fetchone():
                seen = conn.execute("SELECT MAX(at) FROM seen").fetchone()[0]
    states = config.get("hooks", {}).get("state", {})
    pending = []
    for event, groups in index(HOOKS).get("hooks", {}).items():
        snake = "".join("_"+c.lower() if c.isupper() else c for c in event).lstrip("_")
        for i, group in enumerate(groups):
            for j, hook in enumerate(group["hooks"]):
                if str(APP / "hooks/codex_hook.py") in hook.get("command",""):
                    state = states.get(f"{HOOKS}:{snake}:{i}:{j}",{})
                    if not state.get("trusted_hash") or state.get("enabled") is False:
                        pending.append(event)
    missing = cli_roles()
    report = dict(cli=subprocess.getoutput("codex --version"), drift=list(map(str, changes)), conflicts=conflicts,
                  skills=sum(k.endswith("/SKILL.md") and k not in conflicts and Path(k) not in changes for k in hashes),
                  agents=sum(k.endswith(".toml") and k not in conflicts and Path(k) not in changes for k in hashes),
                  duplicates=duplicates, hooks_registered=HOOKS not in changes,
                  hooks_enabled=config.get("features", {}).get("hooks", True),
                  cli_roles_missing=missing, review_in_hooks=pending,
                  last_session_hook_ms=seen, board_registered="leek-skills" in config.get("mcp_servers",{}),
                  guidance=audit(root), fallback=config.get("project_doc_fallback_filenames", []),
                  instruction_budget=config.get("project_doc_max_bytes",32768))
    print(json.dumps(report, indent=2))
    return int(bool(changes or conflicts or duplicates or missing or pending or not report["hooks_enabled"]))


if __name__ == "__main__":
    os.umask(0o077)
    parser = argparse.ArgumentParser()
    parser.add_argument("mode", choices=["install", "check", "doctor", "audit"])
    parser.add_argument("project", nargs="?", type=Path, default=Path.cwd())
    args = parser.parse_args()
    if args.mode == "doctor":
        sys.exit(doctor(args.project))
    if args.mode == "audit":
        print(json.dumps(audit(args.project), indent=2))
    else:
        install(args.mode == "check")
