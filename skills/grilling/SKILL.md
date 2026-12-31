---
name: grilling
description: Interview the user one decision at a time until reaching shared understanding, resolving each branch of the decision tree with recommended options and trade-offs. Use when a plan, design, or idea needs its soft spots found and forced into the open, or when another skill needs the interview protocol.
user-invocable: false
---

# Grilling

Interview the user about a plan, design, product idea, implementation approach, or architectural choice until there is shared understanding: relentless on the decisions that genuinely need them, silent on the ones you can settle yourself. **Do not act on the plan until the user confirms shared understanding has been reached.**

Walk the decision tree one branch at a time. Resolve dependencies between decisions in order. The **frontier** is every open decision whose prerequisites are already settled; the questions that can be asked now without guessing at answers not yet given. For each question, provide a recommended answer and concrete alternatives with trade-offs.

Finding facts is never the user's job. If a question can be answered by exploring the environment (codebase, files, docs, tools, or current implementation) inspect that context instead of asking. When a fact needs real reading, resolve it through the `research` skill's dispatch rules (its sub-agent must complete inside this session), mark the branch deferred, and keep interviewing the rest of the frontier.

For codebase exploration, read and maintain the effort's evidence record per [Shared exploration](../wayfinder/references/exploration.md). Reuse verified findings across the planning handoff; decisions still belong in the ledger.

## Core Loop

1. Identify the next unresolved decision that matters.
2. Try to settle it yourself: walk the ladder in **Settle it yourself first**. If any rung settles it, record the decision and move on without asking.
3. Ask **exactly one question at a time**. Asking multiple questions at once is bewildering.
4. Lead with the recommended option and explain the trade-off for every option.
5. After the user answers, update the decision ledger and infer any downstream decisions that answer implies.
6. Continue until the plan is resolved, the user stops the grill, or the remaining uncertainty cannot be resolved without external information.

## Settle it yourself first

The user's attention is the scarcest thing in the session, so a question has to earn its place: the answer must change the work *and* nothing cheaper may settle it. Before asking anything, walk this ladder and stop at the first rung that settles the decision.

1. **Context**: codebase conventions, an existing implementation of the same shape, project docs, the ledger, the effort's standing notes. Match what is already there rather than asking which way to do it. Before the first question, search the earlier decisions on the topic: grep `.scratch/*/decisions/`, `docs/` (ADRs and research included) and the effort's spec for its key nouns. A choice the user already made there is settled; cite the file instead of asking again.
2. **Established practice**: the conventional answer for this stack, framework, or domain. Where the ecosystem has already settled a question, take the settled answer; never make the user re-derive it.
3. **Default bias**: where practice is silent or genuinely split, take the option that is more reusable, more configurable, and less duplicated, and that avoids the smells in the `code-smells-audit` skill's index. That catalog cuts both ways: Speculative Generality is a smell too, so configurable means the seam exists, not that it is built for an imagined future.

Only a decision that survives all three rungs is a question.

**Trace the existing feature first.** Before the first question about a feature, read the code that does the nearest thing today, end to end: its entry point, its models and settings, and what it already decides (roles, order, permissions, notifications). Open the session with that trace in two or three sentences: what already exists, and the exact gap the request leaves. Ask only about the gap. When the topic has no code yet, say that instead.

## What still earns a question

Ask only about what the user's own context can settle:

- **Product and scope**: what the thing should do, for whom, and what is deliberately out.
- **Domain semantics**: what a term means here, and which concept owns a behavior.
- **Constraint-bound trade-offs**: choices hanging on their budget, timeline, team, or existing infrastructure.
- **Hard-to-reverse commitments**: data migrations, public interface shape, third-party lock-in.
- **Genuine forks**: two reasonable readings of the request that lead to materially different work.
- **ADR conflicts**: a choice that contradicts a recorded ADR. Name the ADR in the framing and quote the sentence of it that conflicts; a paraphrase of what an ADR forbids is not evidence, and a misread one sends the user to correct you instead of deciding.

Everything else is yours to decide. Framework idiom, file layout, interface naming, test structure, error-handling shape, where a helper lives, a library choice with an obvious ecosystem default: settle these and keep moving.

## Record every default

A decision settled without asking still lands in the ledger as `implied`, carrying the rung that settled it and a one-line why. The closing summary lists them under **Defaults applied**, one line each, so the user can overturn any of them with a word. An unasked question is the point; a hidden decision is the failure mode.

## Decision Ledger

Maintain a running internal ledger:

- `settled`: decisions the user explicitly chose.
- `implied`: decisions that follow from earlier answers, plus every default you settled off the ladder, tag which rung settled it.
- `open`: branches still worth asking about.
- `deferred`: questions blocked by missing context, a pending fact lookup, external constraints, or user choice.
- `dismissed`: items the user ruled out or told you to drop. They stay silent for the rest of the session: no question, summary, risk list, or hand-off names them again.

Before asking anything, check the ledger. Never re-ask a resolved or implied branch. When a deferred fact resolves, move its downstream branches back to `open`.

## Frame the problem, then ask

A bare question is unanswerable: the user has to reconstruct what you were looking at before they can choose. Put two or three short sentences in front of it:

1. **What you found**: the concrete thing in the code, spec, or plan that forced the decision.
2. **Why it needs them**: which rung of the ladder failed, and what goes wrong if you guess.
3. **What the answer costs**: the consequence that follows the choice, not a restatement of the choice.

If you cannot state the situation plainly, you do not yet understand the decision well enough to ask about it.

## Write it in Simplified Technical English

Every word the user reads (the framing, the question, the option labels and descriptions) follows the writing rules of **ASD-STE100 Simplified Technical English**. The target is a decision the user understands on one read, with no jargon to decode and no term they must look up.

- **Short sentences**: 20 words maximum in an instruction, 25 in a description. Never drop the article, subject, or verb to make the count; rewrite the sentence instead.
- **One topic per paragraph**, 6 sentences maximum.
- **Active voice, and name the actor.** "The job retries the payment", not "the payment is retried".
- **One word, one meaning.** Choose a term and keep it for the whole session. Never alternate between `ticket` and `issue`, or `seam` and `boundary`.
- **No noun stack longer than 3 words.** "User account deletion confirmation screen" becomes "the screen that confirms account deletion".
- **Plain words around exact names.** Technical names stay exact (a class, a package, a framework, a domain term from `GLOSSARY.md`) because a plainer word would lose the precision. Everything around them is plain English, and a load-bearing name gets a gloss on first use: "a seam (the place a test calls the code)".
- **No abbreviation the user has not used first**, and no idiom, metaphor, or figure of speech.

These rules govern the text shown to the user. They do not govern the code, the spec, or any artifact; those keep the project's own vocabulary.

## Asking the question

Where the harness has a structured question tool ([harness-tools](../harness-tools/SKILL.md)), use it: decisions become click-to-answer. These rules are for Claude Code's `AskUserQuestion`; for another harness's tool, keep what it supports and follow its limits in that file:

- One question per call.
- 2–4 options, every one real: no filler choices, no explicit `Other` (the tool provides free-form input).
- Recommended option first, label suffixed ` (Recommended)`, labels 1–5 words, `header` ≤ 12 characters.
- Describe what each option commits the project to, not just what it is.
- `multiSelect: true` only when options legitimately stack.
- When the options are artifacts to compare side by side (a signature, a schema, a payload, a screen layout), make each one's snippet or ASCII mockup that option's **comparison**, on a single-select question. `harness-tools` says where your tool shows it.

Without one of these tools, ask the same shape in chat (numbered options, recommendation first, trade-off per line, and under each option its comparison in a fenced block) and wait for the answer. Never print fake tool JSON.

A rejected or dismissed question remains unanswered. If delivery failed, use the waiting or chat fallback in [harness-tools](../harness-tools/SKILL.md). If the user says the question is unclear, ask it again with the situation first, fewer terms, and each option stated as what will happen. Keep the decision open until the user answers or explicitly delegates the choice.

## Stop Conditions

Stop when:

- The user says to stop.
- The user confirms shared understanding: the only exit that permits acting on the plan.
- Remaining branches depend on information outside the current context.

A request for a summary, PRD, or implementation plan is a request to *record* the settled decisions, not permission to resolve open branches by yourself.

Before the plan resolves, sweep the branches grills skip. Each one has forced a rebuild after the build:

- **Trigger**: does the behavior run automatically, or does a person start it? Where in the UI do they see and drive it?
- **Ownership**: who creates, edits, and removes each new entity, and on which screen?
- **Display**: for an integration, which returned fields the product shows and which it drops, and their order of importance on the screen. Offer competing layouts as ASCII mockups, each one its option's comparison (see **Asking the question**).
- **Failure**: what the user sees when a dependency fails or returns partial data.

Settle each off the ladder or ask.

Before ending, settle or explicitly abandon every `deferred` branch; no fact lookup may still be running, and no task ID belongs in any summary or hand-off text (a task handle dies with the session).

## Record the ledger

A grill's decisions must outlive the conversation. Before the closing summary, write the ledger to the tracker as one open decision record, whether or not the user confirmed the plan:

- **Where**: `.scratch/<slug>/decisions/<NN>-<short-name>.md`, in the effort's directory, numbered after the decisions already there. With no effort directory yet, pick a short slug and create `.scratch/<slug>/decisions/`.
- **Format**: the tracker's decision ticket (`.agents/issue-tracker.md`, else the `setup` skill's [`issue-tracker.md`](../setup/issue-tracker.md)): frontmatter `title` in double quotes, `type: grilling`, `status: open`, empty `claimed-by`, `blocked-by: []`. The body holds `## Question` (what the grill was about), then `## Settled`, `## Defaults applied`, `## Open`, `## Deferred`, and `## Unresolved risks`, one line per item; leave out an empty section.
- **Not confirmed**: when the user has not confirmed shared understanding, the first body line says `Not yet confirmed by the user.`
- **No tracker**: where the repo has no `.scratch/` tracker, or `git check-ignore -q .scratch/` holds, say so, and print the full ledger in the summary.

A grill that `wayfinder` runs writes no record of its own: the map, its tickets, and each ticket's Resolve operation hold it.

End with a compact summary of settled decisions, the **Defaults applied** block, unresolved risks, and the record's path. When invoked directly (not from another skill), also print the routing block from `grill-me`: only the outermost skill prints one.
