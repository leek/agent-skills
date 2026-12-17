# Git and GitHub mechanics for fixing issues

`<default>` is the default branch, `<run>` is `date +%Y%m%d-%H%M` taken once per run,
`N` is an issue number, and `<this-skill-dir>` is the fix-github-issues skill's directory.

## List the working set

```bash
gh repo view --json defaultBranchRef -q .defaultBranchRef.name    # <default>
gh issue list --label <label> --state open --limit 500 --json number,title,createdAt
```

If the list holds exactly as many issues as the limit, raise the limit and list again.

An empty list is not yet an empty queue. Before reporting that nothing is open, check the label and the unfiltered count:

```bash
gh label list --search <label>
gh issue list --state open --limit 50 --json number,title,labels
```

When open issues exist but none carries the label (the label is missing here, or the repo names it differently), tell the user the open count and the labels in use, and ask which to work (a structured question ([harness-tools](../../harness-tools/SKILL.md)), otherwise in chat).

## Existing fixes

Check PRs linked in the issue and its comments. Also list open PRs targeting
`<default>` with `gh pr list --base <default> --state open --limit 500 --json number,headRefName,closingIssuesReferences`
(raise the limit if full). Inspect the current diff and commits. Match findings to
actual fixes, including partial coverage. Resume each in-scope fix PR once. A mention
alone gives no authority to merge unrelated work. Respect explicit merge holds.

## Branch or worktree

Every run works in a worktree. Record the main checkout, then leave it there, clean tree included:

```bash
git branch --show-current    # <start>; empty when detached, then use: git rev-parse HEAD
git worktree add -b fix/issues-<run> .claude/worktrees/issues-<run> origin/<default>
```

That path is the only place the fix is checked out, never a sibling directory. In a Laravel repo, make it runnable with `laravel-herd-worktrees`' **Bootstrap a bare worktree** section before running anything in it. Git commands for the fix run in the worktree (`git -C .claude/worktrees/issues-<run>`, or from inside it).

## Scratch databases

Run tests against the repo's configured test database when you can. When the run needs
its own (a worktree `.env`, a throwaway test database), name it `<app db>_issues_<run>`,
never a name the main checkout's `.env`, `.env.testing`, or `phpunit.xml` uses, and
register it the moment you create it, per `laravel-herd-worktrees`'
[Scratch database registry](../../laravel-herd-worktrees/SKILL.md#scratch-database-registry)
(`bash <this-skill-dir>/../laravel-herd-worktrees/scripts/scratch-db.sh register <pgsql|mysql> <database> <worktree path, or ->`).

## Land

For new commits, run these commands in the worktree. Push unless the repo's rules require pull requests. A push refused as a protected
branch (`GH006`, or "changes must be made through a pull request") means open one
instead; a refusal is not a reason to retry with `--force`.

- Push: `git push origin HEAD:<default>` (no `--force`). If it is refused because
  `origin/<default>` moved, rebase onto it, re-run the tests, and push again.
- Pull request: `git push -u origin fix/issues-<run>`, then `gh pr create` with a body
  in the `pr` skill's template (screenshots per its **Screenshots** section). Add
  `fixes #NNN` only where this PR lands the issue's last outstanding fix.

For **both new and existing PRs**, unless the user limited delivery:

1. Read the current head, diff, review bodies, threads and checks. Follow the repo's
   review rules and the shared [merge gates](../../triage-github-pr/references/gh-mechanics.md#merge-gates).
   Resolve actionable findings, validate changes and recheck the latest head.
2. When clear, [merge the reviewed head](../../triage-github-pr/references/gh-mechanics.md#merge)
   using the repo's method and `--match-head-commit`. Preserve branches. Recheck a
   moved head. This workflow overrides the shared instruction to stop at auto-merge.
   Follow the queue to a confirmed merge or a concrete blocker.
3. Confirm `gh pr view N --json state,mergeCommit` shows `MERGED`.

After a push or merge, run `git fetch origin` and
`git merge-base --is-ancestor <landed-sha> origin/<default>` using the merge commit
or direct push SHA. Verify the fixes survived review edits.

## The checkout stays

The main checkout is still `<start>` at the end, because the run worked in the worktree. If a command moved it, switch it back before the report:

```bash
git switch <start>              # a branch name
git switch --detach <start>     # a sha, when the run started detached
```

The `fix/issues-<run>` branch stays in the worktree; it backs the pull request or the local commits.

## Disposition and close

On reruns, edit only your own matching disposition. Use `--edit-last` only if that
disposition is still your latest comment. Leave an identical disposition alone.

```bash
gh issue comment N --body-file <file>
gh issue close N          # only when no LEGIT finding remains unresolved
gh issue view N --json state
```

## Clean up

At step 6, for each item it removes: from the main checkout, remove
`.claude/worktrees/issues-<run>` by `laravel-herd-worktrees`' **Remove a served worktree**
(`bash <this-skill-dir>/../laravel-herd-worktrees/scripts/remove-worktree.sh <worktree> --drop-databases`; it never forces, and a refusal means unsaved work, so report it).
Once git has removed the worktree it drops each database registered for it and their parallel-testing copies, unregisters them, and adds `"dropped":[names]` and `"kept":[{"database","reason"}]` to its JSON: report each `kept` entry.
For each database this run registered with `-` (no worktree), run `bash <this-skill-dir>/../laravel-herd-worktrees/scripts/scratch-db.sh drop <database>`, which prints the same `dropped` and `kept`.
