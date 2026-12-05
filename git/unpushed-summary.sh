#!/bin/sh
#
# For each repo given, show the work that isn't on any remote: local branches
# with unpushed commits, changed files, stashes. Used at the end of
# migrate-out.sh and migrate-in.sh; works on its own too:
#
#   sh git/unpushed-summary.sh ~/workspace/some/repo [...]

for repo in "$@"; do
  [ -d "$repo/.git" ] || { echo "$repo: not a git repo"; continue; }
  g() { git -C "$repo" --no-optional-locks "$@" 2>/dev/null; }
  echo "== ${repo#"$HOME"/}  (on $(g rev-parse --abbrev-ref HEAD))"

  # Branches with commits no remote has.
  g for-each-ref --format='%(refname:short)' refs/heads | while IFS= read -r b; do
    n=$(g rev-list --count "$b" --not --remotes)
    [ "${n:-0}" -gt 0 ] && echo "   branch $b: $n commit(s) not on any remote (last: $(g log -1 --format='%cs %s' "$b"))"
  done

  changed=$(g status --porcelain)
  if [ -n "$changed" ]; then
    total=$(printf '%s\n' "$changed" | wc -l | tr -d ' ')
    echo "   $total changed file(s):"
    printf '%s\n' "$changed" | head -15 | sed 's/^/     /'
    [ "$total" -gt 15 ] && echo "     ... and $((total - 15)) more (git status)"
  fi

  g stash list --format='%gd %cs %s' | sed 's/^/   stash /'
done
