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
if [ -z "${MIGRATION_PASSPHRASE:-}" ]; then
  printf '  Passphrase (from Proton Pass): '; read -rs MIGRATION_PASSPHRASE; echo
  export MIGRATION_PASSPHRASE
fi
/usr/bin/openssl enc -d -aes-256-cbc -pbkdf2 -iter 600000 -pass env:MIGRATION_PASSPHRASE \
  -in "$bundle" | tar -xzf - -C "$STAGE" || { echo "  Wrong passphrase, or the file is damaged."; exit 1; }
B=$STAGE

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

# ---------------------------------------------------------------------------
step "Credentials"
for p in .zshrc.secrets .aws .aws-personal .netrc .pgpass .npmrc; do restore "$p"; done
[ -f "$HOME/.zshrc.secrets" ] && chmod 600 "$HOME/.zshrc.secrets"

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
  [ -d "$B/.claude-work" ] && restore .claude-work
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
    [ -d "$target" ] && mv "$target" "$target.before-migration"
    mkdir -p "$(dirname "$target")" && cp -Rp "$s" "$target" && echo "  $app: $profile"
  done
done
echo "  If tabs don't reopen: Settings › On startup › Continue where you left off, then restart the browser."

# ---------------------------------------------------------------------------
step "WireGuard"
for z in "$B"/Desktop/*.zip "$B"/Downloads/*.zip; do
  [ -e "$z" ] || continue
  cp "$z" "$HOME/Downloads/" && echo "  ~/Downloads/${z##*/}: in WireGuard, Import Tunnel(s) from File, then delete the zip"
done

# ---------------------------------------------------------------------------
if [ -f "$B/report.txt" ]; then
  step "What the old Mac had that the dotfiles don't track yet"
  cat "$B/report.txt"
  cp "$B/report.txt" "$HOME/Downloads/migration-report.txt"
  echo "  (saved as ~/Downloads/migration-report.txt: add what you want to the repo)"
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

echo
echo "Done. When everything looks right, delete the bundle (here, and on the old Mac): $bundle"
