#!/bin/bash
# SessionStart: in a linked git worktree of a Laravel app that has no real vendor/ yet
# (`claude --worktree`, or a session opened in a recipe's .claude/worktrees/<name>),
# point the agent at laravel-herd-worktrees' "Bootstrap a bare worktree" before it runs anything.
# Runs at the start of every session in every repo, so every other path exits 0 at once.
# WorktreeCreate cannot do this: it replaces git's worktree creation and plugins cannot register it.
set -e

is_bare_worktree() {  # is_bare_worktree <dir>
  local dir=$1 gitdir
  [[ -n "$dir" && -f "$dir/.git" ]] || return 1  # a linked worktree has a .git file; the main checkout has a directory
  grep -qE '^gitdir:[[:space:]]+' "$dir/.git" 2>/dev/null || return 1
  # A submodule's gitdir is <...>/.git/modules/<name>; a linked worktree's is <...>/.git/worktrees/<name>,
  # even when its repo sits under a directory named modules/.
  gitdir=$(sed -n 's/^gitdir:[[:space:]]*//p' "$dir/.git" | head -n 1)
  # Only a `.git/worktrees/` segment marks a worktree: a submodule may be named worktrees/.
  if [[ "$gitdir" == *.git/modules/* && "$gitdir" != *.git/worktrees/* ]]; then
    return 1  # git submodule, not a linked worktree
  fi
  # A symlinked vendor/ (the worktree.symlinkDirectories setting) is not a usable one.
  [[ -f "$dir/artisan" && -f "$dir/composer.json" ]] && [[ -L "$dir/vendor" || ! -e "$dir/vendor" ]]
}

# The hook input's cwd comes first: in a desktop app worktree session CLAUDE_PROJECT_DIR is
# the main checkout, and only cwd names the worktree.
cwd=""
if [[ ! -t 0 ]] && command -v jq >/dev/null 2>&1; then
  cwd=$(jq -r '.cwd // empty' 2>/dev/null || true)
fi

for dir in "$cwd" "${CLAUDE_PROJECT_DIR:-$PWD}"; do
  is_bare_worktree "$dir" || continue
  if [[ -L "$dir/vendor" ]]; then
    echo "This session is in a git worktree of a Laravel app ($dir) whose vendor/ is a symlink, so tests and artisan would run the main checkout's code. Before running them, delete the link (\`rm vendor\`, no trailing slash), then make the worktree runnable with the laravel-herd-worktrees skill's \"Bootstrap a bare worktree\" section."
  else
    echo "This session is in a bare git worktree of a Laravel app ($dir): no vendor/ yet, and likely no .env. Before running tests, artisan, or the app, make it runnable with the laravel-herd-worktrees skill's \"Bootstrap a bare worktree\" section."
  fi
  exit 0
done
