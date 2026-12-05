#!/bin/sh
#
# List the git repos under ~/workspace with activity in the last N days
# (default 183, about 6 months), to recreate them on another Mac.
#
#   sh git/list-recent-repos.sh [days] [root]
#
# Activity is the newest of: HEAD's reflog (commits, checkouts, pulls), the
# newest commit on any local branch, and the newest uncommitted file change.
# It reads only: no fetch, and `git --no-optional-locks` so the index isn't
# rewritten.
#
# Output is tab-separated, newest first, one repo per line:
#   date  path  branch  identity  ssh  unpushed  dirty  stashes  remotes
# - path      relative to root
# - identity  the repo's own user.email (set by `git identity-use`), or "-"
# - ssh       the repo's own core.sshCommand key file, or "-"
# - unpushed  commits on local branches that no remote has
# - remotes   name=url pairs; credentials in URLs are removed
# Repos with no remote can't be cloned: copy them instead.

DAYS=${1:-183}
ROOT=${2:-$HOME/workspace}
CUTOFF=$(( $(date +%s) - DAYS * 86400 ))

newest() { # print the largest of its numeric arguments
  max=0
  for n in "$@"; do
    case $n in ''|*[!0-9]*) continue ;; esac
    [ "$n" -gt "$max" ] && max=$n
  done
  echo "$max"
}

list() {
  find "$ROOT" \( -name node_modules -o -name vendor -o -name .venv -o -name venv \
      -o -name .terraform -o -name Pods -o -name .cache -o -name .claude \) -prune \
    -o -name .git -type d -print -prune 2>/dev/null |
  while IFS= read -r gitdir; do
    repo=${gitdir%/.git}
    g() { git -C "$repo" --no-optional-locks "$@" 2>/dev/null; }

    reflog=$(g log -g -1 --format=%ct)
    branch_commit=$(g for-each-ref --sort=-committerdate --count=1 --format='%(committerdate:unix)' refs/heads)
    dirty_files=$(g status --porcelain | cut -c4- | sed 's/.* -> //' | head -200)
    dirty_mtime=0
    if [ -n "$dirty_files" ]; then
      dirty_mtime=$(printf '%s\n' "$dirty_files" | while IFS= read -r f; do
        [ -e "$repo/$f" ] && stat -f %m "$repo/$f"
      done | sort -n | tail -1)
    fi
    last=$(newest "$reflog" "$branch_commit" "$dirty_mtime")
    [ "$last" -ge "$CUTOFF" ] || continue

    rel=${repo#"$ROOT"/}
    branch=$(g symbolic-ref --short -q HEAD || echo "(detached)")
    identity=$(g config --local user.email || true); [ -n "$identity" ] || identity=-
    ssh=$(g config --local core.sshCommand | sed -n 's/.*-i[[:space:]]*\([^[:space:]]*\).*/\1/p' | xargs -n1 basename 2>/dev/null)
    [ -n "$ssh" ] || ssh=-
    unpushed=$(g rev-list --count --branches --not --remotes); [ -n "$unpushed" ] || unpushed=0
    dirty=$(printf '%s' "$dirty_files" | grep -c . || true)
    stashes=$(g stash list | grep -c . || true)
    remotes=$(g remote -v | awk '$3=="(fetch)"{printf "%s%s=%s", sep, $1, $2; sep=" "}' |
      sed -E 's#(https?://)[^@/ ]+@#\1#g')
    [ -n "$remotes" ] || remotes="(none: copy, can't clone)"

    printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \
      "$last" "$(date -r "$last" +%Y-%m-%d)" "$rel" "$branch" "$identity" "$ssh" \
      "$unpushed" "$dirty" "$stashes" "$remotes"
  done
}

printf 'date\tpath\tbranch\tidentity\tssh\tunpushed\tdirty\tstashes\tremotes\n'
list | sort -rn | cut -f2-
