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

`request_user_input`, only when it is in your tool list for this turn (Plan mode): 1–3 questions, each with a `header` (12 characters at most), an `id`, and 2–3 single-select options of `label` and `description`. No `preview` and no multi-select: put a short snippet in the option description, or show side-by-side artifacts in chat first.

Prefer `request_user_input` whenever it is in your tool list: it blocks until the user answers, so the question stays open. Use `request_user_input_async` only when the blocking tool is absent. It returns as soon as the question is displayed, before the user answers: an `accepted` result means delivery, not an answer, and ending the turn can dismiss its controls. No tool is known to wait for the answer (`wait` resumes an `exec` cell), so after an async question, do only work that does not depend on the answer, then end the turn with the chat fallback: the complete question and its numbered choices in the final reply, so it stays answerable after the controls disappear. Never end on a status summary while a question is pending.

Keep the decision open until the user answers; elapsed time, dismissal, or a new unrelated message is not a choice.
