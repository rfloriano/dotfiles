#!/bin/bash
#
# Run on the NEW Mac, in Terminal, to restore the bundle migrate-out.sh made
# (AirDropped to ~/Downloads, or in iCloud Drive). bootstrap.sh offers to run it:
#
#   ~/workspace/dotfiles/migrate-in.sh [bundle.tgz.enc]
#
# Restores only what's missing here; nothing that exists is overwritten:
# credential files and SSH keys, Claude Code history (merged), browser
# sessions, the WireGuard export; then offers to clone the repos.
# Quit Claude Code, Brave and Chrome first.

set -u
DOTFILES=$(cd "$(dirname "$0")" && pwd -P)
SRC_DIR=${MIGRATION_DIR:-"$HOME/Library/Mobile Documents/com~apple~CloudDocs/dotfiles-migration"}
export PATH="/opt/homebrew/bin:$PATH"
STAGE=$(mktemp -d)
trap 'rm -rf "$STAGE"' EXIT

step() { printf '\n\033[1m› %s\033[0m\n' "$1"; }
running() { [ -z "${MIGRATE_IGNORE_RUNNING:-}" ] && pgrep -xq "$1"; }

# Drop a repo's own outdated email when the gitconfig rules give it one.
use_rule_identity() {
  local_email=$(git -C "$1" config --local user.email) || return 0
  git -C "$1" config --local --unset user.email; name=$(git -C "$1" config --local user.name)
  git -C "$1" config --local --unset user.name 2>/dev/null
  if [ -z "$(git -C "$1" config user.email)" ]; then   # no rule matches: keep the repo's own
    git -C "$1" config --local user.email "$local_email"
    [ -n "$name" ] && git -C "$1" config --local user.name "$name"
  fi
}

# A repo's changed files, leaving out repos nested inside it (those are restored on their own).
own_changes() {
  # With --untracked-files=all git lists files one by one; a folder shows up
  # only when it's a nested repo, and those are skipped.
  git -C "$1" status --porcelain --untracked-files=all 2>/dev/null | while IFS= read -r line; do
    f=${line:3}; f=${f%/}
    [ -e "$1/$f/.git" ] || echo "$line"
  done
}

# After migrate-repos-out.sh copied repos here with rsync: apply the identity
# rules and summarize their unpushed work.
if [ "${1:-}" = --after-rsync ]; then
  WORKSPACE=${WORKSPACE:-$HOME/workspace}
  list="$WORKSPACE/.migration-rsynced.txt"
  [ -s "$list" ] || { echo "Nothing copied by rsync yet ($list is missing)."; exit 0; }
  step "Repos copied by rsync ($(sort -u "$list" | grep -c .))"
  sort -u "$list" | while IFS= read -r rel; do
    r="$WORKSPACE/$rel"
    if [ -e "$r/.migration-incomplete" ]; then echo "  $rel: copy unfinished: run migrate-repos-out.sh again"; continue; fi
    [ -d "$r/.git" ] || { echo "  $rel: missing"; continue; }
    use_rule_identity "$r"
  done
  sort -u "$list" | while IFS= read -r rel; do
    [ -d "$WORKSPACE/$rel/.git" ] && sh "$DOTFILES/git/unpushed-summary.sh" "$WORKSPACE/$rel"
  done | grep -B1 -E '^   ' | grep -v '^--$' | tee "$HOME/Downloads/repos-unpushed.txt"
  echo "(repos with nothing unpushed aren't listed; saved to ~/Downloads/repos-unpushed.txt)"
  mv "$list" "$list.done-$(date +%Y%m%d%H%M)"
  exit 0
fi

ask_passphrase() {
  if [ -z "${MIGRATION_PASSPHRASE:-}" ] && [ -n "${MIGRATION_PASSPHRASE_FILE:-}" ]; then
    MIGRATION_PASSPHRASE=$(cat "$MIGRATION_PASSPHRASE_FILE") || exit 1
  fi
  if [ -z "${MIGRATION_PASSPHRASE:-}" ]; then
    [ -t 0 ] || { echo "  No terminal to ask for the passphrase: set MIGRATION_PASSPHRASE_FILE."; exit 1; }
    printf '  Passphrase (from Proton Pass): '; read -rs MIGRATION_PASSPHRASE; echo
  fi
  export MIGRATION_PASSPHRASE
}

# Repo parts from migrate-repos-out.sh (repos-*-partNN.tgz.enc): restore each in turn.
if [ $# -eq 0 ]; then
  for ph in "$SRC_DIR"/.repos-*.icloud; do [ -e "$ph" ] && brctl download "$ph" 2>/dev/null; done
  parts=$(ls "$HOME"/Downloads/repos-*.tgz.enc "$SRC_DIR"/repos-*.tgz.enc 2>/dev/null | sort)
  if [ -n "$parts" ]; then
    step "Repo parts ($(echo "$parts" | wc -l | tr -d ' '))"
    echo "$parts" | sed 's/^/  /'
    ask_passphrase
    failed=0
    while IFS= read -r part; do "$0" "$part" || failed=$((failed + 1)); done <<PARTS
$parts
PARTS
    [ "$failed" -eq 0 ] && echo "All parts restored. Delete them (here and on the old Mac) when everything looks right." ||
      echo "$failed part(s) failed: see above."
    exit "$failed"
  fi
fi

# ---------------------------------------------------------------------------
step "Finding the bundle"
bundle=${1:-}
# AirDrop puts it in ~/Downloads: that's faster than iCloud, so look there first.
[ -z "$bundle" ] && bundle=$(ls -t "$HOME"/Downloads/migration-*.tgz.enc 2>/dev/null | head -1)
if [ -z "$bundle" ]; then
  # iCloud may hold only a placeholder (.name.icloud) until the file is downloaded.
  for ph in "$SRC_DIR"/.migration-*.icloud; do
    [ -e "$ph" ] && brctl download "$ph" 2>/dev/null
  done
  for _ in $(seq 1 60); do
    bundle=$(ls -t "$SRC_DIR"/migration-*.tgz.enc 2>/dev/null | head -1)
    [ -n "$bundle" ] && break
    ls "$SRC_DIR"/.migration-*.icloud >/dev/null 2>&1 || break
    sleep 5   # still downloading from iCloud
  done
fi
[ -n "$bundle" ] && [ -f "$bundle" ] || {
  echo "  No bundle in ~/Downloads or $SRC_DIR. AirDrop it, sign in to iCloud, or pass the file: migrate-in.sh <bundle>"; exit 1; }
echo "  $bundle"

step "Decrypting"
ask_passphrase
/usr/bin/openssl enc -d -aes-256-cbc -pbkdf2 -iter 600000 -pass env:MIGRATION_PASSPHRASE \
  -in "$bundle" | tar -xzf - -C "$STAGE" || { echo "  Wrong passphrase, or the file is damaged."; exit 1; }
B=$STAGE
KIND=$(cat "$B/bundle-kind" 2>/dev/null || echo full)   # full (migrate-out.sh) or repos (migrate-repos-out.sh)

restore() { # path relative to ~: copy it over only if it isn't here yet
  [ -e "$B/$1" ] || return 0
  if [ -e "$HOME/$1" ]; then
    if [ -d "$HOME/$1" ]; then echo "  ~/$1 is already here: kept"
    elif ! cmp -s "$B/$1" "$HOME/$1"; then echo "  kept this Mac's ~/$1 (differs from the old Mac's)"; fi
    return 0
  fi
  mkdir -p "$(dirname "$HOME/$1")"
  cp -Rp "$B/$1" "$HOME/$1" && echo "  ~/$1"
}

if [ "$KIND" = full ]; then
# ---------------------------------------------------------------------------
step "Credentials"
for p in .zshrc.secrets .aws .aws-personal .netrc .pgpass .npmrc; do restore "$p"; done
for f in .zshrc.secrets .netrc .pgpass .npmrc; do [ -f "$HOME/$f" ] && chmod 600 "$HOME/$f"; done
for d in .aws .aws-personal; do [ -d "$HOME/$d" ] && chmod -R go-rwx "$HOME/$d"; done

step "SSH keys"
mkdir -p "$HOME/.ssh" && chmod 700 "$HOME/.ssh"
for k in "$B"/.ssh/*; do
  [ -e "$k" ] || continue
  restore ".ssh/${k##*/}"
  case ${k##*/} in known_hosts) ;; *) chmod 600 "$HOME/.ssh/${k##*/}" ;; esac
done
gh_keys=()
for k in id_ed25519_rfloriano id_rsilva_wavelo; do [ -f "$HOME/.ssh/$k" ] && gh_keys+=("$HOME/.ssh/$k"); done
if [ ${#gh_keys[@]} -gt 0 ] && [ -t 0 ]; then
  echo "  Storing the GitHub keys' passphrases in the keychain (asks for each once):"
  ssh-add --apple-use-keychain "${gh_keys[@]}"
fi

# ---------------------------------------------------------------------------
step "Claude Code history"
if [ ! -d "$B/.claude" ]; then
  echo "  none in the bundle"
elif running claude; then
  echo "  Claude Code is running: quit every session and run migrate-in.sh again for this part."
else
  # Work profile: all of it on a fresh Mac; otherwise add only what's missing.
  if [ -d "$B/.claude-work" ]; then
    if [ -e "$HOME/.claude-work" ]; then
      rsync -a --ignore-existing --exclude 'sessions/' --exclude 'history.jsonl' "$B/.claude-work/" "$HOME/.claude-work/"
      if [ -f "$B/.claude-work/history.jsonl" ]; then
        cat "$B/.claude-work/history.jsonl" "$HOME/.claude-work/history.jsonl" 2>/dev/null | awk '!seen[$0]++' \
          > "$HOME/.claude-work/history.jsonl.new" && chmod 600 "$HOME/.claude-work/history.jsonl.new" &&
          mv "$HOME/.claude-work/history.jsonl.new" "$HOME/.claude-work/history.jsonl"
      fi
      echo "  ~/.claude-work: added what was missing"
    else
      restore .claude-work
    fi
  fi
  mkdir -p "$HOME/.claude"
  # Conversations, memory, skills, plugins: add what's missing. settings.json is tracked in the repo.
  rsync -a --ignore-existing --exclude 'sessions/' --exclude 'settings.json' --exclude 'history.jsonl' \
    "$B/.claude/" "$HOME/.claude/"
  if [ -f "$B/.claude/history.jsonl" ]; then
    cat "$B/.claude/history.jsonl" "$HOME/.claude/history.jsonl" 2>/dev/null | awk '!seen[$0]++' \
      > "$HOME/.claude/history.jsonl.new" && chmod 600 "$HOME/.claude/history.jsonl.new" &&
      mv "$HOME/.claude/history.jsonl.new" "$HOME/.claude/history.jsonl"
  fi
  [ -f "$B/.claude/plugins/known_marketplaces.json" ] &&
    cp "$B/.claude/plugins/known_marketplaces.json" "$HOME/.claude/plugins/known_marketplaces.json"
  if [ -f "$B/.claude.json" ]; then
    if [ -f "$HOME/.claude.json" ]; then
      jq -s '.[1] + {mcpServers: ((.[0].mcpServers // {}) + (.[1].mcpServers // {})),
                     projects:   ((.[0].projects   // {}) + (.[1].projects   // {}))}' \
        "$B/.claude.json" "$HOME/.claude.json" > "$HOME/.claude.json.new" &&
        chmod 600 "$HOME/.claude.json.new" && mv "$HOME/.claude.json.new" "$HOME/.claude.json"
    else
      cp -p "$B/.claude.json" "$HOME/.claude.json"
    fi
  fi
  echo "  $(find "$HOME/.claude/projects" -name '*.jsonl' 2>/dev/null | wc -l | tr -d ' ') conversations in ~/.claude"
fi

# ---------------------------------------------------------------------------
step "Browser sessions (open windows and tabs)"
for pair in "Brave Browser:BraveSoftware/Brave-Browser" "Google Chrome:Google/Chrome"; do
  app=${pair%%:*} dir="Library/Application Support/${pair#*:}"
  [ -d "$B/$dir" ] || continue
  if running "$app"; then echo "  $app is running: quit it and run migrate-in.sh again for this part."; continue; fi
  for s in "$B/$dir"/*/Sessions; do
    profile=$(basename "$(dirname "$s")")
    target="$HOME/$dir/$profile/Sessions"
    if [ -d "$target" ]; then
      # This Mac already has open tabs there: replace them only if asked to.
      answer=n
      if [ -t 0 ]; then
        printf '  %s (%s) already has its own open tabs here. Replace them with the old Mac'"'"'s? [y/N] ' "$app" "$profile"
        read -r answer
      fi
      case $answer in [yY]*) ;; *) echo "  $app: $profile kept as is"; continue ;; esac
      mv "$target" "$target.before-migration"
    fi
    mkdir -p "$(dirname "$target")" && cp -Rp "$s" "$target" && echo "  $app: $profile"
  done
done
echo "  If tabs don't reopen: Settings › On startup › Continue where you left off, then restart the browser."

# ---------------------------------------------------------------------------
step "WireGuard"
for z in "$B"/Migration/*.zip "$B"/Desktop/*.zip "$B"/Downloads/*.zip; do
  [ -e "$z" ] || continue
  cp "$z" "$HOME/Downloads/" && echo "  ~/Downloads/${z##*/}: in WireGuard, Import Tunnel(s) from File, then delete the zip"
done

fi   # end of the full bundle's private files

# ---------------------------------------------------------------------------
if [ -f "$B/report.txt" ]; then
  step "What the old Mac had that the dotfiles don't track yet"
  cat "$B/report.txt"
  cp "$B/report.txt" "$HOME/Downloads/migration-report.txt"
  echo "  (saved as ~/Downloads/migration-report.txt: add what you want to the repo)"
fi



if [ -s "$B/carried-repos.txt" ]; then
  step "Repos carried as they were (unpushed work)"
  WORKSPACE=${WORKSPACE:-$HOME/workspace}
  ws_rel=${WORKSPACE#"$HOME"/}
  while IFS= read -r rel; do
    src="$B/$ws_rel/$rel" dst="$WORKSPACE/$rel"
    [ -d "$src/.git" ] || { echo "  $rel: not in the bundle"; continue; }
    [ "$dst" = "$DOTFILES" ] && { echo "  $rel: this Mac's dotfiles are kept (the old Mac's changes are in the summary)"; continue; }
    if [ -e "$dst" ] && [ "$KIND" = repos ]; then
      echo "  $rel: already here, kept"
      continue
    fi
    if [ -e "$dst" ]; then
      # A fresh clone with nothing of its own is replaced; anything else is kept.
      if [ -d "$dst/.git" ] && [ -z "$(own_changes "$dst")" ] &&
         [ -z "$(git -C "$dst" log --oneline --branches --not --remotes 2>/dev/null | head -1)" ] &&
         [ -z "$(git -C "$dst" stash list 2>/dev/null)" ]; then
        aside="$WORKSPACE/.replaced-by-migration/$rel"
        [ -e "$aside" ] && aside="$aside.$(date +%Y%m%d%H%M%S)"
        mkdir -p "$(dirname "$aside")" && mv "$dst" "$aside"
        echo "  $rel: replaced a fresh clone (kept in ${aside#"$HOME"/})"
      else
        echo "  $rel: kept this Mac's copy (it has its own changes); the old one is in the bundle"
        continue
      fi
    fi
    mkdir -p "$(dirname "$dst")" && mv "$src" "$dst" && use_rule_identity "$dst" && echo "$rel" >> "$B/restored.txt"
    echo "  $rel: $(git -C "$dst" rev-parse --abbrev-ref HEAD), $(git -C "$dst" status --porcelain | wc -l | tr -d ' ') changed, $(git -C "$dst" stash list | wc -l | tr -d ' ') stashed"
  done < <(sort "$B/carried-repos.txt")   # parents before the repos nested in them
fi

if [ -f "$B/repos.tsv" ]; then
  step "Repos"
  cp "$B/repos.tsv" "$HOME/Downloads/repos.tsv"
  sh "$DOTFILES/git/clone-repos.sh" "$HOME/Downloads/repos.tsv" | grep -E '^== |skip|note|warning'
  if [ -t 0 ]; then
    printf '  Clone these now? Duplicates of one repo: edit ~/Downloads/repos.tsv first. [y/N] '
    read -r answer
    case $answer in [yY]*) sh "$DOTFILES/git/clone-repos.sh" "$HOME/Downloads/repos.tsv" --run ;; esac
  fi
fi

touch "$B/restored.txt"
if [ -s "$B/carried-repos.txt" ] && { [ "$KIND" = full ] || [ -s "$B/restored.txt" ]; }; then
  step "Summary: work that isn't on any remote yet (added to ~/Downloads/$([ "$KIND" = repos ] && echo repos || echo migration)-unpushed.txt)"
  WORKSPACE=${WORKSPACE:-$HOME/workspace}
  while IFS= read -r rel; do
    [ -d "$WORKSPACE/$rel/.git" ] && sh "$DOTFILES/git/unpushed-summary.sh" "$WORKSPACE/$rel"
  done < "$([ "$KIND" = repos ] && echo "$B/restored.txt" || echo "$B/carried-repos.txt")" |
    if [ "$KIND" = repos ]; then tee -a "$HOME/Downloads/repos-unpushed.txt"; else tee "$HOME/Downloads/migration-unpushed.txt"; fi
  echo "Push, commit or drop these as you get to them."
fi

[ "$KIND" = repos ] ||
  { echo; echo "Done. When everything looks right, delete the bundle (here, and on the old Mac): $bundle"; }
