#!/bin/bash
# Offline test for land.sh: the landing lock, the merge of the integration tip into a ticket
# branch, the merge onto the integration branch, and the stacked-PR cut. Fixtures are a
# throwaway repository, two ticket worktrees, and a bare `origin` under mktemp -d. No network.
# Prints one `ok <case>` line per case; exits non-zero on the first failed assertion.
set -e
set -o pipefail

here="$(cd "$(dirname "$0")" && pwd)"
land_sh="$here/land.sh"
for tool in jq git; do
  command -v "$tool" >/dev/null 2>&1 || { echo "test-land.sh: $tool is required" >&2; exit 2; }
done

t="$(cd "$(mktemp -d)" && pwd -P)"
trap 'rm -rf "$t"' EXIT

fail() {
  echo "FAIL $1" >&2
  exit 1
}

eq() {
  [ "$2" = "$3" ] || fail "$1: got '$2', want '$3'"
}

export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.invalid GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.invalid

r="$t/repo"
notes="$t/notes"
git init -q --bare "$t/origin.git"
git init -q "$r"
printf 'base\n' >"$r/shared.txt"
git -C "$r" add -- shared.txt
git -C "$r" commit -q -m base
git -C "$r" remote add origin "$t/origin.git"
git -C "$r" switch -q -c foo
for n in 01 02 03; do
  git -C "$r" worktree add -q -b "foo--$n" "$t/wt-$n" foo
done

# land <NN> <action> [arguments]: stdout is the script's JSON; sets rc.
land() {
  local n="$1" action="$2"
  shift 2
  rc=0
  out="$(cd "$t/wt-$n" && LAND_WAIT_SECONDS=0 bash "$land_sh" "$action" --notes "$notes" "$@" 2>/dev/null)" || rc=$?
}

commit_file() {  # commit_file <NN> <file> <content>
  printf '%s\n' "$3" >"$t/wt-$1/$2"
  git -C "$t/wt-$1" add -- "$2"
  git -C "$t/wt-$1" commit -q -m "ticket $1"
}

land 01 finish --integration "$r" --ticket 01
eq "finish without begin exit" "$rc" 2
echo "ok finish needs the lock"

commit_file 01 one.txt one
land 01 begin --integration "$r"
eq "begin exit" "$rc" 0
eq "begin" "$(printf '%s' "$out" | jq -c '[.locked, .merged]')" '[true,true]'
eq "lock owner" "$(cat "$notes/land.lock/owner")" "foo--01"

commit_file 02 shared.txt two
land 02 begin --integration "$r"
eq "busy exit" "$rc" 3
eq "busy" "$(printf '%s' "$out" | jq -c '.')" '{"locked":false,"owner":"foo--01"}'

# uutils mkdir (Ubuntu 26.04) can report success for a directory another process just made.
mkdir "$t/lying"
cat >"$t/lying/mkdir" <<'SHIM'
#!/bin/bash
/bin/mkdir "$@" && exit 0
case "$1" in -*) exit 1 ;; esac
[ -d "$1" ]
SHIM
chmod +x "$t/lying/mkdir"
PATH="$t/lying:$PATH" land 02 begin --integration "$r"
eq "busy exit when mkdir reports a false success" "$rc" 3
eq "lock owner after a false mkdir success" "$(cat "$notes/land.lock/owner")" "foo--01"
echo "ok a false success from mkdir does not take the landing lock"
echo "ok one worker lands at a time"

land 01 finish --integration "$r" --ticket 01 --stack
eq "finish exit" "$rc" 0
eq "finish" "$(printf '%s' "$out" | jq -c '[.landed, .ticket, .position, .cut, .base, .pushed]')" '[true,"01",1,"foo-stack-01","foo",true]'
eq "merge sha" "$(printf '%s' "$out" | jq -r '.merge_sha')" "$(git -C "$r" rev-parse foo)"
eq "landed marker" "$(cat "$notes/landed/01")" "$(git -C "$r" rev-parse foo)"
[ -f "$r/one.txt" ] || fail "the ticket's file is not in the integration checkout"
[ ! -e "$notes/land.lock" ] || fail "the lock outlived finish"
eq "cut on the remote" "$(git -C "$t/origin.git" rev-parse foo-stack-01)" "$(git -C "$r" rev-parse foo)"
echo "ok finish merges with a merge commit, marks the ticket landed, and frees the lock"

# 03 changes the same line as 02 and lands first: 02 then conflicts on begin.
commit_file 03 shared.txt three
land 03 begin --integration "$r"
eq "second begin exit" "$rc" 0
land 03 finish --integration "$r" --ticket 03 --stack
eq "second finish" "$(printf '%s' "$out" | jq -c '[.position, .cut, .base]')" '[2,"foo-stack-03","foo-stack-01"]'
echo "ok the stack bases each cut on the one below"

land 02 begin --integration "$r"
eq "conflict exit" "$rc" 1
eq "conflict" "$(printf '%s' "$out" | jq -c '.')" '{"locked":true,"merged":false,"conflicts":["shared.txt"]}'
land 02 finish --integration "$r" --ticket 02
eq "finish mid-merge exit" "$rc" 1
eq "finish mid-merge" "$(printf '%s' "$out" | jq -r '.landed')" "false"
eq "lock kept through the conflict" "$(cat "$notes/land.lock/owner")" "foo--02"
printf 'two and three\n' >"$t/wt-02/shared.txt"
git -C "$t/wt-02" add -- shared.txt
git -C "$t/wt-02" commit -q -m "merge foo"
land 02 begin --integration "$r"
eq "begin again exit" "$rc" 0
land 02 finish --integration "$r" --ticket 02
eq "resolved finish" "$(printf '%s' "$out" | jq -c '[.landed, .position, .pushed]')" '[true,null,null]'
eq "resolved content" "$(cat "$r/shared.txt")" "two and three"
echo "ok a conflict keeps the lock until the worker resolves it and lands"

land 01 begin --integration "$r"
land 02 abort
eq "abort by another branch" "$(printf '%s' "$out" | jq -r '.released')" "false"
land 01 abort
eq "abort" "$(printf '%s' "$out" | jq -r '.released')" "true"
[ ! -e "$notes/land.lock" ] || fail "the lock outlived abort"
echo "ok abort frees only the caller's lock"

# Non-conflict merge failure in begin (untracked file collides with integration branch):
# must abort the merge, release the lock, and refuse instead of returning locked:true, conflicts:[].
printf 'untracked blocker\n' >"$t/wt-01/collision.txt"
printf 'tracked on integration\n' >"$r/collision.txt"
git -C "$r" add -- collision.txt
git -C "$r" commit -q -m "add collision.txt on integration"
land 01 begin --integration "$r"
eq "non-conflict merge exit" "$rc" 1
eq "non-conflict merge unlocked" "$(printf '%s' "$out" | jq -c '[.locked, .merged, (has("conflicts"))]')" '[false,false,false]'
[ ! -e "$notes/land.lock" ] || fail "non-conflict merge failure left lock behind"
rm -f "$t/wt-01/collision.txt"
echo "ok non-conflict merge failure releases lock and refuses cleanly"

# A hook that rejects the merge commit leaves MERGE_HEAD with no conflicts: still refuse and free the lock.
mkdir -p "$t/hooks"
printf '#!/bin/sh\nexit 1\n' >"$t/hooks/pre-merge-commit"
chmod +x "$t/hooks/pre-merge-commit"
commit_file 01 hooked-ticket.txt ticket
printf 'integration side\n' >"$r/hooked.txt"
git -C "$r" add -- hooked.txt
git -C "$r" commit -q -m "add hooked.txt on integration"
git -C "$r" config core.hooksPath "$t/hooks"
land 01 begin --integration "$r"
git -C "$r" config --unset core.hooksPath
eq "hook-rejected merge exit" "$rc" 1
eq "hook-rejected merge unlocked" "$(printf '%s' "$out" | jq -c '[.locked, .merged, (has("reason"))]')" '[false,false,true]'
[ ! -e "$notes/land.lock" ] || fail "hook-rejected merge left lock behind"
! git -C "$t/wt-01" rev-parse -q --verify MERGE_HEAD >/dev/null || fail "hook-rejected merge was not aborted"
echo "ok a hook-rejected merge commit refuses and releases the lock"

# A failed stack push still records the cut: the worker pushes it itself and opens the PR, so
# the next ticket's position and base must move past it.
commit_file 01 four.txt four
land 01 begin --integration "$r"
eq "begin before failed push exit" "$rc" 0
git -C "$r" remote set-url origin "$t/nonexistent-remote.git"
land 01 finish --integration "$r" --ticket 04 --stack
eq "failed push exit" "$rc" 1
eq "failed push json" "$(printf '%s' "$out" | jq -c '[.landed, .position, .cut, .base, .pushed]')" '[true,3,"foo-stack-04","foo-stack-03",false]'
eq "failed push records the cut" "$(tail -n 1 "$notes/stack")" "$(printf '3\t04\tfoo-stack-04\tfoo-stack-03')"
[ ! -e "$notes/land.lock" ] || fail "failed push left lock behind"
# Retrying the same ticket reuses its recorded line instead of stacking the cut on itself.
land 01 begin --integration "$r"
eq "begin retry after failed push exit" "$rc" 0
land 01 finish --integration "$r" --ticket 04 --stack
eq "retry after failed push json" "$(printf '%s' "$out" | jq -c '[.position, .cut, .base]')" '[3,"foo-stack-04","foo-stack-03"]'
eq "retry keeps one stack line for the ticket" "$(awk -F'\t' '$2 == "04"' "$notes/stack" | wc -l | tr -d ' ')" 1
# A retry after another merge reached the integration branch still cuts the commit 04 landed.
landed_04="$(cat "$notes/landed/04")"
git -C "$r" commit -q --allow-empty -m "a later ticket's merge"
land 01 begin --integration "$r"
eq "begin retry after a later merge exit" "$rc" 0
land 01 finish --integration "$r" --ticket 04 --stack
eq "retry after a later merge json" "$(printf '%s' "$out" | jq -c '[.position, .merge_sha]')" "[3,\"$landed_04\"]"
eq "retry cut stays on the landed commit" "$(git -C "$r" rev-parse foo-stack-04)" "$landed_04"
git -C "$r" remote set-url origin "$t/origin.git"
commit_file 01 five.txt five
land 01 begin --integration "$r"
eq "begin after failed push exit" "$rc" 0
land 01 finish --integration "$r" --ticket 05 --stack
eq "next cut after failed push" "$(printf '%s' "$out" | jq -c '[.position, .cut, .base, .pushed]')" '[4,"foo-stack-05","foo-stack-04",true]'
echo "ok a failed stack push still records the cut, so the next ticket stacks on it"

# begin again while a merge is still in progress (conflicts resolved and staged, not yet
# committed): keep the merge and the lock, and answer locked:true with no conflicts left.
commit_file 03 shared.txt "three again"
printf 'integration again\n' >"$r/shared.txt"
git -C "$r" add -- shared.txt
git -C "$r" commit -q -m "integration changes shared.txt"
land 03 begin --integration "$r"
eq "in-progress conflict exit" "$rc" 1
eq "in-progress conflict" "$(printf '%s' "$out" | jq -c '.conflicts')" '["shared.txt"]'
printf 'resolved again\n' >"$t/wt-03/shared.txt"
git -C "$t/wt-03" add -- shared.txt
land 03 begin --integration "$r"
eq "begin mid-merge exit" "$rc" 1
eq "begin mid-merge" "$(printf '%s' "$out" | jq -c '.')" '{"locked":true,"merged":false,"conflicts":[]}'
git -C "$t/wt-03" rev-parse -q --verify MERGE_HEAD >/dev/null || fail "begin mid-merge aborted the merge"
eq "begin mid-merge keeps the staged resolution" "$(git -C "$t/wt-03" show :shared.txt)" "resolved again"
eq "begin mid-merge keeps the lock" "$(cat "$notes/land.lock/owner")" "foo--03"
git -C "$t/wt-03" commit -q --no-edit
land 03 begin --integration "$r"
eq "begin after committing the merge exit" "$rc" 0
land 03 finish --integration "$r" --ticket 06
eq "finish after mid-merge begin" "$(printf '%s' "$out" | jq -r '.landed')" "true"
eq "mid-merge resolution landed" "$(cat "$r/shared.txt")" "resolved again"
echo "ok begin during an unfinished merge keeps the merge and the lock"
