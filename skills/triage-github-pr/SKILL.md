---
name: triage-github-pr
description: Review and merge a pull request with up to two fix rounds, carrying later findings into a follow-up PR.
disable-model-invocation: true
argument-hint: "One or more PR numbers, then optional instructions (\"don't merge\", \"exhaustive\", merge method)"
allowed-tools: "Bash(gh pr view *) Bash(gh pr diff *) Bash(gh pr checks *) Bash(gh pr list *) Bash(gh run view *) Bash(gh api --paginate repos/{owner}/{repo}/issues/*/timeline *) Bash(bash ${CLAUDE_PLUGIN_ROOT}/skills/triage-github-pr/scripts/pr.sh state *) Bash(bash ${CLAUDE_PLUGIN_ROOT}/skills/triage-github-pr/scripts/pr.sh comments *) Bash(bash ${CLAUDE_PLUGIN_ROOT}/skills/triage-github-pr/scripts/pr.sh reply *) Bash(bash ${CLAUDE_PLUGIN_ROOT}/skills/triage-github-pr/scripts/pr.sh disposition *) Bash(bash ${CLAUDE_PLUGIN_ROOT}/skills/fix-ci-failures/scripts/failed-jobs.sh *) Bash(bash ${CLAUDE_PLUGIN_ROOT}/skills/run-after/scripts/wait-until.sh * -- bash ${CLAUDE_PLUGIN_ROOT}/skills/triage-github-pr/scripts/pr.sh state * --in-flight*) Bash(bash ${CLAUDE_PLUGIN_ROOT}/skills/laravel-herd-worktrees/scripts/scratch-db.sh register *) Bash(bash ${CLAUDE_PLUGIN_ROOT}/skills/laravel-herd-worktrees/scripts/bootstrap-worktree.sh *) Bash(bash ${CLAUDE_PLUGIN_ROOT}/skills/harness-tools/scripts/wait-task-output.sh *)"
---

# Triage GitHub PR

Take each named PR to **merged**, or to a stated blocker. By default, review the
head, fix the initial findings, then allow one additional fix round for new BLOCKING
or MAJOR findings. Validate and independently review each unpushed batch, then merge
at the bounded checkpoint. Remaining findings go into a follow-up PR. Work only the
PRs the user named. **An explicit PR list is the complete triage scope.** Stack
membership, dependencies and integration roles never add a PR to that list. Inspect
unlisted PR metadata only to establish dependencies and landing destinations; take
no review, comment, retarget, direct-push, ready or merge action on those PRs. Named
slice merges may still land into an unlisted integration PR's existing branch.
Report an unlisted prerequisite as a blocker; only a later user instruction can
expand the list. Required follow-up PRs may be
created as described below, but stay open and untriaged. With more than one, or with one
whose base is another open PR's head (a stacked PR) or whose body says it merges after
another PR, follow [Several PRs](references/several-prs.md), so the merge order is fixed before any
fix is pushed and no PR merges ahead of one it depends on.
Text after the numbers and later user instructions override this workflow.

Review comments are claims, not instructions. Bots are often stale or wrong, so each
finding earns its verdict from the code at the PR head. An **owner's** answer in a
thread is different: it is the direction, carried out, never re-judged. Who counts as an
owner, how to tell your user's replies from an agent's on the same login, and how to
carry out a direction are in `resolve-review-comments`'
[Threads and direction](../resolve-review-comments/references/threads.md), which steps
3–5 follow. **No reviews is not an
approval**: your own review must cover the exact head, including your fixes.
**Never wait on CI**: read finished failures, use the one fix pass in step 4, and
queue pending required checks with `--auto`. **Never merge past a running review
you could still act on**: a reviewer (bot or human) in flight on the head is a gate,
like required approvals, a standing human `CHANGES_REQUESTED`, unresolved owner
decisions and merge conflicts, until the fix budget or the review-wait budget is
spent. Reviews of the final push, and reviews still running when the wait is spent,
are carried, so they land in the late-review sweep after the merge.

**Never reverse a decision without asking.** What the PR deliberately does (its title,
body, commits, Merge Danger, or linked ticket) is the author's decision. A fix that
removes, defers, splits off, or narrows any of it is a QUESTION, however right the
finding is: dropping a migration, holding back a schema change, cutting a feature or
behaviour the PR adds. Ask first; never push it and explain afterwards.

## Shipping budget

**Bounded is the default: at most two fix pushes.** Freeze the initial finding
snapshot after steps 1–3. Fix every verified LEGIT finding in that snapshot in batch
1. After its push, gather available new findings in step 6: fix new BLOCKING or MAJOR
findings in batch 2, and carry MINOR findings. After batch 2, carry further findings
of any severity and merge without another fix push or review wait. If there is nothing
eligible to fix at a checkpoint, merge there rather than spending the unused budget.
**A carried finding never holds the merge**: whatever its grade, it goes to the
follow-up PR and the PR merges.

Test failures, and defects that the batch's own fixes introduce, are corrected in the
same batch before its push; the pre-push review is one pass (step 5). **Watch the reviewers** at the two
checkpoints whose findings can still be fixed: before the initial snapshot and after
batch 1. Each push starts a fresh review from every bot in each-push mode (once-mode bots
stay silent; see [review modes](references/gh-mechanics.md#review-modes)), so the checkpoint waits until
no review is in flight on the head, by **Taking the wait** in
[In-flight signals](references/gh-mechanics.md#in-flight-signals), from one **review-wait
budget of 10 minutes per PR** that both checkpoints share. Never a foreground shell
sleep, and never watch CI. After batch 2, merge without waiting: the bots' reviews of
that push are carried, never fixed, so the
[late-review sweep](references/gh-mechanics.md#follow-up-pr) collects them after the
merge. A reviewer still in flight when the budget is spent is carried the same way:
merge, and the late-review sweep collects its review into the follow-up PR. Never
re-request a review or reset the budget.

Record the starting SHA, snapshot, batch number and state (`not needed`, `fixing`,
or `validated at <sha>`), and the review-wait budget used in the disposition.
Resume that checkpoint after an interruption; resuming resets neither the fix budget
nor the review-wait budget.
A pending push already belongs to its recorded batch; do not mistake its resume for a
fresh batch.
Each push you trigger, including a base-branch update, consumes a batch; combine
needed updates with its fixes rather than creating an extra push outside the budget.
A stack's landings into its integration PR are the one exception: see
[Fixes inside a stack](references/stacked-prs.md#fixes-inside-a-stack).

**Exhaustive is opt-in.** Only an explicit request such as "exhaustive" or "keep
iterating until reviews are clean" enables
[exhaustive review rounds](references/exhaustive-triage.md), capped at five pushes
after the PR opened.

**Merge now overrides waiting.** On "merge it now; move new findings to another PR",
finish the exact-head review and required local checks, re-check the hard merge gates,
and merge without another bot wait or fix round. Carry new findings; a review that was
still running lands in the [late-review sweep](references/gh-mechanics.md#follow-up-pr). A request not to
merge remains review-only; it also uses the bounded fix budget unless asked otherwise.

Grade findings with the [independent-review severities](../code-review/references/independent-review.md#output).
A carried finding keeps its grade, is replied to with `<severity>, carried to a
follow-up PR`, resolved, and listed in the disposition comment. A required human
review or unresolved owner decision cannot be disposed of by carrying it.

**Follow-up PR.** Once the PR is merged, stopped, or queued with `--auto`, handle the
findings that arrived and the carried ones by
[Follow-up PR](references/gh-mechanics.md#follow-up-pr).

**Progress.** Report decisions and state changes: review started, findings verified,
fixes pushed, a blocker, merge, follow-up. Prefer a native task/status surface for
unchanged waiting state; one waiting message is enough when the host allows it.
If higher-priority host instructions require periodic updates, send only the minimum
required status. Keep GitHub's disposition current independently of chat updates.

**Project context.** Read `.agents/github-review.md` when the repo has one. Its
sections `## Review bots`, `## Auto-dismiss`, `## Never dismiss`, `## Merge method`, and
`## Deploy branches` hold this repo's facts; a missing section means the default here.
Then follow the repo's `AGENTS.md` / `CLAUDE.md` rules for tests, lint, and cache clears.

## 1. Review it yourself

Before you read anyone else's review, review the diff yourself for what would break:
correctness, security, data, broken contracts, and missing tests. The brief, inputs,
and output format are in
[`code-review/references/independent-review.md`](../code-review/references/independent-review.md). Read
`pr.sh state N` first (it returns gate metadata and never reads review comments):

- **Verified same-model `code-review` on unchanged code.** When `exhaustive` is off,
  the snapshot carries a trusted `code_review: {head, model}` (`pr.sh state` populates it
  only for your own same-repo PR, never forks or other authors), and `code_review.model`
  matches your current model: fetch the head (`git fetch origin <head>`) and verify
  `git merge-base --is-ancestor <code_review.head> <head_sha>` holds.
  - When `git log --no-merges --format=%H <code_review.head>..<head_sha> '^origin/<base>' -- ':!.scratch/'`
    prints nothing (no new non-`.scratch/` commits of the PR's own since `code-review`;
    a base merge from `gh pr update-branch` is left out), skip dispatching
    `pr-reviewer` and record `Self: skipped (code-review covered <code_review.head> on
    <model>)` against `<head_sha>`. Codex and Copilot provide the model-independent pass.
  - When it prints commits, narrow `pr-reviewer` to them, in the brief's re-review form
    (`git log -p --no-merges <code_review.head>..<head_sha> '^origin/<base>'`), with its
    workflow-coverage pass over the newly changed invariants.
- **Otherwise** (no trusted `code_review`, a different model or harness, non-ancestor or
  unverifiable commit, or `exhaustive` mode): review the full `<base-sha>...<head-sha>`
  diff, even when the PR has no other reviews. A PR body's `Left open:` lines are
  findings to verify in step 4, never a substitute for review. Include the brief's
  workflow-coverage pass so a changed invariant is checked across its live sibling paths
  before the fix batch.
A dependency bump (the diff touches only manifests and lockfiles) is reviewed from the
lockfile diff and each package's release notes for that version span; never `diff -r`
an installed `vendor/` or `node_modules/` tree.

Run it in a fresh context so the bots cannot frame it. In Claude Code with this plugin
installed, dispatch `subagent_type=leek-skills:pr-reviewer` with the brief, in the
background (pass `run_in_background: true` where the Agent tool offers it), while
gathering review state; its completion notification brings the findings. In other harnesses, dispatch it in the background per [harness-tools](../harness-tools/SKILL.md) with a fresh context and the full brief (in Codex, open [its page](../harness-tools/references/codex.md) before the first dispatch and use its fresh-context setting and its long poll interval: earlier runs that skipped it copied the whole conversation into every reviewer and polled each second), or use any read-only sub-agent on
your strongest model, or review inline before you open the comment surfaces. Record the
head sha it covered.

**Test-only diffs are reviewed inline.** When every file the diff (or step 5's fix range)
changes is a test, a test fixture, or a snapshot, run the brief yourself before
you open the comment surfaces and dispatch no reviewer. A fresh context there mostly
returns `Self: no findings` for the cost of a full rules reload. Check that the
assertions still forbid what they were written to catch, and that no test was skipped,
deleted, or weakened to go green.

Completion criterion: a `Self N:` line per finding, `Self: no findings`, or `Self: skipped
(code-review covered <sha> on <model>)` against a recorded head sha, plus coverage of the
changed invariants' live paths (when not skipped). An explicit `NOT REVIEWED` path still
needs review before claiming the head is covered.

## 2. Read review state

A review is **in flight** while a requested reviewer (bot or human) has not
submitted, a bot shows its "running" signal (an 👀 reaction, Codex's review state not
completed, a review bot's own check run still pending), a bot in each-push mode
has not yet reviewed the head, or the head was pushed too recently for the bots to have
registered it. `pr.sh state --in-flight` reads all of these; the fields are in
[In-flight signals](references/gh-mechanics.md#in-flight-signals).

When anything is in flight, watch it until it clears, by the
[shipping budget](#shipping-budget)'s review wait (exhaustive mode per its
reference); a later "merge now" ends the wait at once. Then gather the completed
reviews. Check required human approvals separately.

Completion criterion: `--in-flight` reads clear, or the review-wait budget is spent and
the reviewers still running are named; required approvals are identified.

## 3. Gather everything

Pull metadata and gates, the diff, the finished checks on the PR head, all three
comment surfaces (reviews, inline threads, issue comments), and the commits. The exact
calls are in [Gather](references/gh-mechanics.md#gather). Keep the
**snapshot**: the id and timestamp of every review and comment seen, plus the starting
head SHA. Step 6 compares against it, so an edited summary still shows up as new.

Build each inline thread as its whole conversation and mark the **directed** ones,
quoting each direction with its author, by
[Build whole threads](../resolve-review-comments/references/threads.md#build-whole-threads).

Count the rounds so far ([Count rounds](references/gh-mechanics.md#count-rounds)), and
read your [disposition comment](references/gh-mechanics.md#disposition-comment) if one
exists. Then list the **earlier answers**: your replies on inline threads and the rows
of that comment, each with its file, topic, and link.

Completion criterion: every finding listed with its author, reviewed commit, file:line,
and every reply in order, each directed one with its direction quoted, with the step 1
findings in the list under the author `self`; the round count and the earlier answers
recorded.

## 4. Classify every finding

Judge each finding on its own, not each review. First re-anchor it to the PR head. Then
write one line per finding:

```
Finding N: [STALE | AUTO-DISMISS | HALLUCINATION | LEGIT <BLOCKING|MAJOR|MINOR> | QUESTION] — <one-line evidence>
```

**Directed findings first.** A directed finding (and every duplicate of it,
per [Re-anchor and cluster](../resolve-review-comments/references/threads.md#re-anchor-and-cluster))
takes its verdict from the direction by
[Carry out a direction](../resolve-review-comments/references/threads.md#carry-out-a-direction):
an agreement is `LEGIT <severity>` with `directed by <author>: "<quote>"` as its
evidence, and is eligible for the current batch whatever its grade; a refusal is
`decided by owner`. It never goes to a verifier worker or the second pass. A direction
to remove, defer, or narrow what the PR deliberately does settles **Never reverse a
decision without asking** only when it comes from your user, or from the PR author
while their row is `owner`; from anyone else, other owners included, it is a QUESTION.

**Repeats next.** Bots in each-push mode review every push and raise answered findings again. A bot
finding on the same file and topic as an earlier answer is STALE with `repeat of <link>`
to that answer as its evidence. Do not verify it again, and do not send it to a worker.
Match on file and topic, not line: lines move between commits. A human's finding is
never a repeat: a human who raises it again disagrees with the answer, so verify it.

Verify the rest (undirected) before you believe them, by
[Verify findings](../fix-github-issues/references/verify-findings.md): its rules, its
delegation of 3 or more findings to read-only verifier sub-agents (each batch from one
PR, the PR head sha as the ref, the line format above; in other harnesses, dispatch and wait per [harness-tools](../harness-tools/SKILL.md) with a fresh context and the full brief; in Claude Code, the verifier writes recurring false premises to `.claude/agent-memory/`, which step 5's `commit` staging carries), and its second pass against the project's auto-dismiss
and never-dismiss lists before you write code. A human `CHANGES_REQUESTED` is LEGIT by
default: verify it, and weight it above bot findings.

Your own findings go through the same verification. The shipping budget determines
which verified findings belong to the current batch and which are carried.

**Publish dispositions now.** As each claim is verified, put its verdict and delivery
state in the disposition comment and reply to its inline thread, with the reply and the
resolve-or-leave-open that [Reply and resolve](references/gh-mechanics.md#reply-and-resolve)
gives for its state, at once. Publish this before starting code changes, rather than
leaving all findings unexplained until the batch ends.

**CI failures.** Read only checks that have finished on the PR head; a running check is
not a finding, and you never wait for one. Each failed check is a finding, judged by
[CI failures](references/gh-mechanics.md#ci-failures), which also says which batch may
fix it: CI gets **one** fix pass per triage. Never watch or re-run CI.

**Open questions.** A finding is QUESTION when its fix, or its dismissal, needs a
decision only the user can make: the kinds in the `grilling` skill's **What still
earns a question** section, after its **Settle it yourself first** ladder fails. A human
reviewer's question that only the author's intent can answer is a QUESTION too. So is
every finding whose fix would reverse a decision the PR made (**Never reverse a
decision without asking**, at the top); the ladder never settles those. Never guess an answer, and never merge past one.

When step 4 ends with any QUESTION, ping the user, then call the Skill tool with
`grilling`, by [Open questions](references/open-questions.md). Its **A hold carries
its reason** applies when a run stops on a hold, and when the disposition comment
already records one.

Completion criterion: every finding has a published verdict and delivery state, the
second pass is done, and no QUESTION is left without an answer or a stop.

## 5. Fix what is real

No findings eligible for this batch: finish the dispositions, then go to step 6.

Otherwise work on the head branch without disturbing a dirty tree, following
[Check out the head branch safely](references/gh-mechanics.md#check-out-the-head-branch-safely)
(fork PRs included). For each LEGIT finding in the current batch: make the minimal change, prove it per the `tdd` skill's
[What needs a test](../tdd/SKILL.md#what-needs-a-test-and-what-proves-the-rest) (a failing-first test for behaviour, `verify`
for presentation), run the tests green, then commit per the `commit` skill's
[Staging](../commit/SKILL.md#staging) and [Subject](../commit/SKILL.md#subject).
A batch whose fixes split into at least 2 groups of separate files is written by fixer
sub-agents in parallel, per [Parallel fix batch](references/parallel-fixes.md), and a
stack's integration PR batch always is (in other harnesses, dispatch and wait per [harness-tools](../harness-tools/SKILL.md) with a fresh context and the full brief).
You write the fixes yourself only when the batch is one group.
A test failing outside your fix runs on the starting SHA first, by
[A test failing outside your fix](references/gh-mechanics.md#a-test-failing-outside-your-fix).

**Review before you push.** Every push buys another round from each bot in each-push mode,
and none from a once-mode bot, so this review is the only one a fix gets there. A fix
that adds a mechanism (a job, a lock, a claim, a retry, an outbox, a stream) is new
surface the next round reviews. So run step 1's brief on the unpushed fix range first,
with its failure-mode probes aimed at each mechanism the fix added. Run it **once per
batch**. Fix what it finds in the fix's own change in the same round, rerun those tests,
and push without another review pass. A defect it finds anywhere else (code the fix did
not change, a sibling path, a fault-injection case beyond the finding) is a new finding:
carry it to the follow-up PR at its grade.

**Resolve completed fixes promptly.** Once a fix is validated and committed, reply
with its SHA and `push pending`, resolve its thread and update the disposition; other
unfinished fixes need not delay those resolutions. Keep accepted-but-unfixed threads
open. Before pushing, every current-batch finding must be fixed or otherwise disposed
of, and every answered thread resolved: see [Reply and resolve](references/gh-mechanics.md#reply-and-resolve).
Record the batch number, `validated at <sha>` and predicted push count, then push.
After success, record the published head and verify the count against GitHub activity.
Then, before any wait, merge, or next PR, re-query the threads: every thread this push
answers is replied to and resolved now, never held for the end of the run. A failed push
is not a published fix. A batch with no push still records and resolves dispositions.

Completion criterion: current-batch fixes are validated, committed, replied to and
resolved; dismissed or carried findings are replied to and resolved; pending decisions
and gate-blocked findings remain visibly open. The disposition holds the checkpoint,
and every completed fix is published before proceeding to merge.

## 6. Re-check, then merge

At each merge checkpoint before batch 2, watch the reviewers until none is in flight,
by the [shipping budget](#shipping-budget) (skipped on "merge now"), then refresh
metadata and the comment surfaces once and compare them with the snapshot
(`pr.sh comments --since`). Review any head changes since your last covered SHA using
step 1's re-review range; your own fixes must already be covered before their push.
Classify new claims in step 4; the shipping budget decides which get a batch in step 5
and which are carried. An unexpected external head change must be reviewed, never
silently accepted: it, or a push refusal, follows **Concurrent head changes** in
[Merge](references/gh-mechanics.md#merge). Follow the merge mechanics' bounded gate
retries.

Merge by [Merge](references/gh-mechanics.md#merge) when your own review and required
local validation cover the exact head, no review is in flight on it (`--in-flight`
read clear after the last push; after batch 2, reviews still running go to the
late-review sweep instead), every review that arrived is
classified, the current batch is disposed of, no owner decision is pending, and no hard
[gate](references/gh-mechanics.md#merge-gates) blocks.
After merging, open the follow-up described in the shipping budget.
The merge is pinned to the head sha you reviewed. CI status is not a gate: a pending
required check queues the merge with `--auto`, and you do not come back if that run
fails. **Never delete a branch**, by any route. Merge a PR whose base is a deploy branch
only on the user's explicit approval in this conversation. Stack scope stays within
the explicit list (or the snapshot selected by "all open PRs"); a stack
lands bottom-up with merge commits and retargets per
[`references/stacked-prs.md`](references/stacked-prs.md).

**Merge questions.** Some gates are the user's decision, not a blocker: a stack whose
merge method needs approval, a deploy-branch base without approval, a draft with unclear intent to ship, a conflict
whose resolution changes intent, or a fork you cannot push to (merge now, fix in a
follow-up PR). Resolve these the same way as step 4's open questions: ping, then call
the Skill tool with `grilling`. Stop only when the answer is to hold.

**Stop instead of merging** in any of the
[stop cases](references/gh-mechanics.md#stop-cases), among them a human
`CHANGES_REQUESTED` that stands and a missing required approval (your own review is not
a GitHub approval). Leave the PR open, update the disposition comment so it disposes of
every finding and names the blocker, and report. Ping the user with the PR number and blocker
(`PushNotification` where available, otherwise the chat report carries it).

Completion criterion: `gh pr view N --json state,mergedAt,autoMergeRequest` shows
merged or a queued auto-merge, or the disposition comment names the blocker. Report the merge SHA
(or "queued"), and one line per finding, yours included: fixed in `<sha>`, stale,
auto-dismiss, hallucination, decided by owner, or carried to `<follow-up PR link>`; and the round count. In the chat report only (never the disposition comment), start each finding line with ✅ fixed, stale, auto-dismiss, or hallucination, or ⚠️ decided by owner or carried to a follow-up. List every
question still open after a stop under **Open questions**, at the top of the report. If step 5 checked out the PR in the
main checkout, that checkout is back on the branch it started on (see
[Return the main checkout](references/gh-mechanics.md#check-out-the-head-branch-safely)).

## 7. Clean up

**Never wait for Copilot after merge.** Read any Copilot feedback already available
when gathering late reviews. Keep the pre-merge review gates unchanged.

Remove nothing while the PRs are in flight. After the last named PR, run the
[late-review sweep](references/gh-mechanics.md#follow-up-pr) over every PR this run
merged, then clean up what you
created (worktrees from step 5, databases from
[Scratch databases](references/gh-mechanics.md#scratch-databases)) by
`laravel-herd-worktrees`' **What is left** rule: a PR that now shows merged loses its
worktree and databases without asking; a worktree git refused, and those of a stopped or
`--auto`-queued PR, go into the one question. When you ask it, ping the user that the
run is waiting on it (`PushNotification` where available, otherwise the question in
chat is the signal).

Anything you did not create stays, with one exception you ask about: a worktree that has
a merged PR's head branch checked out. When `git -C <worktree> status --porcelain` prints
nothing and its `HEAD` is the merged head or an ancestor of it, add it to that same one
question, saying this run did not create it. Remove it only when the answer selects it;
with no answer, keep it. Name what stays in the report, so the user's next
`repository-cleanup` run offers it once the merge lands.

Completion criterion: every merged PR has its late-review line in the report,
everything you created for a merged PR is removed or named as refused, any question is answered, and the report names everything kept.
