# AGENTS.md

Guidance for AI coding agents (Claude Code, Cursor, Copilot, Grok, etc.) working in this repository.

## Repository Overview

Personal collection of agent skills. Skills are packaged instructions, scripts, and references that extend agent capabilities across coding agents.

This repo also doubles as a [Claude Code plugin marketplace](https://docs.claude.com/en/docs/claude-code/plugins) via `.claude-plugin/marketplace.json` for Claude Code installs; the skill folders themselves are harness-agnostic.

## Layout

```
.claude-plugin/marketplace.json   # Claude Code marketplace manifest (the plugin manifest is plugin.json beside it)
skills/<skill-name>/SKILL.md      # one folder per skill
agents/<agent-name>.md            # Claude Code subagents the skills dispatch (see docs/authoring.md)
hooks/hooks.json                  # Claude Code plugin hooks, some keyed to agent types, some run for every session, plus the mod module (see docs/authoring.md)
hooks/mods/register.tsx           # the plugin's one Claude Code mod module, pure helpers and tests beside it (see docs/authoring.md)
types/index.d.ts                  # the mod's $.state contract
hooks/*.py                        # PreToolUse guard entrypoint, shared shell parser, the per-agent browser, review, and memory-write policies, the merged-PR push guard, and tests
hooks/bare-worktree-notice.sh     # SessionStart notice for a bare Laravel worktree (see Worktrees)
hooks/terminal-bell.sh            # Ghostty-only bell when Claude asks a question or waits on the user
template/SKILL.md.example         # starting point; renamed so installers do not treat it as a real skill
```

## Authoring

Before you add or change a skill, a subagent in `agents/`, or the mod in `hooks/mods/`, read [docs/authoring.md](docs/authoring.md): naming, directory layout and `agents/openai.yaml`, frontmatter and invocation policy, marketplace and README registration, subagent rules, and mod rules. CI (`scripts/verify-skills-collection.sh`) enforces most of it.

## Worktrees

Ten skills create a worktree: `triage-github-pr` and `fix-ci-failures` (dirty-tree recipes), `fix-github-issues` (every run), `to-spec` and `to-tickets` (briefly, a docs-only temporary worktree via `publish-spec.sh` to commit under `.scratch/` on its own branch), `implement` (PR delivery), `implement-spec` (one per implementer, plus one for its verifier), `autopilot` (one per build worker, plus one its verify workers share, made by its runner and bootstrapped by the worker), `sweep` (one per cycle), and `prune-tests` (one per area). Each one bootstraps, registers databases, removes, and asks about leftovers only through [`laravel-herd-worktrees`](skills/laravel-herd-worktrees/SKILL.md) (**Bootstrap a bare worktree**, **Remove a served worktree**, **Scratch database registry**), never with git's `--force` and never on anything its run did not create. A new worktree-creating skill points there rather than restating the recipe. `panel` is separate: its read-only reviewers each get a worktree however the harness makes one, with nothing to bootstrap, and the run removes the clean ones it made, also never with `--force`. Anything left over is `repository-cleanup`'s, which removes only what the user selects. `hooks/bare-worktree-notice.sh` only points a bare Laravel worktree session at the bootstrap: no plugin hook can run it (`WorktreeCreate` is not plugin-registrable, and `SubagentStart` carries no working directory).

## Best Practices

**How to write one is the `writing-for-agents` skill**: it is model-invoked, so reach for it rather than working from this file. Only what is specific to *this repo* lives here:

- **Where the shared protocols live.** A protocol several skills need has exactly one owner, and the others point at it: the question shape and STE rules in `grilling`, tracker operations in `setup`'s seeds, the end-of-session banner in `wayfinder/references/pipeline-end-block.md`, the ticket board in `wayfinder/references/ticket-board.md`, staging and Conventional Commits subjects in `commit`'s **Staging** and **Subject** sections (it is user-invoked, so other skills follow its file rather than invoke it), and each harness's sub-agent, session-message, and question tools in `harness-tools`.
- **Status marks in chat reports.** Four marks, used sparingly so a report scans fast: ✅ done, passed, or fixed · ❌ failed · ⚠️ needs the user (blocked, unsure, a risk, kept for a decision) · 👉 the next step.
- **Questions in chat.** Any question that needs the user's decision follows the structured question protocol in [harness-tools](skills/harness-tools/SKILL.md), including its chat fallback when a tool cannot keep the question open. A `⚠️ Needs you: <text>` line is rare: only for an important side note, or an optional question the run does not need answered, last in the reply after a `---` line, at most two, never inside a code block. Most replies have none, and an unanswered optional question is not asked again.
- **Mark placement.** One mark at the start of a status line or verdict cell, in front of the plain word, which stays (`✅ fixed in abc123`), so nothing that reads the word breaks. No marks in headings, prose, or lines with no status. Chat only: never in files a skill writes, commits, PR bodies, tracker or GitHub comments, `ReportFindings` fields, subagent reports, or script output. Each skill that uses them says which, in one line beside its report format.
- **Length.** Most skills here are 10–130 lines. Before a `SKILL.md` grows past that, move what only some runs need into `references/` behind a pointer that says when to open it. What stays may be longer when it is steps every run walks or the rules themselves: `triage-github-pr`, `ui-design`, and `diagnosing-bugs` are, and a pointer there would only add a hop.
- **Prefer scripts over inline code.** Script execution does not consume context: only its stdout does.
- **No dead references.** Every skill a skill mentions must exist in this repo (or be a documented harness built-in). Check before committing.

## Script Requirements

- `#!/bin/bash` shebang
- `set -e` for fail-fast
- Status messages → stderr (`echo "msg" >&2`)
- Machine-readable output (JSON) → stdout
- Cleanup trap for temp files

## Distribution Notes

- Skills in this repo cross-link freely via `../<skill>/` pointers so shared protocols, templates, and references live in one place. Install the repo as a collection (or copy any linked target along with a standalone skill). The pipeline skills share one end-of-session banner, `wayfinder/references/pipeline-end-block.md`, rather than ten copies of it; the verifier asserts that file exists and that the pipeline skills still point at it.
- Network access for skills running in claude.ai must be allowlisted at `claude.ai/settings/capabilities`.
