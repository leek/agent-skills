# Claude Code

The moves, their fallbacks, and the rules for every sub-agent are in [../SKILL.md](../SKILL.md). Tool names rechecked 2026-12-06 against Claude Code 2.1.337: the tools reference, and a headless init (`--safe-mode`) whose subagent tool is `Task`. Permission rules still match `Agent`. The wake counts below are from 2.1.291–2.1.325 session logs (a named sub-agent got 0 of 266 wakes from its own background command, an unnamed one 175 of 230).

- **Typed agents** `leek-skills:<name>` load from this plugin's `agents/` when the plugin is installed. An install from `npx skills` alone has none.
- **Model tier:** `model` (`haiku`, `sonnet`, `opus`).

## Dispatch and wait

`Task` in the foreground. The tools reference calls this tool `Agent`.

## Dispatch in the background

`Task` with `run_in_background: true` where offered (sub-agents may already default to the background), and **no `name`**: a named sub-agent becomes a teammate, and a teammate is never woken by its own background command, so it sleeps until you message it. Keep the `agentId` its result returns, and put the skill's label first in `description` (`<slug>--<NN> build`). Each completion notification wakes you; end the turn while you wait, and never poll.

The interim notice that an unnamed agent "is waiting on its own background work" gets no reply: end the turn without text. The harness resumes it when that work ends.

## Follow up

`SendMessage` to its `agentId` (or its `name`, for one started with a name).

## Stop

`TaskStop` with its `agentId` or task id.

## Waiting on a background shell command

Bash with `run_in_background: true`; the harness wakes you when it exits. A `Monitor` watch lasts 5 minutes by default and 30 at most (10 in a one-prompt `-p` run), so a longer idle watch is a background Bash command. A periodic check is `CronCreate` (one-shot or recurring, this session only). `ScheduleWakeup` only picks the next time of a `/loop`, or stops one with `stop: true`.

## Structured question

`AskUserQuestion`: up to 4 questions per call, 2–4 options each. Each question has a `header` (12 characters at most); each option a `label` and a `description`. `multiSelect: true` for a pick-several question. The terminal dropped option previews in 2.1.339 and refuses a call that carries one (`Only an option's label and description are shown here, not previews`), so place a comparison by the no-`preview` rule in [SKILL.md](../SKILL.md). Where the schema does list `preview`, it is for single-select questions only.
