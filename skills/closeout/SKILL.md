---
name: closeout
description: "Check whether this session is safe to close: unsaved work, running jobs, open PRs, unanswered questions, and steps still to run. Each open item names its fix, and closeout runs the fixes the user picks."
disable-model-invocation: true
---

# Closeout

Answer "can I close this session?" with one verdict and the items behind it. This skill **reports, then asks**: steps 1–4 change nothing. Each item ends with the command or skill that clears it, and step 5 runs only the fixes the user picks.

**Scope is this session.** An item counts only when this conversation created, edited, started, opened, or asked it. Older branches, worktrees, PRs, and stashes stay out of the report, even when a command below prints them. When the conversation was compacted (an earlier part replaced by a summary), items from before the summary may be missing: say so in the report.

## 1. Inventory the session

From the conversation, write down:

- **Files** created, edited, or deleted, grouped by the checkout or worktree they sit in.
- **Branches and worktrees** created, and **PRs** opened or pushed to (number and repo).
- **Jobs** started: background shell commands, subagents (any dispatch in [harness-tools](../harness-tools/SKILL.md)), a line-stream watch, a scheduled loop (Claude Code: `Monitor`, `CronCreate`, a `/loop`), dev servers, watchers, queue workers.
- **Questions** you asked the user, and every grill ledger branch still `open` or `deferred`.
- **Asks**: each thing the user asked this session to do.
- **Deploy facts**: migrations, new env keys (`.env.example`), new scheduled commands or queued jobs, config or cache changes, and any "after merge" or "after deploy" step said in the conversation.

Done when every checkout, branch, PR, job, question, ask, and deploy fact from the session is on the list. An empty inventory is a **Clean** verdict, unless the conversation was compacted: skip to step 4.

## 2. Check for blockers

A **blocker** is an item that loses work or stops a job if the session closes now.

- **Git state**: run `bash <this-skill-dir>/scripts/git-state.sh <path> …` once, with every checkout and worktree from step 1 (`<this-skill-dir>` is this skill's directory, the folder this file is in; the output shape is in the header of [`git-state.sh`](scripts/git-state.sh)). In its `changes`, count only the files on your list, plus anything under `.claude/agent-memory/`; another session's files are not yours, the same rule `commit` follows. Uncommitted files → a commit (made per the `commit` skill, see step 5). On a branch this session committed to, `unpushed` above 0, or null (nothing to compare against) → `git push`, or `git push -u origin <branch>` when `upstream` is null. `upstream_gone` true means the remote branch was deleted, most often by a merge: check its PR, and a merged one is a `/repository-cleanup` follow-up, not a push. A non-null `operation` → `/resolving-merge-conflicts`, or the `--continue`/`--abort` that finishes it.
- **Running jobs**: every background task or subagent with no completion notification yet → wait for it, or stop it (per [harness-tools](../harness-tools/SKILL.md)). For a scheduled loop this session made, confirm it still exists where the harness can list one (Claude Code: `CronList`, then `CronDelete`; a `/loop` stops with `ScheduleWakeup` and `stop: true`). A harness that cannot list it leaves it **not checked**. Keep one on purpose when the session still needs it. For a dev server or watcher, confirm it is still alive (`lsof -iTCP:<port> -sTCP:LISTEN`, or `ps -p <pid>`) → stop it, or keep it on purpose. A job you cannot check in this harness is **not checked**, not finished.

Done when every git path and every job from step 1 is cleared, listed as a blocker, or kept on purpose. A job kept on purpose is a follow-up that names how to stop it.

## 3. Check for follow-ups

A **follow-up** is an item that waits, but closing loses nothing.

- **PRs**: from inside each repo, run `bash <this-skill-dir>/../triage-github-pr/scripts/pr.sh state <number> …` with the session's PRs (fields in the header of `triage-github-pr`'s [`pr.sh`](../triage-github-pr/scripts/pr.sh)). List each open PR with what it waits on. A PR with `error`, or a null field named in its `unchecked`, is **not checked** for what it lacks. `checks_failed` → `/fix-ci-failures`. `threads_open` above 0 → `/resolve-review-comments`. `reviews_owed` not empty → waiting for those reviewers; name each. `review` `CHANGES_REQUESTED` with no open threads → `/triage-github-pr`, which treats the review as a gate. Review still required, with green checks → waiting for a reviewer, or `/triage-github-pr` to drive it to merge. A merged PR whose session branch or worktree still exists → `/repository-cleanup`.
- **Unanswered questions**: each question from step 1 that the user did not answer, quoted in a few words. An open grill branch → `/grill-me` on that branch.
- **Unmet asks**: each ask from step 1 that the session did not finish, or said it would do later.
- **Untested edits**: code edited after the last passing test run → run the test files for those edits once (the repo's affected-tests command where it has one), never the full suite unless the repo's rules or the user say so. A behavior change never seen in the running app → `/verify`.
- **Post-merge and post-deploy steps**: each deploy fact from step 1, plus each PR's `merge_danger`, written as the step to run and when (for example "after deploy: `php artisan migrate`") → start the deploy or merge, then `/run-after`. A delivery ticket this session left at `ready-for-human` → after deploy, `/implement <delivery ticket>`.
- **Open `.scratch/` work** this session touched → `/scratch-status`.
- **A ticket board this session reported to** (`mcp__leek-skills__ticket_board`): before the report, make the empty call and settle every entry that is no longer true, per [`ticket-board.md`](../wayfinder/references/ticket-board.md)'s **Keep the open list true**. This is the one write steps 1–4 make, and it changes only the pane. What the reply still lists as open after that goes in the report as follow-ups, in its words.

When follow-ups exist and the next session needs this one's context, also name `/handoff`.

Done when every PR, question, ask, edit, and deploy fact from step 1 is cleared or listed.

## 4. Report

Print exactly this shape. Each item is one line that ends with its fix.

```text
<verdict>

Blockers
- <item> → <fix>

Follow-ups
- <item> → <fix>

Not checked
- <check> (<reason>)
```

The verdict is one line:

- `❌ Not safe to close`: one or more blockers.
- `⚠️ Safe to close, with follow-ups`: no blockers, and one or more follow-ups or not-checked items.
- `✅ Clean, safe to close`: nothing open and nothing not checked.

Leave out an empty section. **Not checked** lists each check that could not run (`gh` not logged in, not a git repo, a tool this harness lacks, a compacted conversation), so a skipped check never reads as passed. Use only the three verdict marks, on the verdict line.

## 5. Offer the fixes

A **runnable** item is one whose fix can run in this session now: a commit, a push, stopping a job, or a skill you can invoke yourself, such as `resolve-review-comments` or `resolving-merge-conflicts`. A user-invoked skill (`/commit`, `/grill-me`, `/handoff`, `/fix-ci-failures`, `/triage-github-pr`, `/repository-cleanup`) cannot be called from here. When its fix is mechanical, do the work yourself and follow that skill's file (a commit, per the `commit` skill); otherwise the item is not runnable, and the report names the command for the user to type. A PR waiting on a reviewer, a not-checked item, and a post-merge or post-deploy step are not runnable; they stay in the report only. With no runnable item, stop after the report.

Ask which fixes to run (a structured question ([harness-tools](../harness-tools/SKILL.md)): `multiSelect: true`, one option per runnable item labelled with the item and its fix, blockers first, nothing pre-ticked, at most 4 per question and further questions in the same call for the rest; otherwise a numbered list in chat, picked by number). The pick is the user's approval for those fixes and no others. Nothing picked → stop.

Run the picked fixes in dependency order (commit before push, push before a PR fix), quick fixes before interactive skills. A picked skill keeps its own confirmations. When a fix fails, stop: skip every fix that depends on it and report the failure with its output.

Then run steps 2 and 3 again on the same inventory, print a fresh report, and repeat this step. Done when the verdict is clean, nothing runnable is left, or the user picks nothing.
