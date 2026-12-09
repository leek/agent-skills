---
name: improve-codebase-architecture
description: Scan a codebase for deepening opportunities, present them as a visual HTML report, then grill through whichever one you pick.
disable-model-invocation: true
---

# Improve Codebase Architecture

Surface architectural friction and propose **deepening opportunities**: refactors that turn shallow modules into deep ones. The aim is testability and AI-navigability.

This command is _informed_ by the project's domain model and built on a shared design vocabulary:

- Run the `/codebase-design` skill for the architecture vocabulary (**module**, **interface**, **depth**, **seam**, **adapter**, **leverage**, **locality**) and its principles (the deletion test, "the interface is the test surface", "one adapter = hypothetical seam, two = real"). Use these terms exactly in every suggestion: don't drift into "component," "service," "API," or "boundary."
- The domain language in `GLOSSARY.md` gives names to good seams; ADRs in `docs/adr/` record decisions this command should not re-litigate.

## Process

### 1. Explore

**Scope before you scan: YAGNI.** Deepening a module pays off by making future changes to it easier, so put extra weight on the parts of the codebase that have recently changed. Decide *where* to look before you look:

- If the user named a direction (a module, a subsystem, a pain point) take it, and skip the inference below.
- Otherwise, walk back a good stretch of the commit history (`git log --oneline`) to find the codebase's hot spots (the files and areas that keep coming up) and let those paths pull your attention first. If the changes are scattered with no clear hot spot, widen the net.

Read the project's domain glossary (`GLOSSARY.md`, or the older `CONTEXT.md`) and any ADRs in the area you're touching first.

Then walk the codebase in a **read-only sub-agent** where the harness has one (in Claude Code with this plugin installed, the Agent tool with `subagent_type=leek-skills:deepening-scout`, which has the codebase-design vocabulary preloaded and remembers what this project already deepened, in files under this repo's `.claude/agent-memory/`; plain Claude Code, `subagent_type=Explore`; other harnesses, dispatch and wait per [harness-tools](../harness-tools/SKILL.md), read-only where offered), so the sweep's file dumps stay out of this context and only the findings come back. Without sub-agents, walk it inline. Don't follow rigid heuristics: explore organically and note where you experience friction:

- Where does understanding one concept require bouncing between many small modules?
- Where are modules **shallow**: interface nearly as complex as the implementation?
- Where have pure functions been extracted just for testability, but the real bugs hide in how they're called (no **locality**)?
- Where do tightly-coupled modules leak across their seams?
- Which parts of the codebase are untested, or hard to test through their current interface?

Apply the **deletion test** to anything you suspect is shallow: would deleting it concentrate complexity, or just move it? A "yes, concentrates" is the signal you want.

### 2. Present candidates as an HTML report

Write a self-contained HTML file outside the repo: the session scratchpad directory if the harness names one, otherwise the OS temp directory. Resolve the temp dir from `$TMPDIR`, falling back to `/tmp` (or `%TEMP%` on Windows), and write to `<dir>/architecture-review-<timestamp>.html` so each run gets a fresh file. Then show it: where the harness can publish a page (in Claude Code, the Artifact tool, after loading the `artifact-design` skill), publish that file as a private page and give the user the link; otherwise open it for the user (`xdg-open <path>` on Linux, `open <path>` on macOS, `start <path>` on Windows) and tell them the absolute path.

The report uses **Tailwind via CDN** for layout and styling, and **Mermaid via CDN** for diagrams where a graph/flow/sequence reliably communicates the structure. Mix Mermaid with hand-crafted CSS/SVG visuals: use Mermaid when relationships are graph-shaped (call graphs, dependencies, sequences), and hand-built divs/SVG when you want something more editorial (mass diagrams, cross-sections, collapse animations). Each candidate gets a **before/after visualisation**. Be visual.

For each candidate, render a card with:

- **Files**: which files/modules are involved
- **Problem**: why the current architecture is causing friction
- **Solution**: plain English description of what would change
- **Benefits**: explained in terms of locality and leverage, and how tests would improve
- **Before / After diagram**: side-by-side, custom-drawn, illustrating the shallowness and the deepening
- **Recommendation strength**: one of `Strong`, `Worth exploring`, `Speculative`, rendered as a badge

End the report with a **Top recommendation** section: which candidate you'd tackle first and why.

**Use GLOSSARY.md vocabulary for the domain, and the `/codebase-design` vocabulary for the architecture.** If `GLOSSARY.md` defines "Order," talk about "the Order intake module", not "the FooBarHandler," and not "the Order service."

**ADR conflicts**: if a candidate contradicts an existing ADR, only surface it when the friction is real enough to warrant revisiting the ADR. Mark it clearly in the card (e.g. a warning callout: _"contradicts ADR-0007, but worth reopening because…"_). Don't list every theoretical refactor an ADR forbids.

See [HTML-REPORT.md](HTML-REPORT.md) for the full HTML scaffold, diagram patterns, and styling guidance.

Leave interfaces out of the report: a candidate's interface comes out of step 3's grilling, after the user picks it. Once the report is up, ask the user which candidate to explore (a structured question ([harness-tools](../harness-tools/SKILL.md)): the top recommendation first and marked recommended, then the next strongest up to 4 options, each option's comparison an ASCII before/after sketch of that candidate's shape, and "Other" reaching the rest; otherwise ask in chat: "Which of these would you like to explore?").

**Leave the rest as leads.** The HTML report lives in a temporary folder, so a candidate the user does not pick is lost with it. Once the user picks, write each other `Strong` or `Worth exploring` candidate to `sweep`'s audit inbox, in the format its [Findings outside this issue](../sweep/SKILL.md#3-isolate-fix-verify) paragraph gives, with the candidate's files, problem, and solution as the finding. Skip `Speculative` ones, and name each file you wrote in chat.

### 3. Grilling loop

Once the user picks a candidate, run the `/grilling` skill to walk the decision tree with them: constraints, dependencies, the shape of the deepened module, what sits behind the seam, what tests survive.

Side effects happen inline as decisions crystallize: run the `/domain-modeling` skill to keep the domain model current as you go:

- **Naming a deepened module after a concept not in `GLOSSARY.md`?** Add the term to `GLOSSARY.md`. Create the file lazily if it doesn't exist.
- **Sharpening a fuzzy term during the conversation?** Update `GLOSSARY.md` right there.
- **User rejects the candidate with a load-bearing reason?** Offer an ADR, framed as: _"Want me to record this as an ADR so future architecture reviews don't re-suggest it?"_ Only offer when the reason would actually be needed by a future explorer to avoid re-suggesting the same thing, skip ephemeral reasons ("not worth it right now") and self-evident ones.
- **Want to explore alternative interfaces for the deepened module?** Run the `/codebase-design` skill and use its design-it-twice parallel sub-agent pattern.

### 4. Hand off

When the grill settles the deepened module, the target is concrete enough to build. Route it:

- **A refactor that fits one branch** → `/architecture-satisfaction <the settled target>`: it refactors toward that target in reviewed checkpoints.
- **A refactor that spans several tickets** → `/to-spec`, which records the grill's decisions as a spec.

The `Strong` and `Worth exploring` candidates the user did not pick are already in the audit inbox (step 2's **Leave the rest as leads**), so a later `/sweep` can take them.
