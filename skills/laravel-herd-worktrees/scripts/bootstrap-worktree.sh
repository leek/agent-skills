#!/bin/bash
# Make a bare Laravel worktree runnable: the SKILL.md "Bootstrap a bare worktree" steps
# in one call, so a run does not retype them (retro, 2026-12-08: every triage run did).
#
#   1. Serve: `herd workspace --no-interaction --database=shared --json` from inside the
#      worktree (Herd copies .env and herd.yml's workspaces.copy paths, runs its hooks,
#      and prints the site URL). Skipped with --no-serve, or when herd is missing or
#      fails; then .env and every workspaces.copy path are copied from the main checkout.
#      A worktree Herd already serves (.herd-workspace.json) is not served again, so a
#      rerun is safe. public/build (Vite's manifest) is copied when missing.
#   2. Dependencies: a missing vendor/ is cloned from the main checkout when the two
#      composer.lock files match (APFS clone on macOS), else `composer install`. A
#      symlinked vendor/ is refused: Pest would run the main checkout's code.
#      `php artisan storage:link` when the main checkout has public/storage.
#   3. Test environment: .env.testing copied from the main checkout when missing.
#      --database <name> sets DB_DATABASE in .env and .env.testing (register it with
#      scratch-db.sh first). A tracked one is marked skip-worktree here, so the edit
#      never shows in git status or lands in a commit. When .env puts cache, queue or sessions on Redis and
#      REDIS_PREFIX matches the main checkout's, CACHE_PREFIX and REDIS_PREFIX get a
#      value unique to this worktree.
#   4. Proof: HEAD equals --expect-head (when given) and vendor/ is a real directory.
#
# node_modules is left alone: install it only when the run builds assets.
#
# Usage: bootstrap-worktree.sh <worktree path> [--no-serve] [--database <name>]
#                              [--expect-head <sha>]
# Output: JSON {"path","main","served":true|false,"url","serve_reason","env_copied",
#   "copied":[paths],"vendor":"present|cloned|installed|failed","storage_link",
#   "env_testing_copied","database","redis_prefix","head","head_ok","ok","problems":[..]}
# Exit 0 when ok, 1 when a proof step failed (see "problems"), 2 on bad arguments.

set -e

command -v jq >/dev/null 2>&1 || { echo "jq is required" >&2; exit 1; }
usage="Usage: bootstrap-worktree.sh <worktree path> [--no-serve] [--database <name>] [--expect-head <sha>]"
wt=${1:-}
case "$wt" in -h|--help) echo "$usage" >&2; exit 0 ;; esac
[ -n "$wt" ] || { echo "$usage" >&2; exit 2; }
shift
serve=1; database=""; expect=""
while [ $# -gt 0 ]; do
  case "$1" in
    --no-serve) serve=0 ;;
    --database) [ -n "${2:-}" ] || { echo "--database needs a name" >&2; exit 2; }; database=$2; shift ;;
    --expect-head) [ -n "${2:-}" ] || { echo "--expect-head needs a commit" >&2; exit 2; }; expect=$2; shift ;;
    *) echo "Unknown arg: $1" >&2; exit 2 ;;
  esac
  shift
done

# Same name rule as scratch-db.sh. Parallel test workers append _test_<N>, and PostgreSQL
# cuts names at 63 bytes, so a long name makes the workers' databases collide.
if [ -n "$database" ]; then
  printf '%s' "$database" | grep -qE '^[A-Za-z0-9_]+$' \
    || { echo "--database must be letters, digits and _ (got: $database)" >&2; exit 2; }
  [ "${#database}" -le 50 ] \
    || { echo "--database is ${#database} chars; keep it to 50 so parallel workers' _test_N names stay distinct" >&2; exit 2; }
fi

[ -d "$wt" ] || { echo "No such worktree: $wt" >&2; exit 2; }
wt=$(cd "$wt" && pwd -P)
main=$(git -C "$wt" worktree list --porcelain 2>/dev/null | sed -n '1s/^worktree //p')
[ -n "$main" ] || { echo "Not a git worktree: $wt" >&2; exit 2; }
main=$(cd "$main" && pwd -P)
[ "$main" != "$wt" ] || { echo "That is the main checkout, not a worktree: $wt" >&2; exit 2; }

problems=()
served=false; url=""; serve_reason=""; env_copied=false; copied=()
vendor=present; storage_link=false; env_testing_copied=false; redis_prefix=""

# herd.yml workspaces.copy: inline `copy: [a, b]` or a block list of `- a` lines.
herd_copy_paths() {
  [ -f "$main/herd.yml" ] || return 0
  awk '
    /^workspaces:/ { inws = 1; next }
    inws && /^[^[:space:]]/ { inws = 0 }
    inws && /^[[:space:]]+copy:/ {
      line = $0; sub(/^[[:space:]]+copy:[[:space:]]*/, "", line)
      if (line ~ /^\[/) { gsub(/[][]/, "", line); n = split(line, a, ","); for (i = 1; i <= n; i++) { gsub(/^[[:space:]"'\'']+|[[:space:]"'\'']+$/, "", a[i]); if (a[i] != "") print a[i] } }
      else inlist = 1
      next
    }
    inlist && /^[[:space:]]+-[[:space:]]/ { v = $0; sub(/^[[:space:]]+-[[:space:]]+/, "", v); gsub(/^["'\'']|["'\'']$/, "", v); print v; next }
    inlist { inlist = 0 }
  ' "$main/herd.yml"
}

# --- 1. serve -----------------------------------------------------------------------------
if [ "$serve" = 1 ] && [ -f "$wt/.herd-workspace.json" ]; then
  # Herd writes this marker into a worktree it serves: a rerun does not serve twice.
  served=true
  url=$(jq -r '.url // empty' "$wt/.herd-workspace.json" 2>/dev/null || true)
  serve_reason="already served"
elif [ "$serve" = 1 ]; then
  if command -v herd >/dev/null 2>&1; then
    echo "serving $wt with herd workspace" >&2
    herd_err=$(mktemp)
    trap 'rm -f "$herd_err"' EXIT
    if herd_out=$(cd "$wt" && herd workspace --no-interaction --database=shared --json 2>"$herd_err"); then
      served=true
      # Progress lines ("Restarting Nginx...") come before the JSON object.
      url=$(printf '%s\n' "$herd_out" | sed -n '/^{/,$p' | jq -r '.url // empty' 2>/dev/null || true)
      [ -n "$url" ] || problems+=("herd workspace served the worktree but printed no url")
    else
      serve_reason="herd workspace failed: $(tail -1 "$herd_err")"
    fi
  else
    serve_reason="herd not installed"
  fi
else
  serve_reason="--no-serve"
fi

if [ "$served" != true ]; then
  if [ ! -e "$wt/.env" ] && [ -f "$main/.env" ]; then cp "$main/.env" "$wt/.env"; env_copied=true; fi
  while IFS= read -r p; do
    [ -n "$p" ] || continue
    if [ -e "$main/$p" ] && [ ! -e "$wt/$p" ]; then
      mkdir -p "$(dirname "$wt/$p")"
      cp -R "$main/$p" "$wt/$p"
      copied+=("$p")
    fi
  done < <(herd_copy_paths)
fi
# Vite's manifest: a Feature test that renders a view needs it, and it is gitignored.
if [ -d "$main/public/build" ] && [ ! -e "$wt/public/build" ]; then
  mkdir -p "$wt/public"
  if [ "$(uname)" = Darwin ]; then cp -cR "$main/public/build" "$wt/public/build" 2>/dev/null || cp -R "$main/public/build" "$wt/public/build"
  else cp -R "$main/public/build" "$wt/public/build"; fi
  copied+=("public/build")
fi

# --- 2. dependencies ----------------------------------------------------------------------
clone_dir() {  # copy-on-write where the filesystem allows it
  if [ "$(uname)" = Darwin ]; then cp -cR "$1" "$2" 2>/dev/null || cp -R "$1" "$2"
  else cp -R --reflink=auto "$1" "$2" 2>/dev/null || cp -R "$1" "$2"; fi
}
if [ -L "$wt/vendor" ]; then
  vendor=failed
  problems+=("vendor/ is a symlink: Composer's autoloader would run the main checkout's code; remove it and rerun")
elif [ ! -d "$wt/vendor" ] && [ -f "$wt/composer.json" ]; then
  if [ -d "$main/vendor" ] && [ -f "$main/composer.lock" ] && cmp -s "$main/composer.lock" "$wt/composer.lock"; then
    echo "cloning vendor/ from the main checkout (same composer.lock)" >&2
    clone_dir "$main/vendor" "$wt/vendor"
    vendor=cloned
  else
    echo "composer install (composer.lock differs from the main checkout's)" >&2
    if (cd "$wt" && composer install --no-interaction --quiet >&2); then
      vendor=installed
    else
      vendor=failed
      problems+=("composer install failed; when a Composer hook needs built assets, run 'composer install --no-scripts', build them, then 'composer install'")
    fi
  fi
fi
if [ -L "$main/public/storage" ] && [ ! -e "$wt/public/storage" ] && [ -d "$wt/vendor" ]; then
  if (cd "$wt" && php artisan storage:link --no-interaction >/dev/null 2>&1); then storage_link=true
  else problems+=("php artisan storage:link failed"); fi
fi

# --- 3. test environment and database -----------------------------------------------------
if [ -f "$main/.env.testing" ] && [ ! -e "$wt/.env.testing" ]; then
  cp "$main/.env.testing" "$wt/.env.testing"; env_testing_copied=true
fi

set_env() {  # set_env <file> <KEY> <value>: replace the line, or append it
  local f=$1 k=$2 v=$3 tmp
  [ -f "$f" ] || return 0
  tmp=$(mktemp)
  awk -v k="$k" -v v="$v" 'BEGIN { done = 0 } $0 ~ "^" k "=" { print k "=" v; done = 1; next } { print } END { if (!done) print k "=" v }' "$f" > "$tmp"
  cat "$tmp" > "$f"; rm -f "$tmp"
}
env_val() { [ -f "$1" ] && sed -n "s/^$2=//p" "$1" | tail -1 | tr -d '"'"'"; }

if [ -n "$database" ]; then
  set_env "$wt/.env" DB_DATABASE "$database"
  # Each worktree has its own index, so the flag leaves the main checkout alone.
  for f in .env .env.testing; do
    if git -C "$wt" ls-files --error-unmatch "$f" >/dev/null 2>&1; then git -C "$wt" update-index --skip-worktree "$f"; fi
  done
  set_env "$wt/.env.testing" DB_DATABASE "$database"
fi

if [ -f "$wt/.env" ] && grep -qE '^(CACHE_STORE|CACHE_DRIVER|QUEUE_CONNECTION|SESSION_DRIVER)="?redis' "$wt/.env" \
   && [ "$(env_val "$wt/.env" REDIS_PREFIX)" = "$(env_val "$main/.env" REDIS_PREFIX)" ]; then
  redis_prefix="$(basename "$wt" | tr '[:upper:]' '[:lower:]' | tr -c 'a-z0-9\n' '_')_"
  set_env "$wt/.env" CACHE_PREFIX "$redis_prefix"
  set_env "$wt/.env" REDIS_PREFIX "$redis_prefix"
fi

# --- 4. proof -----------------------------------------------------------------------------
head=$(git -C "$wt" rev-parse HEAD)
head_ok=true
if [ -n "$expect" ]; then
  want=$(git -C "$wt" rev-parse --verify --quiet "$expect^{commit}" || echo "$expect")
  if [ "$head" != "$want" ]; then head_ok=false; problems+=("HEAD is $head, expected $want"); fi
fi
if [ -f "$wt/composer.json" ] && { [ ! -d "$wt/vendor" ] || [ -L "$wt/vendor" ]; }; then
  [ "$vendor" = failed ] || problems+=("vendor/ is missing")
fi

ok=true; [ "${#problems[@]}" -eq 0 ] || ok=false
copied_json=$(printf '%s\n' "${copied[@]}" | jq -R . | jq -s -c 'map(select(. != ""))')
problems_json=$(printf '%s\n' "${problems[@]}" | jq -R . | jq -s -c 'map(select(. != ""))')
jq -n \
  --arg path "$wt" --arg main "$main" --argjson served "$served" --arg url "$url" \
  --arg serve_reason "$serve_reason" --argjson env_copied "$env_copied" \
  --argjson copied "$copied_json" --arg vendor "$vendor" --argjson storage_link "$storage_link" \
  --argjson env_testing_copied "$env_testing_copied" --arg database "$database" \
  --arg redis_prefix "$redis_prefix" --arg head "$head" --argjson head_ok "$head_ok" \
  --argjson ok "$ok" --argjson problems "$problems_json" \
  '{path: $path, main: $main, served: $served, url: (if $url == "" then null else $url end),
    serve_reason: (if $serve_reason == "" then null else $serve_reason end),
    env_copied: $env_copied, copied: $copied, vendor: $vendor, storage_link: $storage_link,
    env_testing_copied: $env_testing_copied, database: (if $database == "" then null else $database end),
    redis_prefix: (if $redis_prefix == "" then null else $redis_prefix end),
    head: $head, head_ok: $head_ok, ok: $ok, problems: $problems}'
[ "$ok" = true ] || exit 1
