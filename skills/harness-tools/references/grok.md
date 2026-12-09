# Grok

The moves, their fallbacks, and the rules for every sub-agent are in [../SKILL.md](../SKILL.md). Verified against Grok 1.0.104's live tool schema on 2026-12-06 (the parameter is `background`; user-guide 16's spawn table still says `run_in_background`) and user-guide pages 16 and 20.

- **Brief:** a child starts a new conversation, so the brief is all it has.
- **Typed agents** load from this plugin's `agents/` when the plugin is installed: pass the same `leek-skills:<name>` as `subagent_type`. An install from `npx skills` alone has none. The user-guide spawn table omits `subagent_type`; the live tool has it.
- **Model tier:** inherit.

## Dispatch and wait

`spawn_subagent` with `background: false`. That call stops waiting after 10 minutes and then returns the id while the child keeps running; read the result with `get_command_or_subagent_output`.

## Dispatch in the background

`spawn_subagent` (`background` defaults to true), keeping each id. The harness notifies you when a child finishes; then read its result with `get_command_or_subagent_output`. Never poll.

## Follow up

A finished child continues with `spawn_subagent` and `resume_from` set to its id: a new subagent with the same transcript. The source must be completed, from this session, and the same agent type. A child that is still running takes `send_subagent_message` when active agent messages are on (`GROK_ACTIVE_AGENT_MESSAGES` or `[features] active_agent_messages`). That tool is off by default; until the child finishes, wait, then `resume_from`.

## Stop

`kill_command_or_subagent`.

## Waiting on a background shell command

For a command whose end is all you need, run it in the background (or let the shell tool background it at its timeout) and wait for its completion notification; never poll in a loop. For a command whose lines you must act on as they print, `monitor`; stop it with `kill_command_or_subagent`. A periodic check is `scheduler_create` (or `/loop`).

## Message another session

No tool here is known to reach a separate top-level session (the message tools above reach only your own sub-agents). Use the fallback.

## Structured question

`ask_user_question`: like Claude Code's, but the pick-several flag is `multi_select` and there is no `header`. Up to 4 questions per call, 2–4 options each; options take `label`, `description`, and `preview`.
