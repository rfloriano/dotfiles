#!/bin/bash
#
# The new Mac's half of migrate.sh, which runs it over SSH:
#
#   ~/workspace/dotfiles/migrate-in.sh --staging ~/.migration-staging
#
# migrate.sh copies ~/workspace and the home folders straight into place; what
# needs merging arrives in the staging folder, and this script:
#   - merges Claude Code history and settings, shell histories, known_hosts
#   - restores browser sessions (open tabs) when the browser has none yet
#   - applies the macOS settings (migrate/settings.txt) and Finder's dates
#   - makes credential files private
#   - adds the old Mac's own work in repos this Mac already had (branches,
#     tags, stashes it lacks; worktree links)
#   - applies the git identity rules to the copied repos and lists their
#     unpushed work in ~/Migration/unpushed.txt; the report goes to
#     ~/Migration/report.txt
# Parts that need an app closed (Claude Code, a browser) are skipped while it
# runs; run this again later to finish them. Nothing here asks questions.

set -u
DOTFILES=$(cd "$(dirname "$0")" && pwd -P)
WORKSPACE=${WORKSPACE:-$HOME/workspace}
export PATH="/opt/homebrew/bin:$PATH"

# Asked by migrate.sh about a repo this Mac already had (absolute path): reads
# "sha ref" lines, the old Mac's branches, tags, stashes (stash/N) and detached
# worktree commits (wt/<name>), and answers what to bring: "need sha ref" (this
# Mac lacks the commit), "point sha ref" (it has the commit, not the branch or
# tag), then "have sha" for its own tips, which a bundle can leave out.
if [ "${1:-}" = --which-refs ]; then
  r=${2:?repo path}
  while read -r sha ref; do
    if git -C "$r" cat-file -e "$sha" 2>/dev/null; then has=1; else has=0; fi
    case $ref in
      refs/heads/*|refs/tags/*)
        cur=$(git -C "$r" rev-parse -q --verify "$ref")
        if [ -z "$cur" ]; then
          if [ "$has" = 1 ]; then echo "point $sha $ref"; else echo "need $sha $ref"; fi
        elif [ "$cur" != "$sha" ] && [ "$has" = 0 ]; then
          echo "need $sha $ref"
        fi ;;
      *) [ "$has" = 0 ] && echo "need $sha $ref" ;;
    esac
  done
  git -C "$r" for-each-ref --format='have %(objectname)' refs/heads refs/remotes refs/tags | sort -u
  exit 0
fi

[ "${1:-}" = --staging ] && [ -n "${2:-}" ] || { sed -n '3,6p' "$0"; exit 1; }
cd "$HOME" || exit 1
B=$(cd "$2" && pwd -P) || exit 1
H="$B/home"
OUT="$HOME/Migration"; mkdir -p "$OUT" && chmod 700 "$OUT"
pending=0

step() { printf '\n\033[1m› %s\033[0m\n' "$1"; }
running() { [ -z "${MIGRATE_IGNORE_RUNNING:-}" ] && pgrep -xq "$1"; }

# Apply the gitconfig identity rules: drop a repo's own email when a rule gives one.
use_rule_identity() {
  local_email=$(git -C "$1" config --local user.email) || return 0
  name=$(git -C "$1" config --local user.name)
  git -C "$1" config --local --unset user.email; git -C "$1" config --local --unset user.name 2>/dev/null
  if [ -z "$(git -C "$1" config user.email)" ]; then   # no rule matches: keep the repo's own
    git -C "$1" config --local user.email "$local_email"
    [ -n "$name" ] && git -C "$1" config --local user.name "$name"
  fi
}

# ---------------------------------------------------------------------------
step "Shell histories and known_hosts"
for f in "$H"/.*_history "$H"/.lesshst; do
  [ -f "$f" ] || continue
  n=${f##*/}
  if [ -f "$HOME/$n" ]; then
    cat "$f" "$HOME/$n" | awk '!seen[$0]++' > "$HOME/$n.merged" && mv "$HOME/$n.merged" "$HOME/$n"   # old first; a rerun adds nothing
  else
    mv "$f" "$HOME/$n"
  fi
  chmod 600 "$HOME/$n"; rm -f "$f"; echo "  ~/$n"
done
if [ -f "$H/.ssh/known_hosts" ]; then
  mkdir -p "$HOME/.ssh" && chmod 700 "$HOME/.ssh"
  cat "$HOME/.ssh/known_hosts" "$H/.ssh/known_hosts" 2>/dev/null | awk '!seen[$0]++' > "$HOME/.ssh/known_hosts.merged" &&
    mv "$HOME/.ssh/known_hosts.merged" "$HOME/.ssh/known_hosts" && chmod 600 "$HOME/.ssh/known_hosts"
  rm -f "$H/.ssh/known_hosts"; echo "  ~/.ssh/known_hosts"
fi

# ---------------------------------------------------------------------------
step "Claude Code history"
merge_claude() { # staged dir, target dir: add what's missing, merge the prompt history
  src=$1 dst=$2
  if [ ! -e "$dst" ]; then mv "$src" "$dst"; return; fi
  rsync -a --ignore-existing --exclude 'settings.json' --exclude 'history.jsonl' "$src/" "$dst/"
  if [ -f "$src/history.jsonl" ]; then
    cat "$src/history.jsonl" "$dst/history.jsonl" 2>/dev/null | awk '!seen[$0]++' > "$dst/history.jsonl.new" &&
      chmod 600 "$dst/history.jsonl.new" && mv "$dst/history.jsonl.new" "$dst/history.jsonl"
  fi
  rm -rf "$src"
}
if [ ! -e "$H/.claude" ] && [ ! -e "$H/.claude-work" ] && [ ! -e "$H/.claude.json" ]; then
  echo "  nothing staged"
elif running claude; then
  echo "  Claude Code is running here: quit every session, then run: $0 --staging $B"
  pending=1
else
  [ -d "$H/.claude" ] && merge_claude "$H/.claude" "$HOME/.claude" && echo "  ~/.claude"
  [ -d "$H/.claude-work" ] && merge_claude "$H/.claude-work" "$HOME/.claude-work" && echo "  ~/.claude-work"
  if [ -f "$H/.claude.json" ]; then
    if [ -f "$HOME/.claude.json" ]; then        # add the old MCP servers and project settings
      jq -s '.[1] + {mcpServers: ((.[0].mcpServers // {}) + (.[1].mcpServers // {})),
                     projects:   ((.[0].projects   // {}) + (.[1].projects   // {}))}' \
        "$H/.claude.json" "$HOME/.claude.json" > "$HOME/.claude.json.new" &&
        chmod 600 "$HOME/.claude.json.new" && mv "$HOME/.claude.json.new" "$HOME/.claude.json"
      rm -f "$H/.claude.json"
    else
      mv "$H/.claude.json" "$HOME/.claude.json"
    fi
    echo "  ~/.claude.json"
  fi
fi

# ---------------------------------------------------------------------------
step "Browser sessions (open windows and tabs)"
for pair in "Brave Browser:BraveSoftware/Brave-Browser" "Google Chrome:Google/Chrome"; do
  app=${pair%%:*} dir="Library/Application Support/${pair#*:}"
  [ -d "$H/$dir" ] || continue
  if running "$app"; then echo "  $app is running: quit it, then run: $0 --staging $B"; pending=1; continue; fi
  for s in "$H/$dir"/*/Sessions; do
    [ -d "$s" ] || continue
    profile=$(basename "$(dirname "$s")")
    target="$HOME/$dir/$profile/Sessions"
    if [ -d "$target" ] && [ -z "${MIGRATION_REPLACE_TABS:-}" ]; then
      echo "  $app ($profile): has its own open tabs here, kept (MIGRATION_REPLACE_TABS=1 replaces them)"
    else
      [ -d "$target" ] && mv "$target" "$target.before-migration"
      mkdir -p "$(dirname "$target")" && cp -Rp "$s" "$target" && echo "  $app: $profile"
    fi
    rm -rf "$s"
  done
done

# ---------------------------------------------------------------------------
step "macOS settings"
if [ -d "$B/settings" ] && [ -z "${MIGRATION_SKIP_SETTINGS:-}" ]; then
  /usr/bin/python3 -I "$DOTFILES/migrate/settings.py" apply "$B/settings"
  mkdir -p "$HOME/Desktop/Screenshots" 2>/dev/null
  killall Dock Finder SystemUIServer 2>/dev/null
  rm -rf "$B/settings"
fi

step "Finder dates (Date Added, created)"
for t in "$B"/dates/*.tsv; do
  [ -f "$t" ] || continue
  folder=$(basename "$t" .tsv)
  [ -d "$HOME/$folder" ] || continue
  printf '  %-20s ' "$folder"
  /usr/bin/python3 -I "$DOTFILES/migrate-dates.py" apply "$HOME/$folder" "$t" 2>/dev/null && rm -f "$t"
done

step "Credentials: private to you"
for p in .zshrc.secrets .aws .aws-personal .netrc .pgpass .npmrc .pypirc .gnupg .kube .serpro .cisco .anyconnect .vpn \
         .config .codex .gemini .okfgo .notebooklm .openclaw .hermes .nanit-data .simple-clinic.yml .nomad .ssh; do
  [ -e "$HOME/$p" ] && chmod -R go-rwx "$HOME/$p"
done
echo "  done"

for z in "$H"/Migration/*.zip; do [ -f "$z" ] && mv "$z" "$OUT/" && echo "  ~/Migration/${z##*/}: WireGuard, Import Tunnel(s) from File"; done

# ---------------------------------------------------------------------------
# Repos this Mac already had: the old Mac's work it lacked (see migrate.sh). A
# branch or tag whose name is taken here arrives as old-mac/<name>; stashes go
# on top of this Mac's own; a detached worktree's commit becomes old-mac/<name>.
if [ -s "$B/bundles/list.txt" ]; then
  step "The old Mac's work in repos this Mac already had"
  while IFS=$'\t' read -r n rel; do
    r="$HOME/$rel"; [ -d "$r/.git" ] || continue
    if [ -f "$B/bundles/$n.bundle" ] && ! git -C "$r" fetch -q "$B/bundles/$n.bundle" 'refs/old-mac/*:refs/old-mac/*'; then
      echo "  $rel: couldn't read its bundle"; continue
    fi
    added="" stashes=""
    while read -r sha ref; do
      case $ref in
        refs/heads/*|refs/tags/*)
          kind=${ref#refs/}; kind=${kind%%/*}; name=${ref#refs/"$kind"/}
          if git -C "$r" update-ref "$ref" "$sha" "" 2>/dev/null; then added="$added $name"
          elif git -C "$r" update-ref "refs/$kind/old-mac/$name" "$sha" "" 2>/dev/null; then added="$added old-mac/$name"; fi ;;
        stash/*) stashes="$stashes ${ref#stash/}:$sha" ;;
        wt/*) git -C "$r" update-ref "refs/heads/old-mac/${ref#wt/}" "$sha" "" 2>/dev/null && added="$added old-mac/${ref#wt/}" ;;
      esac
    done < "$B/bundles/$n.refs"
    for s in $(printf '%s\n' $stashes | sort -t: -k1,1rn); do       # oldest first, so the order is kept
      git -C "$r" stash store -m "$(git -C "$r" log -1 --format=%s "${s#*:}")" "${s#*:}" 2>/dev/null && added="$added stash"
    done
    git -C "$r" for-each-ref --format='%(refname)' refs/old-mac | while read -r x; do git -C "$r" update-ref -d "$x"; done
    echo "  ~/$rel:${added:- nothing new}"
  done < "$B/bundles/list.txt"
  while IFS=$'\t' read -r rel wt; do
    git -C "$HOME/$rel" worktree repair "$HOME/$wt" >/dev/null 2>&1 && echo "  worktree ~/$wt relinked"
  done < "$B/bundles/worktrees.txt"
  rm -rf "$B/bundles"
fi

if [ -f "$B/repos.txt" ]; then
  step "Copied repos: identity rules, unpushed work"
  n=0
  while IFS= read -r rel; do
    [ -d "$WORKSPACE/$rel/.git" ] && use_rule_identity "$WORKSPACE/$rel" && n=$((n + 1))
  done < "$B/repos.txt"
  while IFS= read -r rel; do
    [ -d "$WORKSPACE/$rel/.git" ] && sh "$DOTFILES/git/unpushed-summary.sh" "$WORKSPACE/$rel"
  done < "$B/repos.txt" | grep -B1 -E '^   ' | grep -v '^--$' > "$OUT/unpushed.txt"
  echo "  $n repos; $(grep -c '^== ' "$OUT/unpushed.txt") with work that isn't on a remote: ~/Migration/unpushed.txt"
  rm -f "$B/repos.txt"
fi
[ -f "$B/report.txt" ] && mv "$B/report.txt" "$OUT/report.txt" && echo "  report: ~/Migration/report.txt"

# ---------------------------------------------------------------------------
if [ "$pending" = 0 ]; then
  rm -rf "$B"
  step "New Mac: done"
else
  step "Almost done: finish the parts above, then run $0 --staging $B"
fi
