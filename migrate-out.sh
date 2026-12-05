#!/bin/bash
#
# Run on the OLD Mac before switching, in Terminal:
#
#   ~/workspace/dotfiles/migrate-out.sh
#
# 1. Lists repos with work that isn't pushed, and waits while you push it.
# 2. Reports what this repo doesn't track yet (apps, macOS settings, Dock).
# 3. Packs the private files the repo can't hold (Claude Code history,
#    credentials, SSH private keys, browser sessions, WireGuard export),
#    encrypts them with a passphrase and hands the bundle over by AirDrop
#    (fastest) or iCloud Drive. Keep the passphrase in Proton Pass.
#    migrate-in.sh restores it.
#
# Quit Claude Code, Brave and Chrome first. The terminal needs Full Disk
# Access for the browser sessions.

set -u
DOTFILES=$(cd "$(dirname "$0")" && pwd -P)
ICLOUD="$HOME/Library/Mobile Documents/com~apple~CloudDocs/dotfiles-migration"
export PATH="/opt/homebrew/bin:$PATH"
STAGE=$(mktemp -d)
trap 'rm -rf "$STAGE"' EXIT
REPORT="$STAGE/report.txt"

step() { printf '\n\033[1m› %s\033[0m\n' "$1"; }
say() { echo "$*" | tee -a "$REPORT"; }

# Where the bundle goes: AirDrop (saved to the Desktop, then sent) or iCloud Drive.
if [ -n "${MIGRATION_DIR:-}" ]; then
  DEST=$MIGRATION_DIR VIA=folder
elif [ -t 0 ]; then
  printf 'Send the bundle by [1] AirDrop (fast, both Macs nearby) or [2] iCloud Drive? [1] '
  read -r via
  case $via in 2) DEST=$ICLOUD VIA=icloud ;; *) DEST="$HOME/Desktop" VIA=airdrop ;; esac
else
  DEST="$HOME/Desktop" VIA=airdrop
fi

# ---------------------------------------------------------------------------
step "Repos with work that isn't pushed"
sh "$DOTFILES/git/list-recent-repos.sh" > "$STAGE/repos.tsv"
awk -F'\t' 'NR>1 && ($6>0 || $7>0 || $8>0) {printf "  %-50s %4s unpushed %4s changed %3s stashed\n", $2, $6, $7, $8}' "$STAGE/repos.tsv"
echo "  A fresh clone only gets what's on a remote. Push what you need (a wip/ branch is fine)."
echo "  Unpushed counts can be high for branches already merged upstream."
if [ -t 0 ] && [ -z "${MIGRATION_PASSPHRASE:-}" ]; then
  printf '  Press Enter to continue when done. '; read -r _
  sh "$DOTFILES/git/list-recent-repos.sh" > "$STAGE/repos.tsv"   # again, after pushing
fi

# ---------------------------------------------------------------------------
step "What the dotfiles don't track yet (saved in the bundle as report.txt)"
: > "$REPORT"

say "== Installed but not in the Brewfile"
if command -v brew >/dev/null; then
  brew bundle dump --file=- --no-vscode 2>/dev/null | grep -E "^(brew|cask|mas|tap) " |
    sed -E 's/, (link|args|restart_service).*//' | sort > "$STAGE/installed.txt"
  grep -E "^(brew|cask|mas|tap) " "$DOTFILES/Brewfile" | sed -E 's/, (link|args|restart_service).*//' |
    sed "s/'/\"/g" | sort > "$STAGE/tracked.txt"
  comm -23 "$STAGE/installed.txt" "$STAGE/tracked.txt" | sed 's/^/  /' | tee -a "$REPORT"
fi

say "== Apps in /Applications that Homebrew and the App Store don't manage"
{
  brew info --cask --installed --json=v2 2>/dev/null | jq -r '.casks[].artifacts[]? | objects | .app[]? | strings' 2>/dev/null
  mas list 2>/dev/null | sed -E 's/^ *[0-9]+ +//; s/ +\(.*$//' | sed 's/$/.app/'
} | sort -u > "$STAGE/managed.txt"
sed -i '' 's/\.app$//' "$STAGE/managed.txt"
for app in /Applications/*.app; do
  name=${app##*/}; name=${name%.app}
  case $name in Safari) continue ;; esac   # part of macOS
  managed=
  while IFS= read -r m; do
    [ -n "$m" ] && case $name in "$m"*) managed=1; break ;; esac
  done < "$STAGE/managed.txt"
  [ -n "$managed" ] || echo "  $name"
done | tee -a "$REPORT"
say "  (apps a Homebrew .pkg installs, like Google Drive or Logi Options+, can show up here too)"

say "== macOS settings that differ from osx/install.sh (value here, then the script's)"
grep -E '^defaults( -currentHost)? write ' "$DOTFILES/osx/install.sh" | while read -r line; do
  set -- $line
  host=; [ "$2" = "-currentHost" ] && { host=-currentHost; shift; }
  domain=$3 key=$4 want=${6:-}
  case $domain in NSGlobalDomain|-g) domain=-g ;; esac
  key=${key//\"/}; want=${want//\"/}
  case $want in true) want=1 ;; false) want=0 ;; esac
  have=$(defaults $host read "$domain" "$key" 2>/dev/null | tr -d ' \n()') || have="(unset)"
  [ -n "$have" ] || have="(unset)"
  [ "$have" = "$want" ] || [ -z "$want" ] || say "  $domain $key: $have (script: $want)"
done

say "== Dock apps here (osx/dock.sh has the tracked order)"
if command -v dockutil >/dev/null; then
  dockutil --list | cut -f1,3 | sed 's/^/  /' | tee -a "$REPORT"
else
  defaults read com.apple.dock persistent-apps | grep '"file-label"' | sed -E 's/.*= "?([^";]*)"?;/  \1/' | tee -a "$REPORT"
fi

# ---------------------------------------------------------------------------
step "Packing the private files"
cd "$HOME" || exit 1
paths=()
add() { for p in "$@"; do [ -e "$p" ] && paths+=("$p") && echo "  $p"; done; }

add .zshrc.secrets .aws .aws-personal .netrc .pgpass .npmrc
for k in .ssh/id_* .ssh/*_id_rsa .ssh/known_hosts; do
  case $k in *.pub|*.bak*) ;; *) add "$k" ;; esac
done
if pgrep -xq claude; then
  echo "  Claude Code is running: its history may be mid-write. Quit it for a clean copy."
fi
add .claude .claude-work .claude.json
for s in "Library/Application Support/BraveSoftware/Brave-Browser"/*/Sessions \
         "Library/Application Support/Google/Chrome"/*/Sessions; do
  add "$s"
done
for z in Desktop/*WireGuard*.zip Downloads/*WireGuard*.zip Desktop/*wireguard*.zip; do add "$z"; done
[ ${#paths[@]} -gt 0 ] || paths=(.zshrc)   # tar needs one path; repos.tsv and report.txt follow

tar -czf "$STAGE/bundle.tgz" \
  --exclude='.claude*/cache' --exclude='.claude*/telemetry' --exclude='.claude*/shell-snapshots' \
  --exclude='.claude*/session-env' --exclude='.claude*/statsig' --exclude='.claude*/sessions' \
  "${paths[@]}" -C "$STAGE" repos.tsv report.txt 2>"$STAGE/tar.err" ||
  { cat "$STAGE/tar.err"; echo "  Some files couldn't be read (Full Disk Access?)"; }
echo "  $(du -h "$STAGE/bundle.tgz" | cut -f1) before encryption"

# ---------------------------------------------------------------------------
step "Encrypting"
if [ -z "${MIGRATION_PASSPHRASE:-}" ]; then
  while :; do
    printf '  Passphrase (save it in Proton Pass): '; read -rs p1; echo
    printf '  Again: '; read -rs p2; echo
    [ -n "$p1" ] && [ "$p1" = "$p2" ] && break
    echo "  They don't match, or it's empty. Try again."
  done
  export MIGRATION_PASSPHRASE=$p1
fi
mkdir -p "$DEST"
out="$DEST/migration-$(scutil --get LocalHostName 2>/dev/null || hostname -s)-$(date +%Y%m%d-%H%M).tgz.enc"
/usr/bin/openssl enc -aes-256-cbc -pbkdf2 -iter 600000 -salt -pass env:MIGRATION_PASSPHRASE \
  -in "$STAGE/bundle.tgz" -out "$out" || exit 1
chmod 600 "$out"
echo "  Saved $out"
case $VIA in
  airdrop)
    open -R "$out"
    open "/System/Library/CoreServices/Finder.app/Contents/Applications/AirDrop.app" 2>/dev/null
    echo "  AirDrop it to the new Mac: drag it from the Finder window onto the new Mac in AirDrop"
    echo "  (or right-click › Share › AirDrop). It lands in the new Mac's ~/Downloads."
    ;;
  icloud) echo "  Wait until iCloud has uploaded it (no cloud-arrow on it in Finder) before switching." ;;
esac
echo "  On the new Mac, bootstrap.sh runs migrate-in.sh, which restores it."
echo "  Delete the bundle on both Macs once it's restored."
