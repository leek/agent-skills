#!/bin/bash
# Offline test of bootstrap-worktree.sh: argument refusals (main checkout, bad or long
# database name), serving through a stubbed `herd`, the fallback copy of .env and
# herd.yml's workspaces.copy paths, vendor/ cloned on equal lockfiles and installed through
# a stubbed `composer` otherwise, a symlinked vendor/ refused, DB_DATABASE and the Redis
# prefixes set, and the --expect-head proof. `herd`, `composer` and `php` are stubs first
# on PATH that record their calls.
# Run: bash test-bootstrap-worktree.sh

set -e

here=$(cd "$(dirname "$0")" && pwd)
script="$here/bootstrap-worktree.sh"
t=$(cd "$(mktemp -d)" && pwd -P)
trap 'rm -rf "$t"' EXIT

fail() { echo "FAIL $1" >&2; [ -f "$t/err" ] && sed 's/^/  stderr: /' "$t/err" >&2; echo "  out: ${out:-}" >&2; exit 1; }
ok() { echo "ok $1"; }

mkdir -p "$t/bin"
cat > "$t/bin/herd" <<'STUB'
#!/bin/bash
printf 'herd %s\n' "$*" >> "$STUB_LOG"
[ "${STUB_HERD_RC:-0}" = 0 ] || { echo "herd exploded" >&2; exit "$STUB_HERD_RC"; }
cp "$STUB_MAIN/.env" .env
printf '{"url":"https://%s.test"}\n' "$(basename "$PWD")" > .herd-workspace.json
# Real Herd prints progress lines before the JSON object.
printf 'Creating workspace...\nRestarting Nginx...\n{\n    "kind": "worktree",\n    "url": "https://%s.test"\n}\n' "$(basename "$PWD")"
STUB
cat > "$t/bin/composer" <<'STUB'
#!/bin/bash
printf 'composer %s\n' "$*" >> "$STUB_LOG"
[ "${STUB_COMPOSER_RC:-0}" = 0 ] || exit "$STUB_COMPOSER_RC"
mkdir -p vendor && echo installed > vendor/marker
STUB
cat > "$t/bin/php" <<'STUB'
#!/bin/bash
printf 'php %s\n' "$*" >> "$STUB_LOG"
STUB
chmod +x "$t/bin/herd" "$t/bin/composer" "$t/bin/php"
export PATH="$t/bin:$PATH" STUB_LOG="$t/calls.log"
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.com GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.com

main="$t/repo"
export STUB_MAIN="$main"
git init -q -b main "$main"
cd "$main"
printf '/vendor\n.env\n.env.testing\n/public/js/app\n/public/build\n.herd-workspace.json\n' > .gitignore
echo '{}' > composer.json
echo 'lock-a' > composer.lock
cat > herd.yml <<'YML'
name: demo
workspaces:
    copy: [public/js/app, .envrc]
    hooks:
        after_create: true
YML
git add .gitignore composer.json composer.lock herd.yml
git commit -q -m init
first=$(git rev-parse HEAD)
mkdir -p vendor public/js/app public/build
echo main > vendor/marker
echo '{}' > public/build/manifest.json
echo bundle > public/js/app/app.js
printf 'APP_NAME=demo\nDB_DATABASE=demo\nCACHE_STORE=redis\nREDIS_PREFIX=demo_\n' > .env
printf 'DB_DATABASE=demo_testing\n' > .env.testing

run() {  # run <args...>: sets out and rc
  set +e
  out=$(bash "$script" "$@" 2> "$t/err"); rc=$?
  set -e
}
new_wt() { git -C "$main" worktree add -q --detach "$main/.claude/worktrees/$1" "${2:-HEAD}"; echo "$main/.claude/worktrees/$1"; }

# --- refusals ------------------------------------------------------------------------------
run "$main"
[ "$rc" = 2 ] && grep -q 'main checkout' "$t/err" || fail "refuses the main checkout"
ok "refuses the main checkout"

wt=$(new_wt a)
run "$wt" --database "Bad-Name"
[ "$rc" = 2 ] || fail "refuses an invalid database name"
run "$wt" --database "pr_$(printf 'a%.0s' $(seq 1 60))"
[ "$rc" = 2 ] && grep -q '50' "$t/err" || fail "refuses a database name over 50 chars"
ok "refuses bad and over-long database names"

# --- served by herd, vendor cloned on equal lockfiles ---------------------------------------
: > "$STUB_LOG"
run "$wt" --database pr_8536 --expect-head "$first"
[ "$rc" = 0 ] || fail "served run exits 0 (rc=$rc)"
[ "$(jq -r .served <<<"$out")" = true ] || fail "served is true"
[ "$(jq -r .url <<<"$out")" = "https://a.test" ] || fail "url comes from herd's JSON"
grep -q 'herd workspace --no-interaction --database=shared --json' "$STUB_LOG" || fail "herd called with shared database"
[ "$(jq -r .vendor <<<"$out")" = cloned ] || fail "vendor cloned on equal lockfiles"
[ "$(cat "$wt/vendor/marker")" = main ] || fail "vendor copied from main"
[ ! -L "$wt/vendor" ] || fail "vendor is not a symlink"
grep -qx 'DB_DATABASE=pr_8536' "$wt/.env" || fail "DB_DATABASE set in .env"
grep -qx 'DB_DATABASE=pr_8536' "$wt/.env.testing" || fail "DB_DATABASE set in .env.testing"
[ "$(jq -r .env_testing_copied <<<"$out")" = true ] || fail ".env.testing copied"
grep -qx 'REDIS_PREFIX=a_' "$wt/.env" && grep -qx 'CACHE_PREFIX=a_' "$wt/.env" || fail "redis prefixes made unique"
grep -q 'composer' "$STUB_LOG" && fail "composer not run when vendor was cloned"
[ -f "$wt/public/build/manifest.json" ] || fail "public/build copied"
[ "$(jq -r .ok <<<"$out")" = true ] || fail "ok is true"
ok "served: url parsed past herd's progress lines, cloned vendor, database, .env.testing, redis prefix, public/build"

# --- rerun on a served worktree does not call herd again ------------------------------------
: > "$STUB_LOG"
run "$wt" --database pr_8536
[ "$rc" = 0 ] || fail "rerun exits 0 (rc=$rc)"
grep -q '^herd' "$STUB_LOG" && fail "rerun does not serve again"
[ "$(jq -r .serve_reason <<<"$out")" = "already served" ] && [ "$(jq -r .url <<<"$out")" = "https://a.test" ] || fail "rerun reads url from .herd-workspace.json"
ok "rerun on a served worktree skips herd and keeps the url"

# --- herd fails: fallback copies .env and workspaces.copy; lockfile differs -> composer ------
git -C "$main" checkout -q -b other
echo 'lock-b' > "$main/composer.lock"
git -C "$main" commit -q -am 'bump lock'
second=$(git -C "$main" rev-parse HEAD)
git -C "$main" checkout -q main
wt=$(new_wt b "$second")
: > "$STUB_LOG"
STUB_HERD_RC=1 run "$wt"
[ "$rc" = 0 ] || fail "fallback run exits 0 (rc=$rc)"
[ "$(jq -r .served <<<"$out")" = false ] || fail "served is false when herd fails"
jq -r .serve_reason <<<"$out" | grep -q 'herd exploded' || fail "serve_reason carries herd's error"
[ "$(jq -r .env_copied <<<"$out")" = true ] && [ -f "$wt/.env" ] || fail ".env copied on fallback"
[ "$(jq -c .copied <<<"$out")" = '["public/js/app","public/build"]' ] || fail "workspaces.copy paths that exist are copied (got $(jq -c .copied <<<"$out"))"
[ -f "$wt/public/js/app/app.js" ] || fail "copied bundle present"
[ "$(jq -r .vendor <<<"$out")" = installed ] || fail "composer install when lockfiles differ"
grep -q 'composer install --no-interaction' "$STUB_LOG" || fail "composer install called"
ok "fallback: .env and workspaces.copy copied, composer install on lock drift"

# --- --no-serve never calls herd --------------------------------------------------------------
wt=$(new_wt c)
: > "$STUB_LOG"
run "$wt" --no-serve
[ "$rc" = 0 ] || fail "--no-serve exits 0"
grep -q '^herd' "$STUB_LOG" && fail "--no-serve does not call herd"
[ "$(jq -r .serve_reason <<<"$out")" = "--no-serve" ] || fail "serve_reason says --no-serve"
ok "--no-serve skips herd"

# --- composer fails -> exit 1 with the hint ----------------------------------------------------
wt=$(new_wt d "$second")
STUB_COMPOSER_RC=1 run "$wt" --no-serve
[ "$rc" = 1 ] || fail "composer failure exits 1"
[ "$(jq -r .vendor <<<"$out")" = failed ] || fail "vendor failed"
jq -r '.problems[]' <<<"$out" | grep -q -- '--no-scripts' || fail "problem names the --no-scripts route"
ok "composer failure reported"

# --- symlinked vendor refused ---------------------------------------------------------------
wt=$(new_wt e)
ln -s "$main/vendor" "$wt/vendor"
run "$wt" --no-serve
[ "$rc" = 1 ] && jq -r '.problems[]' <<<"$out" | grep -q 'symlink' || fail "symlinked vendor refused"
ok "symlinked vendor refused"

# --- --expect-head mismatch --------------------------------------------------------------------
wt=$(new_wt f)
run "$wt" --no-serve --expect-head "$second"
[ "$rc" = 1 ] && [ "$(jq -r .head_ok <<<"$out")" = false ] || fail "HEAD mismatch fails the proof"
ok "--expect-head mismatch fails the proof"

# --- a tracked .env.testing keeps its database edit out of git ----------------------------------
git -C "$main" checkout -q -b tracked-env
git -C "$main" add -f .env.testing
git -C "$main" commit -q -m 'track .env.testing'
wt=$(new_wt g)
run "$wt" --no-serve --database pr_tracked
[ "$rc" = 0 ] || fail "tracked .env.testing run exits 0 (rc=$rc)"
grep -qx 'DB_DATABASE=pr_tracked' "$wt/.env.testing" || fail "DB_DATABASE set in a tracked .env.testing"
[ -z "$(git -C "$wt" status --porcelain)" ] || fail "tracked .env.testing edit is hidden from git status"
git -C "$main" ls-files -v .env.testing | grep -q '^H' || fail "main checkout's .env.testing is not flagged"
git -C "$main" worktree remove "$wt" 2> "$t/err" || fail "the worktree still removes without --force"
ok "a tracked .env.testing edit stays out of git status, in that worktree only"

echo "all bootstrap-worktree tests passed"
