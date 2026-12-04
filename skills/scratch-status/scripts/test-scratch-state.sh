#!/bin/bash
# Offline test for scratch-state.sh: pick order, frontmatter comments, the closed
# vocabulary, and the --root / --no-commits options. Fixtures live under mktemp -d.
# Prints one `ok <case>` line per case; exits non-zero on the first failed assertion.
# The rows marked "pinned" are the same files and answers as hooks/mods/scratch-scan.test.ts
# (`unblock`, `comments`, `numeric`, `gated`, `gatedmix`, `emptyclaim`, `remap`): change both
# together.
set -e
set -o pipefail

here="$(cd "$(dirname "$0")" && pwd)"
state_sh="$here/scratch-state.sh"
command -v jq >/dev/null 2>&1 || { echo "test-scratch-state.sh: jq is required" >&2; exit 2; }

t="$(mktemp -d)"
trap 'rm -rf "$t"' EXIT

# A `gh` that records every call: --no-commits must never reach it.
mkdir -p "$t/bin"
printf '#!/bin/bash\necho called >> "%s/gh-called"\nexit 1\n' "$t" >"$t/bin/gh"
chmod +x "$t/bin/gh"
PATH="$t/bin:$PATH"
export PATH

fail() {
  echo "FAIL $1" >&2
  exit 1
}

eq() {
  [ "$2" = "$3" ] || fail "$1: got '$2', want '$3'"
}

# md <file> <status> [extra frontmatter lines]
md() {
  mkdir -p "$(dirname "$1")"
  printf -- '---\ntitle: T\nstatus: %s\n%s---\n\nbody\n' "$2" "${3:-}" >"$1"
}

# effort <json> <slug> <jq filter on the effort>
effort() {
  printf '%s' "$1" | jq -c --arg slug "$2" ".efforts[] | select(.slug == \$slug) | $3"
}

r="$t/repo"
s="$r/.scratch"
# pinned: unblock
md "$s/unblock/spec.md" ready-for-agent
md "$s/unblock/tickets/01-a.md" ready-for-agent
md "$s/unblock/tickets/02-b.md" ready-for-agent
md "$s/unblock/tickets/03-c.md" ready-for-agent $'blocked-by: [02]\n'
md "$s/unblock/tickets/04-d.md" ready-for-agent $'blocked-by: [02]\n'
# pinned: comments
md "$s/comments/tickets/01-a.md" 'closed # shipped'
md "$s/comments/tickets/02-b.md" ready-for-agent $'claimed-by: ann-1 # since Monday\n'
md "$s/comments/tickets/03-c.md" ready-for-agent $'claimed-by: # nobody\nblocked-by: [01] # see [02]\n'
md "$s/comments/tickets/04-d.md" ready-for-agent $'blocked-by: 02 # waits\n'
md "$s/comments/tickets/05-e.md" ready-for-agent $'blocked-by:\n  - 02 # waits\n'
# pinned: numeric
md "$s/numeric/tickets/10-j.md" ready-for-agent
md "$s/numeric/tickets/9-i.md" ready-for-agent
# pinned: gated, gatedmix (a human-gate status is on the frontier, never the /implement pick)
md "$s/gated/spec.md" ready-for-agent
md "$s/gated/tickets/01-a.md" closed
md "$s/gated/tickets/02-b.md" needs-info
md "$s/gated/tickets/03-c.md" needs-triage
md "$s/gated/tickets/04-d.md" ready-for-human
md "$s/gated/tickets/05-e.md" ready-for-agent $'blocked-by: [02]\n'
md "$s/gatedmix/tickets/01-a.md" needs-info
md "$s/gatedmix/tickets/02-b.md" ready-for-agent
# pinned: emptyclaim (an emptied legacy claim line names nobody, not the next line's text)
mkdir -p "$s/emptyclaim/tickets"
printf -- '---\ntitle: T\nstatus: ready-for-agent\n---\n\n**Claimed by:**\n\nnext line\n' >"$s/emptyclaim/tickets/01-a.md"
printf -- '---\ntitle: T\nstatus: ready-for-agent\n---\n\n**Claimed by:** ann-1\n' >"$s/emptyclaim/tickets/02-b.md"
# A quoted value keeps its #, and the extra fields ticket.sh reads.
md "$s/quoted/tickets/01-a.md" ready-for-agent $'type: task\ndeploy-gate: true\n'
printf -- '---\ntitle: "Fix #12: the queue" # a note\nstatus: "closed"\n---\n' >"$s/quoted/tickets/02-b.md"
# A closed ticket citing a commit that exists nowhere.
mkdir -p "$s/cited/tickets"
printf -- '---\ntitle: T\nstatus: closed\n---\n## Resolution\ndeadbeef1\n' >"$s/cited/tickets/01-a.md"

out="$(bash "$state_sh" --root "$r" --no-commits)"

eq "unblock next" "$(effort "$out" unblock '.next')" '"/implement .scratch/unblock/tickets/01-a.md"'
eq "unblock why" "$(effort "$out" unblock '.next_why')" '"lowest-numbered ready ticket (01)"'
eq "unblock frontier" "$(effort "$out" unblock '.frontier')" '["tickets/01-a.md","tickets/02-b.md"]'
eq "unblock also" "$(effort "$out" unblock '.also[1]')" '"other ready tickets: 02"'
echo "ok next is the lowest-numbered ready ticket, not the most-unblocking one"

md "$s/unblock/tickets/01-a.md" closed
again="$(bash "$state_sh" --root "$r" --no-commits unblock)"
eq "unblock count" "$(effort "$again" unblock '[.next, .next_why]')" \
  '["/implement .scratch/unblock/tickets/02-b.md","lowest-numbered ready ticket (02), unblocks 2"]'
echo "ok next_why carries the unblock count as information"

eq "numeric frontier" "$(effort "$out" numeric '[.frontier, .next]')" \
  '[["tickets/9-i.md","tickets/10-j.md"],"/implement .scratch/numeric/tickets/9-i.md"]'
echo "ok lowest number first is numeric: 9 before 10"

eq "comments rows" "$(effort "$out" comments '[.tickets[] | [.status, .claimed_by, .blocked_by, .derived_status]]')" \
  '[["closed","",[],"closed"],["ready-for-agent","ann-1",[],"in progress"],["ready-for-agent","",["01"],"ready"],["ready-for-agent","",["02"],"blocked"],["ready-for-agent","",["02"],"blocked"]]'
eq "comments next" "$(effort "$out" comments '[.frontier, .next]')" \
  '[["tickets/03-c.md"],"/implement .scratch/comments/tickets/03-c.md"]'
eq "quoted title" "$(effort "$out" quoted '.tickets[1] | [.title, .status]')" '["Fix #12: the queue","closed"]'
echo "ok an unquoted trailing comment is dropped from every field; a quoted # stays"

eq "gated" "$(effort "$out" gated '[.frontier, .next, .next_why, .also]')" \
  '[["tickets/02-b.md","tickets/03-c.md","tickets/04-d.md"],"waiting on a human: .scratch/gated/tickets/02-b.md (needs-info)","every unblocked ticket is at a human-gate status, which no agent claims",[]]'
eq "gatedmix" "$(effort "$out" gatedmix '[.frontier, .next]')" \
  '[["tickets/01-a.md","tickets/02-b.md"],"/implement .scratch/gatedmix/tickets/02-b.md"]'
echo "ok a needs-info, needs-triage or ready-for-human ticket stays on the frontier and is never the /implement pick"

eq "emptyclaim" "$(effort "$out" emptyclaim '[[.tickets[] | .claimed_by], .frontier, .next]')" \
  '[["","ann-1"],["tickets/01-a.md"],"/implement .scratch/emptyclaim/tickets/01-a.md"]'
echo "ok an emptied legacy Claimed by line reads as unclaimed"

eq "new fields" "$(effort "$out" quoted '.tickets[0] | [.type, .deploy_gate, (.last_change_ts | type)]')" '["task",true,"number"]'
eq "vocabulary" "$(printf '%s' "$out" | jq -c '.vocabulary')" \
  '{"closed":["closed","declined","done","duplicate","resolved","wontfix"],"wontfix":["declined","duplicate","wontfix"],"roles":{"needs-triage":"needs-triage","needs-info":"needs-info","ready-for-agent":"ready-for-agent","ready-for-human":"ready-for-human","wontfix":"wontfix"}}'
echo "ok items carry type, deploy_gate, last_change_ts; the vocabulary is printed"

mkdir -p "$r/.agents"
printf '| Role | Status | Meaning |\n| `wontfix` | `not-planned` | x |\n| `ready-for-agent` | `afk-ready` | x |\n| `needs-info` | `waiting` | x |\n| `ready-for-human` | `hitl` | x |\n' >"$r/.agents/triage-labels.md"
md "$s/shut/tickets/01-a.md" not-planned
md "$s/shut/tickets/02-b.md" duplicate
md "$s/shut/tickets/03-c.md" declined
md "$s/shut/tickets/04-d.md" 'done'
md "$s/shut/tickets/05-e.md" resolved
md "$s/shut/tickets/06-f.md" wontfix
custom="$(bash "$state_sh" --root "$r" --no-commits shut)"
eq "closed words" "$(effort "$custom" shut '[.state, ([.tickets[] | .wontfix] | map(select(.)) | length)]')" '["done",4]'
eq "custom roles" "$(printf '%s' "$custom" | jq -c '[.vocabulary.roles["ready-for-agent"], (.vocabulary.closed | index("not-planned") != null)]')" '["afk-ready",true]'
echo "ok every closed word and the repo's wontfix string count as closed"

# pinned: remap (the repo's own strings for wontfix, needs-info and ready-for-human)
md "$s/remap/tickets/01-a.md" not-planned
md "$s/remap/tickets/02-b.md" waiting
md "$s/remap/tickets/03-ship.md" hitl $'blocked-by: [01]\ndelivery: true\n'
remap="$(bash "$state_sh" --root "$r" --no-commits remap)"
eq "remap" "$(effort "$remap" remap '[[.tickets[] | .status], .frontier, .next]')" \
  '[["not-planned","waiting","hitl"],["tickets/02-b.md","tickets/03-ship.md"],"after deploy: /implement .scratch/remap/tickets/03-ship.md"]'
md "$s/remap/tickets/03-ship.md" closed
remap="$(bash "$state_sh" --root "$r" --no-commits remap)"
eq "remap gate" "$(effort "$remap" remap '.next')" '"waiting on a human: .scratch/remap/tickets/02-b.md (waiting)"'
md "$s/remap/tickets/03-ship.md" hitl $'blocked-by: [01]\ndelivery: true\n'
echo "ok remapped role strings: wontfix keeps its string, the human gates and the deploy hold follow the table"

eq "no-commits" "$(effort "$out" cited '[.state, .tickets[0].commits]')" '["done",[]]'
[ ! -e "$t/gh-called" ] || fail "--no-commits called gh"
echo "ok --no-commits skips the cited-commit check and never calls gh"

rc=0
bash "$state_sh" --root "$t/nowhere" >/dev/null 2>&1 || rc=$?
eq "bad root" "$rc" 2
rc=0
bash "$state_sh" --bogus >/dev/null 2>&1 || rc=$?
eq "bad option" "$rc" 2
mkdir -p "$t/empty"
eq "no scratch" "$(bash "$state_sh" --root "$t/empty" | jq -c '[.exists, .efforts]')" '[false,[]]'
echo "ok a bad --root or option exits 2; a root with no .scratch/ reports exists: false"

# Regression: non-ASCII tracked paths under .scratch/ are recognized as tracked.
u="$t/unicode"
GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 git init -q -b main "$u"
md "$u/.scratch/café/tickets/01-naïve.md" ready-for-agent
GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@e.st GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@e.st \
  git -C "$u" add .scratch
GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@e.st GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@e.st \
  git -C "$u" commit -q -m "add unicode scratch"
u_out="$(bash "$state_sh" --root "$u" --no-commits)"
eq "unicode tracked" "$(effort "$u_out" "café" '[.tracked, .tickets[0].tracked]')" '[true,true]'
echo "ok non-ASCII tracked paths under .scratch/ are recognized"

# Regression: legacy Status:/Blocked by: match horizontal whitespace only, frontmatter
# blocked-by: [] wins over body Blocked by:, and block-list key line allows trailing # comment.
p="$t/parse"
mkdir -p "$p/.scratch/edge/tickets"
printf -- '# T1\n\n**Status:**\n\nready-for-agent\n' >"$p/.scratch/edge/tickets/01-emptystatus.md"
printf -- '---\ntitle: T2\nstatus: ready-for-agent\n---\n\n**Blocked by:**\n\n01\n' >"$p/.scratch/edge/tickets/02-emptybl.md"
printf -- '---\ntitle: T3\nstatus: ready-for-agent\nblocked-by: []\n---\n\n**Blocked by:** 01\n' >"$p/.scratch/edge/tickets/03-explicit-empty.md"
printf -- '---\ntitle: T4\nstatus: ready-for-agent\nblocked-by: # wait\n  - 02\n---\n\nbody\n' >"$p/.scratch/edge/tickets/04-comment-block.md"
p_out="$(bash "$state_sh" --root "$p" --no-commits edge)"
eq "empty legacy status" "$(effort "$p_out" edge '.tickets[0].status')" '""'
eq "empty legacy blocked-by" "$(effort "$p_out" edge '.tickets[1].blocked_by')" '[]'
eq "explicit frontmatter empty blocked-by wins" "$(effort "$p_out" edge '.tickets[2].blocked_by')" '[]'
eq "block-list key trailing comment" "$(effort "$p_out" edge '.tickets[3].blocked_by')" '["02"]'
echo "ok horizontal-only legacy parsing, explicit blocked-by: [], and block-list key # comments"

# Shipped evidence: an open record cited by a default-branch commit that changed code is
# possibly shipped; one cited only by a tracker-only commit is not. Findings get their own
# bucket. (The fake gh exits 1, so only the git log citations count here.)
g="$t/shipped"
gitc() {
  GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@e.st \
    GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@e.st git -C "$g" "$@"
}
mkdir -p "$g"
gitc init -q -b main
md "$g/.scratch/ship/decisions/01-pick.md" open
md "$g/.scratch/ship/decisions/02-later.md" open
md "$g/.scratch/ship/research/01a-facts.md" open
md "$g/.scratch/sweep/findings/2026-01-01-gap.md" needs-triage
gitc add .scratch
gitc commit -q -m "docs(scratch): add records" -m "Records .scratch/ship/decisions/02-later.md."
mkdir -p "$g/app"
echo "<?php" >"$g/app/Code.php"
gitc add app
gitc commit -q -m "feat: build it" -m "Builds .scratch/ship/decisions/01-pick.md and fixes .scratch/sweep/findings/2026-01-01-gap.md."
# A true merge commit whose message cites a record still counts as shipping code.
md "$g/.scratch/ship/tickets/01-merged.md" ready-for-agent
gitc add .scratch
gitc commit -q -m "docs(scratch): add ticket"
gitc switch -q -c feature
echo "<?php // merged" >"$g/app/Merged.php"
gitc add app
gitc commit -q -m "feat: merged work"
gitc switch -q main
gitc merge -q --no-ff feature -m "Merge feature" -m "Builds .scratch/ship/tickets/01-merged.md."
g_out="$(bash "$state_sh" --root "$g")"
eq "merge commit cite" "$(effort "$g_out" ship '.tickets[0].shipped_evidence.cites[0].ships_code')" 'true'
eq "shipped code cite" "$(effort "$g_out" ship '[.decisions[0].shipped_evidence.cites[0].ships_code, .possibly_shipped]')" '[true,["decisions/01-pick.md","tickets/01-merged.md"]]'
eq "tracker-only cite" "$(effort "$g_out" ship '[.decisions[1].shipped_evidence.cites[0].ships_code, (.decisions[1].path)]')" '[false,"decisions/02-later.md"]'
eq "research listed, state untouched" "$(effort "$g_out" ship '[.research[0].path, .research[0].status, .state]')" '["research/01a-facts.md","open","open"]'
eq "findings bucket" "$(printf '%s' "$g_out" | jq -c '[.findings[0].path, .findings[0].status, .findings[0].shipped_evidence.cites[0].ships_code, ([.unclassified[] | select(.path | test("findings"))] | length), .counts.possibly_shipped]')" \
  '[".scratch/sweep/findings/2026-01-01-gap.md","needs-triage",true,0,3]'
eq "no-commits skips evidence" "$(bash "$state_sh" --root "$g" --no-commits | jq -c '[(.efforts[0].decisions[0] | has("shipped_evidence")), .counts.possibly_shipped]')" '[false,0]'
echo "ok an open record cited by a code-changing commit is possibly shipped; findings have their own bucket"
echo "test-scratch-state.sh: all cases passed"
