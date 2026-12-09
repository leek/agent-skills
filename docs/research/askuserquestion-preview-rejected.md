# Why AskUserQuestion rejects `preview`

Question: why does Claude Code sometimes reject the `preview` field on `AskUserQuestion` options? Is it bad formatting or syntax?

## Answer

Neither. Claude Code 2.1.339 removed option previews from the terminal, and the tool now refuses any terminal call that carries one. It looked intermittent because sessions on older versions still accepted it.

## Evidence

- Official changelog, 2.1.339: "Removed option previews and the "Chat about this" row from Claude's questions in the terminal" ([CHANGELOG.md](https://github.com/anthropics/claude-code/blob/main/CHANGELOG.md)).
- Installed builds: the refusal text (`Only an option's label and description are shown here, not previews`) is in the 2.1.339 and 2.1.340 binaries and absent from 2.1.336 and 2.1.337.
- Local session logs: previews were accepted through 2.1.337. All 6 preview calls logged on 2.1.339 and 2.1.340 were refused (4 and 2), from 2026-12-07 to 2026-12-09. All 6 had string previews on single-select questions, the same shape earlier versions accepted.

## Real formatting errors are different

The binary has separate messages for bad content, which apply when an SDK host sets `previewFormat: "html"`: previews must contain HTML, must be a fragment rather than a full document, and must not contain `<script>` or `<style>`.

## Where previews still exist

- Agent SDK (TypeScript): the host opts in with `toolConfig.askUserQuestion.previewFormat` set to `"markdown"` or `"html"`. Unset, the field is absent ([user-input docs](https://code.claude.com/docs/en/agent-sdk/user-input)).
- VS Code: an earlier changelog entry added previews to question cards. The 2.1.339 removal names only the terminal. Not tested here.

No terminal setting to bring previews back was found in the changelog or the docs read. The compiled gate itself was not decompiled.

## What this means for the skills

In the terminal the refusal is permanent, so a skill that asks for `preview` costs a failed call every time. The refusal text itself says where the comparison goes: in the reply or in the descriptions.
