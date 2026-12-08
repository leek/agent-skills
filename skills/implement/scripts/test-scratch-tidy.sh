#!/bin/bash
# Offline test for scratch-tidy.sh in a throwaway repo.
# Usage: test-scratch-tidy.sh    (prints one "ok <case>" line per case; exits 1 on the first failure)

set -e

here=$(cd "$(dirname "$0")" && pwd)
tidy="$here/scratch-tidy.sh"
T=$(cd "$(mktemp -d)" && pwd -P)
trap 'rm -rf "$T"' EXIT

export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.invalid GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.invalid

fail() { echo "FAIL $1" >&2; exit 1; }
eq() { [ "$2" = "$3" ] || fail "$1: got '$2', want '$3'"; }

repo="$T/repo"
git init -q -b main "$repo"
cd "$repo"
mkdir -p .scratch/feat/tickets
echo "spec v1" > .scratch/feat/spec.md
git add -- .scratch/feat/spec.md
git commit -q -m "spec on main"

# The effort branch: spec v2, two tickets, then ticket 01 claimed (changed) on the branch.
git switch -q -c feat
echo "spec v2" > .scratch/feat/spec.md
echo "ticket one: open" > .scratch/feat/tickets/01-one.md
echo "ticket two" > .scratch/feat/tickets/02-two.md
git add -- .scratch/feat
git commit -q -m "tickets"
echo "ticket one: in-progress" > .scratch/feat/tickets/01-one.md
git commit -q -am "claim 01"
git switch -q main

# The main checkout's leftovers: tracked spec modified to v2, tickets as first published,
# an unsaved edit, and Finder metadata.
mkdir -p .scratch/feat/tickets
echo "spec v2" > .scratch/feat/spec.md
echo "ticket one: open" > .scratch/feat/tickets/01-one.md
echo "ticket two" > .scratch/feat/tickets/02-two.md
echo "my unsaved notes" > .scratch/feat/tickets/03-draft.md
touch .scratch/feat/.DS_Store

out=$(bash "$tidy" feat feat)
eq deleted "$(printf '%s' "$out" | jq -c '.deleted | sort')" '[".scratch/feat/.DS_Store",".scratch/feat/tickets/01-one.md",".scratch/feat/tickets/02-two.md"]'
eq restored "$(printf '%s' "$out" | jq -c .restored)" '[".scratch/feat/spec.md"]'
eq kept "$(printf '%s' "$out" | jq -c .kept)" '[".scratch/feat/tickets/03-draft.md"]'
eq spec-head "$(cat .scratch/feat/spec.md)" "spec v1"
eq draft "$(cat .scratch/feat/tickets/03-draft.md)" "my unsaved notes"
[ ! -e .scratch/feat/tickets/01-one.md ] || fail "a ticket the branch held earlier is still there"
echo "ok saved files go (an older blob of the branch counts), unsaved ones stay"
