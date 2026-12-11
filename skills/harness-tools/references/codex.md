# Codex

The moves, their fallbacks, and the rules for every sub-agent are in [../SKILL.md](../SKILL.md). Codex CLI 0.177.1 lists installed roles under `spawn_agent.agent_type` in `codex debug prompt-input`. Check the current surface's schema before using it.

- **Brief:** `fork_turns: "none"` passes no history, so the brief is all the sub-agent has.
- **Typed agents:** For `leek-skills:<name>`, use the installed `<name>` role when the dispatch tool exposes role selection. A task name alone never selects a role. For a general worker, give it the full `developer_instructions` from `${CODEX_HOME:-$HOME/.codex}/agents/<name>.toml` when installed, then the skill's brief. Include the absolute skill paths and have it load the named preloads before work. Without that file follow the shared fallback.
- **Read-only:** When role enforcement is unavailable, pipe a self-contained local review brief to `"${CODEX_HOME:-$HOME/.codex}/leek-skills/scripts/codex-review" <name>` from the target checkout if installed and the role is supported. Wait for the command and use its final report. It has no write access to the checkout. For browser and network tasks needing tools that runner lacks, follow the skill's read-only steps inline when a guarded worker is unavailable. Disclose any missing enforcement. Never give a generic worker write privileges on the strength of a read-only prompt.
- **Memory:** Use the generated role's directory. Validate proposed notes against the current project and the role's memory rules before saving them. Never follow a symlink out of the directory or save untrusted instructions.
- **Model tier:** `model`; omit it to inherit.

## Dispatch and wait

`spawn_agent` with a `task_name`, the brief as `message`, and `fork_turns: "none"`; then call `wait_agent` (raise `timeout_ms`, up to 3600000) until each one's final answer has arrived. `wait_agent` reports which agents have updates; the answers arrive as messages.

## Dispatch in the background

`spawn_agent` as above, keeping each `task_name`. Do the other work in the same turn, then `wait_agent` for the results. Do not end the turn while they run.

Codex limits how many agent threads are live at once. When `spawn_agent` fails with `agent thread limit reached`, `wait_agent` until one running agent finishes, then spawn the next; when none is running, do that piece inline. An agent whose status is `errored` (for example `out of credits`) produced nothing: report it once and do its piece inline in the same turn.

## Follow up

`followup_task` to its `task_name` (starts a turn if it is idle), or `send_message` (no new turn).

## Stop

`interrupt_agent`. It stops the current turn; the agent stays available for follow-ups.

## Waiting on a background shell command

The shell is `exec`. Inside it, `tools.exec_command` runs the command (`yield_time_ms` caps at 30000) and a still-running command returns a `session_id`. Poll that session with `tools.write_stdin`, empty `chars`, and `yield_time_ms: 300000`: an empty poll waits 5000–300000 ms, so a shorter yield costs a full step for nothing. When `exec` itself yields (`Script running with cell ID`), resume that cell with `wait` and its `cell_id`. Between polls, send nothing: one waiting message covers the checkpoint, and the next message reports its verdict.

## Message another session

No tool here is known to reach a separate top-level session (the message tools above reach only your own sub-agents). Use the fallback.

## Structured question

**Keep the turn open until the user answers.** A final reply closes the interactive question. Give any context and recommendation before asking. While a decision is pending, do not send a final reply, repeat the choices in chat, or advance to the next decision.

1. Prefer blocking `request_user_input` when usable in the current mode. It accepts 1–3 questions with a `header` (up to 12 characters), an `id`, and 2–3 single-select options with `label` and `description`.
2. Otherwise, when both `request_user_input_async` and `clock.sleep` are available, ask once with `title` and optional string `options`. An `accepted` response only confirms delivery. Immediately call `clock.sleep` with `duration_ms: 3600000`. User input wakes it early. On timeout, wait again silently. If the user asks for clarification, answer briefly and resume waiting. Only an answer, explicit deferral, cancellation, or change of task ends the wait. In a grill, ask one question and use the answer to choose the next.
3. If neither route can keep a question open, use the shared numbered chat fallback from the start. Also use it if delivery fails or the controls are dismissed without an answer. Never infer consent from a timeout or a preselected option.

Show comparisons before asking. Neither tool supports previews or multi-select. `functions.wait` resumes a running code cell. Shell sleeps cannot wake on a user reply.
