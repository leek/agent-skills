#!/bin/bash
# Remove the main checkout's leftover copy of .scratch/<slug> once a branch holds it, so
# pulling the default branch after the merge does not stop on "untracked working tree files
# would be overwritten" or "your local changes would be overwritten".
#
# Usage: scratch-tidy.sh <slug> <ref>
#   <slug>: one directory name under .scratch/ (the rule start-branch.sh and
#           publish-spec.sh use). <ref>: the branch that now holds the effort (the
#           integration branch, or docs/<slug>-spec). Run anywhere inside the repository;
#           it always works on the main checkout (the first `git worktree list` entry).
#
# A file goes only when its exact content is saved on <ref>: its blob is the one <ref> has
# at that path now or at any earlier commit of <ref> that changed that path (a ticket claimed
# or resolved on the branch since keeps its older copy in that history). Per file:
#   - untracked: deleted.
#   - tracked and modified: restored to the main checkout's HEAD (`git checkout --`); the
#     branch's newer copy arrives with the merge.
#   - a symlink, or content <ref> never held: kept and listed (unsaved work stays).
#   - .DS_Store (Finder metadata): deleted.
# Directories left empty are removed. Files tracked and unmodified are never touched.
#
# Output: one JSON line {"dir", "ref", "deleted": [...], "restored": [...], "kept": [...]}.
# Exit: 0 done (kept files are not an error); 2 usage error or <ref> missing.

set -e

usage() { echo "Usage: scratch-tidy.sh <slug> <ref>" >&2; exit 2; }
slug=${1:-}; ref=${2:-}
while [ "${slug%/}" != "$slug" ]; do slug=${slug%/}; done
case "$slug" in
  "" | . | -* | */* | *..*) [ -z "$slug" ] || echo "Not a slug (one directory name under .scratch/): $slug" >&2; usage ;;
esac
[ -n "$ref" ] || usage
command -v jq >/dev/null 2>&1 || { echo "scratch-tidy.sh needs jq on PATH" >&2; exit 1; }

main=$(git worktree list --porcelain | awk '/^worktree / && !n++ { print substr($0, 10) }')
git -C "$main" rev-parse --verify -q "$ref^{commit}" >/dev/null || { echo "No such ref: $ref" >&2; exit 2; }
dir=".scratch/$slug"
deleted=(); restored=(); kept=()
json() { [ $# -eq 0 ] && echo '[]' || printf '%s\n' "$@" | jq -Rcs 'split("\n")[:-1]'; }

[ -d "$main/$dir" ] && [ ! -L "$main/.scratch" ] && [ ! -L "$main/$dir" ] || {
  jq -cn --arg d "$dir" --arg r "$ref" '{dir: $d, ref: $r, deleted: [], restored: [], kept: []}'; exit 0; }

saved() {  # saved <path>: the main checkout's bytes at <path> are a blob <ref> has held there
  local blob c
  blob=$(git -C "$main" hash-object -- "$1")
  for c in $(git -C "$main" log --format=%H "$ref" -- "$1"); do
    [ "$(git -C "$main" rev-parse --verify -q "$c:$1" || true)" = "$blob" ] && return 0
  done
  return 1
}

untracked=$(git -C "$main" ls-files -z --others --exclude-standard -- "$dir" | tr '\0' '\n')
modified=$(git -C "$main" ls-files -z --modified -- "$dir" | tr '\0' '\n')

while IFS= read -r p; do
  [ -n "$p" ] || continue
  if [ "$(basename "$p")" = .DS_Store ]; then rm -f "${main:?}/$p"; deleted+=("$p")
  elif [ -L "$main/$p" ] || ! saved "$p"; then kept+=("$p")
  else rm -f "${main:?}/$p"; deleted+=("$p"); fi
done <<< "$untracked"

while IFS= read -r p; do
  [ -n "$p" ] && [ -e "$main/$p" ] || continue
  if [ -L "$main/$p" ] || ! saved "$p"; then kept+=("$p")
  else git -C "$main" checkout -q -- "$p"; restored+=("$p"); fi
done <<< "$modified"

# Finder metadata git ignores would keep an otherwise empty directory alive.
[ -n "$(find "$main/$dir" -type f ! -name .DS_Store -print -quit)" ] || find "$main/$dir" -name .DS_Store -type f -delete
find "$main/$dir" -depth -type d -empty -delete 2>/dev/null || true

[ ${#kept[@]} -eq 0 ] || echo ">> kept in $main/$dir (not saved on $ref): ${kept[*]}" >&2
jq -cn --arg d "$dir" --arg r "$ref" --argjson del "$(json ${deleted[@]+"${deleted[@]}"})" \
  --argjson res "$(json ${restored[@]+"${restored[@]}"})" --argjson k "$(json ${kept[@]+"${kept[@]}"})" \
  '{dir: $d, ref: $r, deleted: $del, restored: $res, kept: $k}'
