---
name: to-tickets
description: Break a spec into tracer-bullet vertical-slice tickets with explicit blocking edges, settle the build's open decisions, and save one markdown file per ticket beside the spec. Use when the user asks to break a spec or map into tickets.
argument-hint: "[spec path or wayfinder map] (defaults to the conversation)"
---

# To Tickets

Break one spec into **tickets**: tracer-bullet vertical slices, each declaring the tickets that **block** it. A ticket is one session of build work, and it is the smallest unit the pipeline tracks.

Pipeline position: `wayfinder` (decide) → `to-spec` (write the spec) → **`to-tickets`** (break it into tickets) → `implement` (build one ticket per session).

## Process

### 1. Gather context

Work from whatever is already in the conversation. If the user passes a reference (a spec path, or a `wayfinder` **map** when the effort skips the spec) fetch it and read its full body and comments. On a map, the source is the map plus every closed decision ticket's `## Resolution`.

### 2. Explore the codebase when applicable

Read and refresh [Shared exploration](../wayfinder/references/exploration.md) first; put the evidence headings each ticket needs in its Parent context. Explore changed areas and gaps rather than rediscovering verified facts.

When the work targets an existing codebase and you haven't already explored it, inspect the current state. Ticket titles and descriptions use the project's domain vocabulary (`GLOSSARY.md`, or the older `CONTEXT.md`, if present) and respect ADRs in the area. For greenfield or non-code work, continue from the gathered context.

Look for opportunities to **prefactor**: restructure first so the feature lands cleanly. "Make the change easy, then make the easy change." Prefactors become the first tickets.

### 3. Draft the tickets

Cut the spec into **tracer bullet** tickets:

- Each ticket cuts a narrow but complete path through every layer it needs: for a typical Laravel feature: migration → model/factory → behavior (controller / FormRequest / action / job / Livewire / Filament) → route → feature test. Vertical, never a horizontal slice of one layer ("all migrations", "all the tests").
- A completed ticket is demoable or verifiable on its own; a route you can hit, a command you can run, a test you can watch pass.
- Each ticket is sized to fit one fresh agent session.
- When a spec exists, each ticket points to the parent's **Build Contract** and only the additional spec headings it needs; those heading links route progressive context, they do not restate the spec. On the spec-less path there is no Build Contract to link: carry the decisions the ticket needs inline instead.
- Prefactoring tickets come first.

Give each ticket its **blocking edges**: the tickets that must complete before it can start. A ticket with no blockers can start immediately.

List the **files** each ticket expects to create or edit, from step 2's exploration. Every path is resolved, never guessed: an edited file must exist (`git ls-files <path>`), and a new file sits beside its nearest sibling of the same kind (`rg --files | rg '<SiblingName>'`), so a new test follows where the repo's existing tests for that layer live. Never publish a `(verify path)` placeholder: look it up now. List the existing test files the ticket will edit too (a test whose expectations its change breaks, a fixture it rewrites), not only its new ones: an undeclared test-file overlap with a parallel ticket surfaces only as a failed merge. Two tickets with no edge between them that edit the same file in `## Files` conflict when built in parallel, so `implement-spec` and `autopilot` build them one after the other; the list is how they know. Put append-only shared registration paths (a route, a provider binding, a translation key, a config or menu entry) under `## Shared registrations` instead when the ticket only adds an independent entry—parallel workers share those and resolve additive conflicts at merge. Keep any non-additive edit to a shared file under `## Files`.

**Wide refactors are the exception to vertical slicing.** A wide refactor is one mechanical change (rename a column, retype a shared value object) whose blast radius fans across the codebase so no vertical slice can land green. When the work holds one, read [`references/wide-refactor.md`](references/wide-refactor.md) and sequence it as **expand–contract** (expand, migrate in batches, contract) the way that file says.

**Close every breakdown with a delivery ticket.** The last ticket, blocked by all the others, traces each spec requirement to a ticket and lists the before-merge checks and the after-deploy steps (commands, backfills, flags, smoke checks). A requirement it cannot trace is a gap: add a ticket for it. Draft it per [DELIVERY-TICKET.md](DELIVERY-TICKET.md). On a wide refactor, the integrate-and-verify ticket is this ticket.

Before the decision sweep, apply [Build schedule](references/build-schedule.md): reduce incidental shared-file bottlenecks where justified, land shared seams first and shard mechanical rewrites, estimate each ticket's Work, and record the critical path and first wave in the delivery ticket. Keep semantic dependencies and complete vertical slices.

### 4. Settle the build's open decisions

**Granularity, blocking edges, and the axis you cut along are yours to settle.** Step 3's rules decide them, so don't run a review round on each: `grilling`'s **What still earns a question** keeps mechanical judgment off the user's plate.

Questions a builder would otherwise raise mid-build belong here, while nothing is waiting on them. Run one read-only subagent (a domain-expert agent type when the harness offers one for the spec's domain) over the spec, the drafted breakdown, and the effort's `decisions/` and `research/`: you wrote the breakdown, so the gaps you assumed away are invisible to you, and a reader new to it sees them. Its brief: list every choice the build will have to make that these documents leave open, each with the tickets it touches, the line that leaves it open, and a recommended answer. Settled choices and pure implementation detail are not open decisions.

Ask them as structured questions ([harness-tools](../harness-tools/SKILL.md)) in batches of up to 4, recommended answer first (otherwise one message in chat), and fold each answer into the tickets it touches. When the sweep finds nothing open, say so. This is the effort's last decision pass: `implement-spec` skips its own sweep while no later commit changes the spec or tickets.

### 5. Publish

Present the finished breakdown as a numbered list: per ticket: **Title**, **Blocked by**, **What it delivers** (the end-to-end behavior it makes work). Then publish without asking: until a build claims a ticket, the user adjusts the published files, or asks you to, as cheaply as a draft.

Write one markdown file per ticket into `.scratch/<slug>/tickets/` (the `tickets/` directory **beside the spec**, created with `mkdir -p` before the first write): there is no external tracker. Read the layout from `.agents/issue-tracker.md` (written by `/setup`) when the repo has one (`docs/agents/issue-tracker.md` is the legacy path); suggest running `/setup` once to make the paths durable. Set each ticket's `status` to `ready-for-agent`, or the AFK-ready role string from `.agents/triage-labels.md` when that mapping differs.

Publish in dependency order (**blockers first**) so each ticket's edges reference real identifiers. Publish idempotently: before writing, read what `tickets/` already holds (`bash <this-skill-dir>/../setup/scripts/ticket.sh frontier <slug> --kind tickets` lists each ticket with its state and claim; `<this-skill-dir>` is this skill's directory, and `ticket.sh` below is this script), if this spec was already broken down, don't mint a second set. A re-run fills gaps a failed mid-loop run left behind, or brings the tickets in line with an in-place spec revision: edit each open, unclaimed ticket whose text the revision changes, add tickets for what it introduces, and name each edit and addition in the report (a claimed or closed ticket the revision invalidates gets a new ticket instead). A new ticket takes the delivery ticket's number, and the delivery ticket moves to the next free one (`git mv` its file and update its `# <NN>` heading), so it stays the highest. A re-run adds each new ticket to the delivery ticket's `blocked-by` and its lists, sets it back to `ready-for-agent` when it was `closed` (`ticket.sh set-status <path> ready-for-agent`; a `ready-for-human` one keeps its after-deploy hold, and its new blockers keep it waiting), and adds a delivery ticket when an older breakdown has none.

Write step 4's answers to `decisions/` as one closed decision ticket titled **Build decisions**, per the tracker's format (`type: grilling`, `status: closed`, numbered after the existing decisions, the answers under `## Resolution`, or `None open` when the sweep found nothing), so every file there stays a decision ticket and `implement-spec` can tell the sweep ran.

Leave the parent spec open and unedited: its completion is derived from its tickets, never written onto it. Invoked directly on a spec-less map, close it with `ticket.sh set-status .scratch/<slug>/map.md closed`: `to-tickets` is then the handoff that ends the map. Invoked on a spec, leave the already-closed map alone.

First run `ticket.sh lint <slug> --fix`, which quotes the titles itself, and fix every entry left in its `errors` (statuses, blockers, the delivery ticket's place) until `ok` is true. Then commit the tickets where the spec is committed, so `implement` finds both in one place: run `bash <this-skill-dir>/../to-spec/scripts/publish-spec.sh <slug> -m "docs(scratch): <slug> tickets"`, with `--own <sha>` for each commit this session made on this branch (the spec's, when this session wrote it). It commits on `docs/<slug>-spec` when that branch exists or `HEAD` carries another session's commits, otherwise on the current branch, so tickets never ride along on an unrelated branch. `implement` carries a committed but unpushed effort directory onto its PR branch; an uncommitted one it cannot reach from a worktree.

## Ticket template

When writing a build ticket, read and use the canonical [Build ticket template](references/build-ticket.md), including Files, Scheduling, and progressive context links. The delivery ticket uses [DELIVERY-TICKET.md](DELIVERY-TICKET.md).

When the spec sequences deploys (expand/migrate/contract, "ship A, deploy, then B", a command that must exist in production before the enforcement that calls it), set `deploy-gate: true` on every ticket that must be live before its dependents are built. Blockers alone do not express this: a worker can close ticket A and start ticket B on the same branch, collapsing three deploys into one PR. `autopilot` builds up to a deploy-gate ticket, delivers that, and stops with `needs_input` before its dependents; a human session should likewise commit, deploy, and only then pick up the dependents.

Every gate ends a build run, so tell the user what the gates cost before a build claims anything. After `ticket.sh lint` passes, read `ticket.sh frontier <slug>`'s `gates`, and when `open` is above 0 report one line: `<open> deploy gates, at least <deploys_left> deploys (<chain>)`. When `deploys_left` is above 3, name beside it which gates wait on production data (a backfill, a one-time operation, a parity check) and which only keep areas apart, so the user can ask to merge the second kind.

Files are numbered from `01` in topological order: every blocker has a lower number than the ticket it blocks. Numbers order dependencies; they do not serialize independent tickets.

## After publishing

Work the **frontier** (any ticket whose blockers are all done) with `implement`, one ticket per run, or build the whole graph in parallel with `implement-spec`. Unblocked, unclaimed tickets can run in parallel in the same checkout. `implement` claims each ticket before building (the tracker's Claim operation: `status: in-progress` and a session-unique `claimed-by`), so a second session skips work already in progress instead of colliding with it.

## When you're done

Print the end-of-session block using the frame in [`wayfinder/references/pipeline-end-block.md`](../wayfinder/references/pipeline-end-block.md). Its `Pipeline:` and `Done:` lines here are `Pipeline: decide → spec → **tickets** → build   (3 of 4)` and `Done: <how many tickets, how many on the frontier, with refs>`, counted by `ticket.sh frontier <slug>`. Its **Open** line is one entry for the tickets to build (their count and directory), plus any decision step 4 left unanswered.

Stage-specific **Next** conditions (only those that apply, most likely first):

- **Tickets published with a frontier** → `/implement <frontier ticket>`, one ticket per run; parallelize only independent frontier tickets
- **The user wants the whole spec built in one go** → `/implement <spec path> all` (one branch, a worktree when asked, one PR or a stack of PRs)
- **The frontier is wide and the user wants it fast** → `/implement-spec <spec path>` (parallel implementers, one integration branch, one PR or a stack of PRs)
- **Every ticket is blocked by another that is still open** → `/implement <that blocker>` first; name it
- **A ticket turned out to be a decision, not a build** → `/grill-me` on it (or `/wayfinder` if there are several)
- **Cutting the tickets exposed a gap the spec never settled** → `/grill-me` on the gap, then re-run `/to-spec`
- **Stopped before publishing** → say which tickets exist, which are drafted only, and which blocking edges are unwired
