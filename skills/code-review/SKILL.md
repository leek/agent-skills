---
name: code-review
description: "Multi-axis review of the diff since a fixed point: Correctness (bugs, failure modes, security), Standards (repo conventions), Spec (ticket/PRD fidelity) and Design (would a better design have been chosen), plus a UI axis when the diff changes what a user sees. Use when the user wants to review a branch, PR, WIP changes, or asks to \"review since X\"."
argument-hint: "since <ref>, or a PR or branch (omit for WIP changes)"
allowed-tools: "Bash(bash ${CLAUDE_PLUGIN_ROOT}/skills/code-review/scripts/review-scope.sh *) Bash(git diff *) Bash(git log *) Bash(git merge-base *) Bash(git status *)"
---

# Code Review

Multi-axis review of the diff between `HEAD` and a fixed point the user supplies:

- **Correctness**: would this change break something? Bugs, failure modes (what a side effect does when it fails, repeats, or races), security, data, broken contracts.
- **Standards**: does the code conform to how this repo writes code, and do the commits list every reader of a changed predicate or scope?
- **Spec**: does the code faithfully implement the originating ticket / PRD / spec, and does a test reach each new branch (for behaviour only, per the `tdd` skill's [What needs a test](../tdd/SKILL.md#what-needs-a-test-and-what-proves-the-rest) section)?
- **Design**: knowing what we know now, would a senior engineer building this from scratch choose this design? It designs before it reads the diff, then compares, and reports only alternatives worth changing.

When the diff changes what a user sees, a fifth axis runs too:

- **UI**: does the changed page meet the `ui-design` rules (the house rules plus this repo's `.agents/ui-design.md`)?

The axes run **separately** so they don't pollute each other's context, then this skill aggregates their findings. Prefer **parallel sub-agents** when the harness supports them; otherwise run the reviews **inline in sequence** in this session. Either path must finish every axis before aggregating: never leave a review handle running past session end.

## Process

### 1. Pin the fixed point

Whatever the user said is the fixed point: a commit SHA, branch name, tag, `main`, `HEAD~5`, etc. If they named none and asked for WIP or uncommitted changes, it is `HEAD`. Otherwise ask for it (a structured question ([harness-tools](../harness-tools/SKILL.md)), otherwise in chat; when invoked from `implement`, it's the ticket's base commit).

**WIP is in scope** when the user asked for WIP or uncommitted changes, or asked to review "my changes" (or similar words for their own work) while `git status --porcelain` prints anything. A range a caller names (`implement`'s base commit, a re-review's head) is committed work only, so WIP stays out of it.

Pin it once, from inside the repo: `bash <this-skill-dir>/scripts/review-scope.sh <fixed-point>`, with `--wip` after the fixed point when WIP is in scope. When the caller passes a **path scope** (as `implement` does, so parallel sessions sharing one branch don't pollute the range), append ` -- <paths>`: the script adds it to both commands. It prints one JSON object: `diff_cmd` (`git diff <fixed-point>...HEAD`: three-dot, so the comparison is against the merge-base) and `commits` (from `log_cmd`) are the diff command and commit list every brief carries, `files` the changed paths, and `size` what step 4 reads.

With `--wip`, `diff_cmd` is `git diff <merge-base>`: the working tree against the merge-base, so it also prints staged and unstaged changes. It prints no untracked file. `untracked` lists those, and every brief carries that list beside the diff command, each file to be read whole as new code.

Exit 1 is a fixed point that does not resolve, or an empty diff (`"empty": true`): stop here, not inside parallel reviews.

### 2. Identify the spec source

Look for the originating spec, in this order:

1. Ticket references in the commit messages or branch name: read the matching markdown file under `.scratch/` (or wherever `.agents/issue-tracker.md`, written by `/setup`, says this repo keeps them).
2. A path the user passed as an argument.
3. A PRD/spec file under `docs/`, `specs/`, or `.scratch/` matching the branch name or feature.
4. If nothing is found, ask the user where the spec is (a structured question, as in step 1, with **There is no spec** as one option). If they say there isn't one, the **Spec** axis runs only its test-reach check (step 4) and reports "no spec available".

### 3. Identify the standards sources

Anything in the repo that documents how code should be written, in priority order:

1. **`AGENTS.md`** at the repo root (and any standards docs under `docs/` it points at).
2. **`CONTRIBUTING.md`**, **`CODING_STANDARDS.md`**, or other project standards under `docs/`.
3. **Harness-specific or colocated rule files**: root and directory-scoped `CLAUDE.md`, `.cursor/rules`, or equivalents in directories the diff touches. Colocated rules are binding for their tree and override generic guidance for that path.
4. **Skill-owned standards**, each passed by absolute path, since a sub-agent cannot load skills: when the diff changes user-facing strings (labels, messages, notifications, emails, `lang/` files), the `brand-guidelines` skill's `SKILL.md` (its craft rules hold without a brand guide) plus `.agents/brand-guidelines.md` when it exists, with its **Review** section's report line; when the diff changes a skill, a subagent, `AGENTS.md`, or `CLAUDE.md`, the `writing-for-agents` skill's `SKILL.md` (and its `SKILL-MECHANICS.md` for a skill).
5. When both `AGENTS.md` and a harness-specific root file exist, prefer `AGENTS.md` for cross-harness conventions; apply harness-specific files as additional constraints for that environment.

**Skip anything tooling already enforces.** Formatters, type checkers, and mechanical upgrade tools own their domains; a finding those tools would catch or fix is noise, not a review finding. In a Laravel repo that typically means Pint, Larastan, and Rector.

On top of whatever the repo documents, the Standards axis always carries the **smell baseline** in [`references/smell-baseline.md`](references/smell-baseline.md): twelve Fowler code smells that apply even when a repo documents nothing. A documented repo standard overrides it, and each smell is a judgement call, never a hard violation.

### 4. Run the axes: sub-agents or inline

**If the harness can spawn parallel sub-agents** (dispatch and wait per [harness-tools](../harness-tools/SKILL.md)): launch one foreground sub-agent per axis that runs, in parallel, and wait for all results before writing anything. Do not background them, a background handle can die with the session. Where the harness loads this plugin's agents, use the typed agents `leek-skills:pr-reviewer`, `leek-skills:standards-reviewer`, `leek-skills:spec-reviewer` and `leek-skills:design-reviewer` (read-only tools enforced, the Standards one remembers this repo's recurring violations, in files under this repo's `.claude/agent-memory/` that the next commit includes); elsewhere, any general sub-agent with the briefs below, the Correctness and Design ones on your strongest model.

**If sub-agents are unavailable:** run the reviews inline in this session, Correctness first, then Standards, then Spec (only its test-reach check when no source was found), then Design and UI when they run. Inline, write your Design sketch down before you open the diff. Same briefs, same output shape, only the execution host changes.

**Small diffs run inline too.** When step 1's `size` is `inline` (at most 3 files and 150 changed lines), fresh contexts each re-reading it cost more than they find: take the inline path above, and skip the Design axis (report it as `not run (small diff)`) unless a caller names it: a diff that small rarely makes a design decision worth a second design. A caller that names Design gets it inline, with the sketch written before the diff is opened.

**Large diffs split Correctness.** When `size` is `split` (more than 25 files), one Correctness reviewer runs out of turns before it reports. Dispatch two, each given half of `files` (a file and its tests stay together) and the full commit list, and present both reports under the one `## Correctness` heading.

**A caller may name the axes.** Run only those, and report the rest as `not run`. A caller may also ask for one Correctness reviewer whatever the size: then skip the split above.

**A re-review narrows.** When the caller passes the previous round's findings and its head, review only `<previous head>..HEAD` (the fix commits) and run only the axes that had actionable findings, plus Correctness when a fix added a mechanism (job, lock, claim, retry) or applied a Design finding (a Design fix is new surface: a migration, a new class, moved callers). Design itself never re-runs: the user approved each Design fix. Report the axes that did not run as `not re-run`.

**Correctness brief**: hand over the brief in [`references/independent-review.md`](references/independent-review.md) in full, failure-mode probes included, with the diff command and commit list as its range, the commit messages as intent, and the repo's `AGENTS.md` / `CLAUDE.md`. Do not pass any PR review comments: this axis is the view they did not shape. Tell it to skip the brief's **Tests** probe and its "risky logic with no test" MAJOR: a branch no test reaches is the Spec axis's commit-list check below, so one gap is reported once. Its workflow coverage stays, and a reader the change breaks is its finding, with the failing case. Its output is the brief's `Self N: [BLOCKING | MAJOR | MINOR]` lines, each with a concrete failing case.

**Commit lists**: `implement` writes two lists into each commit body, per its [step 4](../implement/SKILL.md#4-format-and-commit-a-reviewable-checkpoint): `Failure cases:` (one way the change can fail -> its test) and `Readers:` (a changed predicate or scope -> a file that reads it -> how it was handled). The Spec brief checks the first and the Standards brief the second, so both carry the **bodies command**: step 1's `log_cmd` with `--oneline` replaced by `--format=%H%n%B`. Commits without the lists (work from outside `implement`, or WIP) are checked against the diff alone: only a gap in the code is a finding there, never a missing list. A test **reaches** a branch when its fixture takes that branch and it asserts that branch's outcome: the reviewer reads the test, never runs it. A `Failure cases` entry `<branch> -> none (<kind>, proved by <what>)` is accepted when the branch is of a kind the `tdd` skill's [What needs a test](../tdd/SKILL.md#what-needs-a-test-and-what-proves-the-rest) section proves without a test; a kind that does not fit the branch counts as no test. Each finding from these checks is one line:

```text
<MAJOR | MINOR> <file>:<line> — <the branch, predicate or reader> — <no test reaches it | the listed test does not reach it | missing from Failure cases | missing from Readers>
```

MAJOR when the code has the gap (no test reaches a branch that needs one, or the listed test does not reach it), so callers that budget rounds on BLOCKING and MAJOR fix it. MINOR when only a list is short (a branch a test does reach is missing from `Failure cases`, or a reader is missing from `Readers`).

**Standards brief**: include:

- The full diff command, the commit list, and the bodies command.
- The list of standards-source files you found in step 3, **plus the absolute path of [`references/smell-baseline.md`](references/smell-baseline.md)** (this skill's directory), to read before reviewing: a sub-agent has no other access to it. Inline, read it yourself.
- The **Commit lists** paragraph above, verbatim.
- The brief: "Report (per file/hunk where relevant) (a) every place the diff violates a documented standard: cite the standard (file + the rule); (b) any baseline smell you spot: name it and quote the hunk; and (c) for each predicate or scope the diff changes, every reader of it (search for its name, its column and its enum case; jobs, commands and list endpoints included) that the commits' `Readers` lists leave out, as a commit-list finding at the reader's file and line. Distinguish hard violations from judgement calls, documented-standard breaches can be hard, but baseline smells are always judgement calls, and a documented repo standard overrides the baseline. Skip anything formatters, type checkers, or mechanical upgrade tools enforce. Findings only, no preamble."

**Spec brief**: include:

- The diff command, the commit list, and the bodies command.
- The path or fetched contents of the spec.
- The **Commit lists** paragraph above, verbatim.
- The brief: "Report: (a) requirements the spec asked for that are missing or partial; (b) behaviour in the diff that wasn't asked for (scope creep); (c) requirements that look implemented but where the implementation looks wrong, quoting the spec line for each of (a)–(c); and (d) each new branch (condition, guard, early return, catch, status transition) or changed predicate in the diff that no test reaches and no accepted `none` entry covers, whose `Failure cases` entry names a test that does not reach it, or that is missing from `Failure cases`, as a commit-list finding at the branch's file and line. Findings only, no preamble."

If the spec is missing, the Spec axis runs check (d) alone, with the commit messages as the intent, and the final report notes that no spec was available.

**Design brief**: hand over the absolute path of [`references/design-lens.md`](references/design-lens.md) (this skill's directory) and tell the reviewer to follow its **Design review brief**, with the diff command and commit list, the spec path from step 2 (with none, the commit messages are the intent), the repo's `AGENTS.md` / `CLAUDE.md`, the ADRs and decision records in the area (`docs/adr/`, the spec's `decisions/`), and the caller's stack reference when it names one. Tag each Design finding `DESIGN`, never BLOCKING or MAJOR: callers that budget rounds on those must not fix a Design finding on their own, since the lens's **Deciding a Design finding** section hands every one to the user.

**UI brief**: run this axis only when step 1's `files` change what a user sees: views, templates, components, stylesheets, or UI-defining classes (for example `*.blade.php`, `*.tsx`, `*.jsx`, `*.vue`, `*.svelte`, `*.css`, `resources/views/`, Filament resources, pages, and widgets, Livewire components). Its reviewer is the UI sub-agent from the top of this step: `leek-skills:ui-reviewer` where the harness loads this plugin's agents (it arrives with the `ui-design` rules preloaded, so it dispatches nothing itself); elsewhere a general sub-agent told to read the `ui-design` skill's `SKILL.md` by absolute path first; inline, read it yourself and follow its **Review** section. Brief it with the diff command, the page's purpose and its main user (from the commit messages, the spec, or the changed views), the absolute path of this repo's `.agents/ui-design.md` when that file exists, and a URL or screenshot paths when the caller has them. When it does not run, report it as `not run (no UI files)`. Tag each UI finding MINOR, or MAJOR when a user cannot see or reach something the page is for, so callers that budget rounds on BLOCKING and MAJOR can count it.

### 5. Aggregate

Present the reports under `## Correctness`, `## Standards`, `## Spec` and `## Design` headings (and `## UI` when that axis ran), verbatim or lightly cleaned. Do **not** merge or rerank findings; the axes are deliberately separate (see _Why separate axes_).

Invoked standalone, report the findings through the host's findings list where it offers one (in Claude Code, one `ReportFindings` call holding every axis that ran, `category` set to the axis, axes in the order above and most severe first _within_ each axis; a judgement-call smell is `PLAUSIBLE`), and then print only the summary line below; otherwise print the headed sections. Invoked by another skill, always print the sections.

End with a one-line summary: total findings per axis, and the worst issue _within each axis_ (if any). Don't pick a single winner across axes, that's the reranking the separation exists to prevent. Mark each axis in that line: ✅ no findings, ⚠️ findings. No marks in the findings themselves.

## Why separate axes

A change can pass any axis and fail another:

- Code that follows every standard but implements the wrong thing → **Standards pass, Spec fail.**
- Code that does exactly what the issue asked but breaks the project's conventions → **Spec pass, Standards fail.**
- Code that is conventional and faithful to the spec but loses work when a queue push fails, or races a concurrent request → **Standards and Spec pass, Correctness fail.** This is the axis PR review bots spend most of their rounds on; asking it here, before the PR, is what keeps those rounds short.
- Code that is correct, conventional and faithful, but keeps workflow steps in a JSON column the app keeps querying one step at a time → **every other axis passes, Design fails.**

Reporting them separately stops one axis from masking another.

## When you're done

Invoked from `implement`, hand the findings back to its loop; it decides what's real and fixes before committing; print no block. Invoked standalone, print the end-of-session block using the frame in [`wayfinder/references/pipeline-end-block.md`](../wayfinder/references/pipeline-end-block.md):

```text
---
Pipeline: decide → spec → tickets → **build**   (review runs inside build)
Done: <n Correctness, m Standards, k Spec, d Design (and u UI) findings; the worst per axis>
Open: <the findings not fixed, as one entry (their ticket or pull request)>
Next:
  • <condition> → /<skill> <ref>
```

Stage-specific **Next** conditions (only those that apply):

- **Real findings to fix** → fix them, or `/implement <ticket>` if they belong to an open ticket
- **No spec found** → `/to-spec` if this work deserved one
- **Clean on every axis** → nothing to run; say so
