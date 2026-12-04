"""Refuse a `git push` to a branch whose pull request is already merged.

Runs for every caller (main session and agents), unlike the agent guards. Commits pushed to
a merged PR's branch never reach its base, and nothing tells the pusher. The check blocks
only on positive evidence: the target branch has a MERGED pull request and no OPEN one.
Anything it cannot work out (no gh, no auth, no network, timeout, no PR, a parse it does not
follow) lets the push through. A block tells the agent to move the new commits onto a fresh
branch from the base and open a new PR itself, without stopping to ask.

A protected branch (GitHub branch protection: `production`, `develop`) is long-lived by
definition, merged on purpose and pushed again, so it passes. For one that is not protected,
prefix the command with `ALLOW_MERGED_PR_PUSH=1`.
"""

import json
import os
import shlex
import subprocess
import urllib.parse

OVERRIDE = "ALLOW_MERGED_PR_PUSH"
SEPARATORS = {";", "&&", "||", "|", "&", ";;", "|&", "(", ")", "\n"}
# git global options that take a separate value.
GIT_VALUE_OPTS = {"-c", "--git-dir", "--work-tree", "--namespace", "--exec-path", "--config-env"}
# git push options that take a separate value.
PUSH_VALUE_OPTS = {"--repo", "-o", "--push-option", "--receive-pack", "--exec"}
# Pushes that are not one branch's new commits: refs deleted, tags, or every ref at once.
PUSH_SKIP_OPTS = {"-d", "--delete", "--tags", "--all", "--mirror", "--prune"}
TIMEOUT = 8


def _segments(command: str) -> list[list[str]]:
    lexer = shlex.shlex(command, posix=True, punctuation_chars=";&|()")
    lexer.whitespace_split = True
    lexer.commenters = ""
    words: list[list[str]] = [[]]
    for token in lexer:
        if token in SEPARATORS:
            words.append([])
        else:
            words[-1].append(token)
    return [w for w in words if w]


def _git(cwd: str, *args: str) -> str:
    out = subprocess.run(["git", "-C", cwd, *args], capture_output=True, text=True, timeout=TIMEOUT)
    return out.stdout.strip() if out.returncode == 0 else ""


def _current_branch(cwd: str) -> str:
    upstream = _git(cwd, "rev-parse", "--abbrev-ref", "--symbolic-full-name", "@{u}")
    if "/" in upstream:
        return upstream.split("/", 1)[1]
    return _git(cwd, "symbolic-ref", "--short", "-q", "HEAD")


def _refspec_branch(refspec: str, cwd: str) -> str:
    """The branch a refspec writes on the remote, or "" when it writes no branch."""
    spec = refspec.lstrip("+")
    if ":" in spec:
        src, dst = spec.split(":", 1)
        if not src:  # `:branch` deletes
            return ""
    else:
        dst = spec
    if dst == "HEAD":
        return _current_branch(cwd)
    if dst.startswith("refs/heads/"):
        return dst[len("refs/heads/"):]
    if dst.startswith("refs/"):
        return ""
    return dst


def push_targets(command: str, cwd: str) -> list[tuple[str, str]]:
    """(directory, branch) for each `git push` in the command; [] when it holds none."""
    targets = []
    here = cwd
    for words in _segments(command):
        if words[0] == "cd" and len(words) == 2:
            here = os.path.normpath(os.path.join(here, os.path.expanduser(words[1])))
            continue
        i = 0
        while i < len(words) and "=" in words[i] and not words[i].startswith("-"):
            if words[i].split("=", 1)[0] == OVERRIDE:
                return []
            i += 1
        if i >= len(words) or words[i] != "git":
            continue
        i += 1
        where = here
        while i < len(words) and words[i].startswith("-"):
            if words[i] == "-C" and i + 1 < len(words):
                where = os.path.normpath(os.path.join(where, os.path.expanduser(words[i + 1])))
                i += 2
            elif words[i] in GIT_VALUE_OPTS:
                i += 2
            else:
                i += 1
        if i >= len(words) or words[i] != "push":
            continue
        positionals, skip = [], False
        rest = words[i + 1:]
        j = 0
        while j < len(rest):
            word = rest[j]
            if word == "--":
                positionals.extend(rest[j + 1:])
                break
            if word in PUSH_SKIP_OPTS:
                skip = True
            if word in PUSH_VALUE_OPTS:
                j += 1
            elif not word.startswith("-"):
                positionals.append(word)
            j += 1
        if skip:
            continue
        refspecs = positionals[1:]
        branches = [_refspec_branch(r, where) for r in refspecs] if refspecs else [_current_branch(where)]
        targets.extend((where, b) for b in branches if b)
    return targets


def _default_branch(cwd: str) -> str:
    ref = _git(cwd, "symbolic-ref", "--short", "-q", "refs/remotes/origin/HEAD")
    return ref.split("/", 1)[1] if "/" in ref else ""


def merged_pr(cwd: str, branch: str) -> dict | None:
    """The newest merged PR for `branch` when it has no open one; otherwise None."""
    if branch in {"main", "master", _default_branch(cwd)}:
        return None
    out = subprocess.run(
        ["gh", "pr", "list", "--head", branch, "--state", "all", "--limit", "20",
         "--json", "number,state,url,baseRefName,mergedAt,headRefOid"],
        cwd=cwd, capture_output=True, text=True, timeout=TIMEOUT)
    if out.returncode != 0:
        return None
    prs = json.loads(out.stdout or "[]")
    if any(pr.get("state") == "OPEN" for pr in prs):
        return None
    merged = [pr for pr in prs if pr.get("state") == "MERGED"]
    return max(merged, key=lambda pr: pr.get("mergedAt") or "") if merged else None


def _protected(cwd: str, branch: str) -> bool:
    """True only when GitHub says the branch is protected; any failure reads as not protected."""
    try:
        out = subprocess.run(
            ["gh", "api", f"repos/{{owner}}/{{repo}}/branches/{urllib.parse.quote(branch, safe='')}",
             "--jq", ".protected"],
            cwd=cwd, capture_output=True, text=True, timeout=TIMEOUT)
    except (OSError, subprocess.SubprocessError):
        return False
    return out.returncode == 0 and out.stdout.strip() == "true"


def check(command: str, cwd: str) -> str:
    """A block reason when the command pushes to a merged PR's branch; "" otherwise."""
    for where, branch in push_targets(command, cwd):
        pr = merged_pr(where, branch)
        if pr and not _protected(where, branch):
            base = pr.get("baseRefName") or "main"
            oid = pr.get("headRefOid") or ""
            new_commits = f"`git log --oneline {oid}..HEAD`" if oid else f"`git cherry -v origin/{base}`"
            return (
                f"BLOCKED by merged-PR guard: PR #{pr.get('number')} for branch `{branch}` is already "
                f"merged ({pr.get('url')}), so commits pushed there never reach `{base}`. Do not stop "
                f"and do not ask: open a new PR for the new commits now. (1) `git fetch origin {base}`. "
                f"(2) List the commits made after the merged head with {new_commits}. (3) `git switch "
                f"-c {branch}-followup origin/{base}` (pick another name if that one exists), then "
                f"`git cherry-pick` those commits, oldest first. (4) Push the new branch with "
                f"`git push -u origin {branch}-followup` and open the PR with `gh pr create --base "
                f"{base}`, its body saying it follows #{pr.get('number')}. (5) Report the new PR's URL. "
                f"Only if this branch is long-lived and pushing it after a merge is intended, rerun the "
                f"original push prefixed with `{OVERRIDE}=1` instead.")
    return ""
