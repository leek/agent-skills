---
name: handoff
description: Compact the current conversation into a handoff document for another agent to pick up.
argument-hint: "What will the next session be used for?"
disable-model-invocation: true
---

# Handoff

Write a handoff document summarising the current conversation so a fresh agent can continue the work. Save to the temporary directory of the user's OS (`$TMPDIR`, else `/tmp`; `%TEMP%` on Windows) - not the current workspace. Two exceptions put it in the repo instead: the user names a location, or the repo already keeps handoff documents (search for `HANDOFF.md` or a handoffs folder first); then write it there and link it from the existing index.

Start the document with the date and time you wrote it, and tell the next agent that every claim was true then but may have moved on: check any state (branches, PRs, issues, tickets) before acting on it.

Include a "suggested skills" section in the document. Name each skill exactly as this collection names it, so the next agent can invoke it directly: read the names off the installed skills rather than from memory, and flag any that are user-invoked, since the next agent cannot start those itself.

Do not duplicate content already captured in other artifacts (specs, plans, ADRs, issues, commits, diffs). Reference them by path or URL instead.

Redact any sensitive information, such as API keys, passwords, or personally identifiable information.

If the user passed arguments, treat them as a description of what the next session will focus on and tailor the doc accordingly.
