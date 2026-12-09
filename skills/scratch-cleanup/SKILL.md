---
name: scratch-cleanup
description: "Sweep a dusty .scratch/: file research into docs/, remove finished efforts, and report the work still open."
disable-model-invocation: true
argument-hint: "Days of inactivity before open work counts as stale (default 30)"
---

# Scratch Cleanup

`.scratch/` is an inbox, not an archive. Everything in it ends one of three ways: **filed** (research that belongs in `docs/`), **removed** (an effort whose work is all done), or **kept** (work still open, listed in the report). Nothing changes on disk until the user approves the plan.

The stale threshold is `$ARGUMENTS` days; 30 when empty.

## 1. Inventory and judge

From inside the repository, run `bash <this-skill-dir>/../scratch-status/scripts/scratch-state.sh --days <threshold>` once (`<this-skill-dir>` is this skill's directory).

The script walks `.scratch/`, checks git tracking (`tracked` and `untracked_files`) and last-change dates (`last_change`), resolves status and blockers in both frontmatter and legacy `Status:` dialects, verifies every cited ticket commit against `default_branch` (`git merge-base --is-ancestor`, merged PRs via `gh api`, `git cherry`, and commit subject match), tests every open record against what merged (`shipped_evidence`, below), and sorts `.scratch/` into four buckets:

- **`efforts`**: each `.scratch/<slug>/` directory, classified as:
  - **done**: every artifact (`map`, `decisions`, `spec`, `tickets`/`issues`, `requests`) is closed or wontfix, every cited commit is on `default_branch`, and `mismatch` is `null`. A spec with tickets counts as closed when every ticket is: no skill writes `closed` onto it.
  - **mismatched**: has an unreadable status (`unreadable_efforts` or `mismatch`) or a contradiction (e.g., a map still open though its spec exists, or a closed ticket whose cited commit is missing). Goes in the plan as a question, never a removal.
  - **open**: has any open file, with `stale: true` when its newest file is older than `--days`. Any `claimed_by` in a stale effort is a stale claim by the tracker's **Stale claim** rule (clearly abandoned: its session is gone), to release in step 3 so the ticket returns to the frontier.
- **`research`**: findings files under `.scratch/research/` or loose `.md` files ending in **What this unblocks**.
- **`findings`**: each `findings/*.md` file of a queue directory that is not an effort (a sweep or prune-tests run), with its `status`.
- **`unclassified`**: everything else outside an effort (wizards, loose notes, questionnaires, and `.DS_Store` entries marked `junk: true`, which go in the plan as deletions with no question).

**Open status is a claim, not a fact.** A record often ships with its status left open: the PR that built it never wrote `closed`, a decision was settled by the code itself, or a sweep finding was fixed by its own PR. So every open map, spec, decision, ticket, request, status-bearing research file and finding carries `shipped_evidence` when something merged that points at it:

- `cites`: a merged PR body or `default_branch` commit message naming its path. `ships_code: true` means that change touched code outside `.scratch/` (it built or fixed the record); `false` means it only wrote tracker files (it created or edited the record), which is not evidence. Each item with a `ships_code` citation is in its effort's `possibly_shipped`, and `counts.possibly_shipped` totals them.
- `title_matches`: a merged PR whose title carries most of the record's title words, given only when no code citation exists. A weak hint: read the PR before trusting it.

A cited "missing commit" that resolves as no commit anywhere (`git cat-file -t <sha>` fails) is usually an ID quoted in prose (an ECS task, a vendor UUID, a claim id), not lost work: say so in the plan instead of asking about it.

Done when `scratch-state.sh` has returned the bucketed inventory and effort judgements.

## 2. Plan

Build the plan for every bucket:

- **Research**: pick a destination under `docs/`. Match an existing topic folder (`docs/<topic>/`) when one fits the subject; otherwise use `docs/research/<same-filename>`. When two folders fit, or none fits and the subject clearly belongs to a topic that does not exist yet, list the choice as a question. Find every inbound link (`rg -n --fixed-strings '<old path>'` across the repo, `.scratch/` included) so the move can rewrite each one.
- **Done effort**: read its spec, map, and closed decision tickets for **lasting decisions**: choices that are hard to reverse, still true in the code today, and whose reasons live nowhere else. List each as a one-line ADR candidate. Then list the effort for removal (separating tracked paths from `untracked_files`).
- **Mismatched effort**: state `mismatch` in one line and what would settle it.
- **Open record that may have shipped**: for every item in `possibly_shipped`, every `title_matches` hint, and every finding with `shipped_evidence`, open the cited PR or commit (`gh pr view <n>`, `git show --stat <sha>`) and compare it with the record's ask (What to build, acceptance criteria, the finding's failure). Also check the open records against merged work you meet anywhere else in this run: a PR or branch named after a finding or effort, or the commits at the top of `git log`. A record the change fully answers goes in **Close** with its evidence ("Built in #8301 (d1d4d01e3e)"); one it answers in part stays open, with the remainder named. A record never moves to **Keep**, or into the report's next step, while its shipped evidence is unread.
- **Unclassified**: one line per non-junk file saying what it looks like and a proposed fate (file, remove, or keep).

Show the plan in one message, with these sections in order: **File** (research moves and link rewrites), **ADR candidates** (numbered, so the user can pick by number), **Close** (open records whose work shipped, each with its PR or commit), **Remove** (committed paths), **Remove: cannot recover** (untracked paths, with a note that git holds no copy), **Questions** (mismatched efforts, unclear destinations, unclassified files), and **Keep** (the report table from step 4). An effort whose last open records are all in **Close** becomes done: list it under **ADR candidates** and **Remove** in the same plan, rather than in a second pass. Ask for approval with a structured question ([harness-tools](../harness-tools/SKILL.md)), otherwise in chat. The untracked removals need their own explicit yes, separate from the rest of the plan.

Done when the user has approved, trimmed, or rejected each section, and has answered every question.

## 3. Apply

Apply only what the user approved, in this order:

1. **Close shipped records**: `bash <this-skill-dir>/../setup/scripts/ticket.sh resolve <path> --body-file <file>` for each approved one, the file holding its evidence line ("Built in #<n> (<sha>)."). A map or decision ticket takes `set-status <path> closed` plus that line under `## Resolution`. A file `ticket.sh` refuses gets the same two edits by hand.
2. **ADRs**, while the source files still exist: write each picked candidate as an ADR through the `domain-modeling` skill's format and location (`docs/adr/` in a single-context repo).
3. **File research**: `git mv` for tracked files, `mv` for untracked ones, creating `docs/` folders as needed. Rewrite every inbound link found in step 2 to the new path.
4. **Remove**: `git rm -r -- <path>` for committed efforts and files; `rm` for approved untracked ones and `.DS_Store`.
5. **Release stale claims** found in step 1. When `claimed_by` names a session (`<session name>:<id>`), first ask it whether it still holds the ticket ([harness-tools](../harness-tools/SKILL.md), **Message another session**, *Asking the holder*): a yes keeps the claim, and the report says so; when the wait ends with no answer, the effort's age decides, as in step 1. Release with the tracker's **Release** operation: `bash <this-skill-dir>/../setup/scripts/ticket.sh release <path>` for each. It clears `claimed-by` and returns an `in-progress` build ticket to the AFK-ready status. A file it refuses (exit 1: no frontmatter block) stays as it is; name it in the report.
6. **Stage** every changed path by explicit path (`git add -- <path> …`), per the `commit` skill's [Staging](../commit/SKILL.md#staging); the commit waits for the user's yes in step 4.

Done when `rg -n --fixed-strings` finds no reference to any moved or removed path, and `git status --short` shows only the approved changes.

## 4. Report

End with the table of everything that stayed in `.scratch/`, one row per effort or kept file:

| Effort | Open work | Blocked by | Last change | Stale | Next |
|---|---|---|---|---|---|
| `.scratch/<slug>/` | open ticket or decision files, by number | open blockers, or the question the user left open | date | yes/no | the skill that moves it forward (`/implement <ticket>`, `/wayfinder <map>`, `/to-tickets <spec>`) |

The table and its counts come from a fresh `scratch-state.sh` run after step 3, not the step 1 inventory. Under the table, give one line each for: records closed (with their PRs), files filed (old → new path), ADRs written, paths removed, claims released. Then ask whether to commit the staged changes now (a structured question ([harness-tools](../harness-tools/SKILL.md)), otherwise in chat), and on a yes make the commit yourself, following the [`commit`](../commit/SKILL.md) skill's [Staging](../commit/SKILL.md#staging) and [Subject](../commit/SKILL.md#subject) sections. Never hand the user a `/commit` to run.
