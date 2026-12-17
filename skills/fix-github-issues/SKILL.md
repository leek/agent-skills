---
name: fix-github-issues
description: Verify review-bot findings, land fixes on the default branch, and close the issues.
disable-model-invocation: true
argument-hint: "Optional issue numbers or a label (defaults to the project's review-bot label, else ai-review)"
allowed-tools: "Bash(gh repo view *) Bash(gh label list *) Bash(gh issue view *) Bash(gh issue list *) Bash(gh issue comment *) Bash(gh issue close *) Bash(bash ${CLAUDE_PLUGIN_ROOT}/skills/laravel-herd-worktrees/scripts/scratch-db.sh register *) Bash(bash ${CLAUDE_PLUGIN_ROOT}/skills/laravel-herd-worktrees/scripts/bootstrap-worktree.sh *)"
---

# Fix GitHub Issues

Work the open issues that a review bot filed. Each issue is a **container of findings**:
some are legit, some stale, some wrong. Every finding earns its own verdict from the
code on the default branch, never from the issue's headline. An issue closes only when
no legit finding is left in it, and a fix counts only once it reaches the default branch.

**Project context.** Read `.agents/github-review.md` when the repo has one. Its
sections `## Review bots` (with the bot's issue label), `## Auto-dismiss`,
`## Never dismiss`, and `## Stack facts` (what the bots get wrong) hold this repo's
facts; a missing section means the default here. Then follow the repo's `AGENTS.md` /
`CLAUDE.md` rules for tests, lint, cache clears, and a dirty tree.

## 1. Build the working set

Find the default branch (written `<default>` below), run `git fetch origin`, and
verify everything against `origin/<default>`, not a local branch. List every open issue
with the bot label (or the ones the user named), newest first. The calls, and the
check that the list is not cut off at its limit, are in [`references/mechanics.md`](references/mechanics.md).

Walk order is newest to oldest, but let evidence reorder it. A newer diff that
introduced a defect an older issue already flagged makes the older finding LEGIT, and
you fix both in one commit chain. A newer commit that fixed an older finding makes that
finding STALE: cite the sha.

Completion criterion: every open issue in scope is listed, newest first, with fewer
issues than the limit.

## 2. Classify every finding

For each issue, read its body and every comment (note any "fixed in <sha>" or "false
positive" from earlier runs). Read the commits it reviewed. Then write one line per
finding:

```
Finding N: [STALE | AUTO-DISMISS | HALLUCINATION | LEGIT] — <one-line evidence>
```

- `Finding 1: STALE — fixed in bf707fde3, see app/Foo.php:42`
- `Finding 3: HALLUCINATION — rg 'BarPolicy::class' returns 0; symbol does not exist`
- `Finding 4: LEGIT — app/Auth.php:88 still uses < instead of <=, exploitable on token boundary`

Verify each line, delegate a set of 3 or more, and run the second pass against the
project's auto-dismiss and never-dismiss lists before any code, all by
[Verify findings](references/verify-findings.md), with `origin/<default>` as the ref
(in Claude Code, the verifier writes recurring false premises to `.claude/agent-memory/`,
which step 3's `commit` staging carries).
You re-read the LEGIT code for the fix anyway.

Completion criterion: every finding in the working set has a line, and the second pass is done.

## 3. Fix the legit ones

First [check for existing fixes](references/mechanics.md#existing-fixes). Carry each
matching open PR into step 4, even when it covers every finding and no new code is
needed. For uncovered fixes, create `fix/issues-<run>` from `origin/<default>` in a
[worktree](references/mechanics.md#branch-or-worktree).

Per LEGIT finding: make the minimal change, with no drive-by refactors. Prove it per the
`tdd` skill's [What needs a test](../tdd/SKILL.md#what-needs-a-test-and-what-proves-the-rest): a test for
behaviour, run that test file green; `verify` for a presentation change. A user message to stop the
tests ends test commands for the rest of the run: the last focused result stands, and
the commits continue. Commit each fix on its own, per the `commit` skill's
[Staging](../commit/SKILL.md#staging) and [Subject](../commit/SKILL.md#subject). Put `fixes #NNN` **only** on the commit that resolves the
issue's last legit finding, so the issue closes at the right moment.

Run that test file against the repo's configured test database when you can. A run that needs
its own database names and registers it by [Scratch databases](references/mechanics.md#scratch-databases).

A LEGIT finding you cannot fix (a secret rotation, infra, a human decision) keeps the
issue OPEN; step 5 names the blocker.

Completion criterion: each LEGIT finding maps to a tested fix commit, an existing
fix PR to land, or a named blocker.

## 4. Land the fixes

**Land fixes on `<default>` without asking.** Show the commits, issues and destination.
Push directly where allowed. Where PRs are required, open one and **continue through
review and merge in this run**. Apply the same [landing steps](references/mechanics.md#land)
to existing fix PRs. Merge each ready PR immediately, even on a rerun with no edits.

Respect explicit delivery limits ("open a PR", "don't merge", "keep them local").
Otherwise keep working through reviews, checks and fixable failures. An open PR or
“awaiting merge” alone is never a blocker.

Completion criterion: fetch `origin` and verify each fix on `origin/<default>`.
For every exception, identify the user's limit or the specific external blocker and
what must change. Check [the starting branch](references/mechanics.md#the-checkout-stays)
even on an early stop.

## 5. Post a disposition

Post one comment per issue, updating your prior disposition on reruns. Give each
finding a bullet with its verdict and evidence (e.g. `Finding 1 (X): stale — superseded
by <sha>`). See [Disposition and close](references/mechanics.md#disposition-and-close).

- Fixed on `<default>`: cite the landed SHA (the squash SHA for a squash merge).
  If GitHub left the issue open, close it after confirming all LEGIT fixes landed.
- Nothing legit: post the comment, then close the issue.
- Delivery limited or blocked: leave the issue open and name the PR or local commit
  and the reason it could not land. Count only landed fixes as fixed.
- A LEGIT finding you cannot fix: the issue stays open; the comment names the blocker.

If you later find a misclassified finding, reopen the issue with a correction note.

Completion criterion: every issue has its comment, and `gh issue view N --json state`
agrees with it.

## 6. Clean up

Remove nothing before this step. Then clean up what you created by
`laravel-herd-worktrees`' **What is left** rule ([Clean up](references/mechanics.md#clean-up)):
a worktree and its databases whose fixes are on `<default>` (or that fixed nothing) go
without asking; a refused worktree, and one whose fixes are in an open pull request or
kept local, go into the one question. What stays stays registered, for `repository-cleanup`.

Completion criterion: everything removable is removed, any question is answered, or you
created nothing. Report the tally: fixed, stale, auto-dismiss, hallucination, and blocked.
Name each fix not yet on `<default>`, and each worktree or database kept. Mark the blocked
count and each kept item ⚠️; no other marks.
