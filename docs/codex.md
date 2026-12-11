# Using Codex and Claude Code together

Leave the Claude plugin, profiles and marketplace alone. The separate Codex install uses the current checkout. Choose this or the Codex marketplace plugin, since both expose the same skills. You can keep the Claude marketplace plugin with either route.

## Install or update

Run from a trusted checkout with Git, Python 3.11+, Bun, jq and Codex CLI. Tested with Codex CLI 0.177.1.

```bash
scripts/sync-installs --codex -n
scripts/sync-installs --codex
scripts/doctor codex
```

The first command only plans. The second copies tracked skill files to `~/.agents/skills`, renders roles into `$CODEX_HOME/agents`, and installs a snapshot of the companion scripts into `$CODEX_HOME/leek-skills`. The default Codex home is `~/.codex`. It adds a local stdio server and five hook groups while retaining existing settings. No model, permission, trust or sandbox defaults change. Absent instruction settings get a 64 KiB budget and a CLAUDE.md fallback. A plain `scripts/sync-installs` still runs the original release updater. After using that updater, rerun the Codex sync from the matching checkout.

Review changes in the plan and the source before updating installed executable code. In Codex, open `/hooks` and review SessionStart, SubagentStart, SubagentStop, PreToolUse and PostToolUse. Start a new session after installation. The doctor exits nonzero on drift, duplicate installs, missing CLI roles or pending hook review. Trust entries alone cannot prove a hook ran. Check the last session timestamp and use the CLI's hook inspector for the current trust verdict.

The installer refuses conflicting local edits and saves replaced files under the backup path it prints. Each index maps a destination to its numbered previous file or null for a newly installed file, plus the installed SHA-256. To undo an install, compare those hashes before restoring originals and removing newly installed files. Merge later changes manually. Backups can contain private configuration. Keep them private.

## Dispatch and memory

The [Codex dispatch reference](../skills/harness-tools/references/codex.md) covers native roles and general workers. Use `python3 scripts/codex_roles.py /tmp/my-roles` to inspect a generated set separately. By default roles inherit the parent model. Set `LEEK_CODEX_HAIKU` and `LEEK_CODEX_SONNET` to available model IDs during sync and diagnosis to override those tiers. Explicit effort becomes a native setting. Preloads, allowed actions and turn budgets are instructions. The generator retains the original role body.

Specialists reuse Claude's namespaced notes in `.claude/agent-memory/leek-skills-<role>/` under the target checkout or home, according to scope. They recheck facts before reuse. Read-only runs return proposed notes to the parent. Keep one writer per note when both clients are active. This does not migrate personal Codex memory or synchronize separate Claude profiles.

Run `scripts/doctor instructions /path/to/project` to inventory tracked instruction pairs without editing the project. A directory with only CLAUDE.md relies on configured fallback discovery. At session start the adapter flags separate root guidance when launched in that directory. Read matching nested instructions before editing files outside the startup directory.

## Guard coverage

The adapter reuses the Python push, browser, reviewer and memory policies. It checks every patch target, including moves. The push policy applies to all callers and retains the original offline behavior. Specialist guards require a role on the event or an exact match to an observed child ID. Generic workers and unidentified sessions have no specialist enforcement. Never infer role from the last worker started. A shared checkout alone cannot identify a caller.

For a local review requiring filesystem isolation, the installed `scripts/codex-review` accepts a supported role followed by the task on stdin. It starts a separate ephemeral Codex CLI run in the current checkout with a read-only sandbox, approvals disabled and user configuration ignored. It uses your Codex account and can consume model usage. Do not use this path for browser sessions, network audits or tasks requiring writes. The local sandbox limits file changes. It does not reproduce every Claude tool grant.

## Watch a run

From the target checkout, use a second terminal or a tmux pane.

```bash
~/.codex/leek-skills/board watch
~/.codex/leek-skills/board show my-spec
scripts/doctor codex
```

The last command runs from this collection. For another Codex home, substitute its path. The pane refreshes every two seconds. The local MCP server exposes `ticket_board` using the same schema, validation, pending items and merge-chain logic as the Claude mod. The pane shows each board, review findings, remaining decisions, recent workers and the checkout's scratch scan. A live pane signals its presence so the agent can omit duplicate progress lines. Without a viewer the tool requests chat updates.

SQLite state lives under `$CODEX_HOME/leek-skills/state.db`, keyed by the common Git directory, board kind and slug. Worktrees share boards. Worker records include identifiers, role, times, tool names and counts when events expose them. Stopped means the worker ended, without inferring success. Older worker records are pruned on new starts. No transcript, command body or patch is logged. Board data, including ticket text, persists locally. Use `LEEK_NOTIFY=1` in the hook environment for macOS decision notifications. Ghostty also gets the existing bell.

Claude's mod keeps its own session state. The clients share the tracker, models and role sources. Changes made only to Claude's in-memory pane do not stream to this database. Use separate worktrees for simultaneous edits and a single owner for each ticket.

## Verify

```bash
python3 -B scripts/test_codex.py
bash scripts/verify-skills-collection.sh
```

The Codex tests install in disposable homes, simulate lifecycle events and run a real stdio exchange. The collection suite checks the Claude plugin, mod and guards, and drives both provider transports with stub workers in temporary Git repos. These tests do not open PRs, merge real branches, run paid model sessions or grant hook trust.
