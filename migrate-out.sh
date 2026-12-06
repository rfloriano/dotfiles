#!/bin/bash
#
# Run on the OLD Mac before switching, in Terminal:
#
#   ~/workspace/dotfiles/migrate-out.sh
#
# Without a terminal (e.g. run by Claude Code), give the passphrase in a file:
#   mkdir -p ~/Migration; umask 077; openssl rand -base64 32 > ~/Migration/passphrase.txt
#   MIGRATION_PASSPHRASE_FILE=~/Migration/passphrase.txt migrate-out.sh
#
# 1. Lists repos with work that isn't on a remote (unpushed commits, changed
#    files, stashes) and packs them as they are, so nothing needs pushing.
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

# Where the bundle goes: AirDrop (saved to ~/Migration, then sent) or iCloud Drive.
# Never ~/Desktop or ~/Documents: with iCloud Desktop & Documents on, they sync.
if [ -n "${MIGRATION_DIR:-}" ]; then
  DEST=$MIGRATION_DIR VIA=folder
elif [ -t 0 ]; then
  printf 'Send the bundle by [1] AirDrop (fast, both Macs nearby) or [2] iCloud Drive? [1] '
  read -r via
  case $via in 2) DEST=$ICLOUD VIA=icloud ;; *) DEST="$HOME/Migration" VIA=airdrop ;; esac
else
  DEST="$HOME/Migration" VIA=airdrop
fi

# ---------------------------------------------------------------------------
step "Repos with work that isn't on a remote"
WORKSPACE=${WORKSPACE:-$HOME/workspace}
sh "$DOTFILES/git/list-recent-repos.sh" 183 "$WORKSPACE" > "$STAGE/repos.tsv"
awk -F'\t' 'NR>1 && ($6>0 || $7>0 || $8>0) {print $2 "\t" $6 "\t" $7 "\t" $8}' "$STAGE/repos.tsv" > "$STAGE/carry.tsv"
: > "$STAGE/carried-repos.txt"
if [ -s "$STAGE/carry.tsv" ]; then
  echo "  These go into the bundle as they are: all branches, stashes and changed files"
  echo "  (files git ignores, like node_modules or build output, stay behind):"
  n=0
  while IFS="$(printf '\t')" read -r rel unpushed dirty stashes; do
    n=$((n + 1))
    size=$(du -sh "$WORKSPACE/$rel/.git" 2>/dev/null | cut -f1)
    printf '  %2d. %-46s %4s unpushed %4s changed %3s stashed  .git %s\n' "$n" "$rel" "$unpushed" "$dirty" "$stashes" "$size"
  done < "$STAGE/carry.tsv"
  echo "  (unpushed counts can be high for branches already merged upstream)"
  # All of them; to leave some out: MIGRATION_LEAVE_OUT="go/a-copy ai/old-checkout" migrate-out.sh
  # The dotfiles repo is never carried: the new Mac clones it and runs from it.
  dot_rel=${DOTFILES#"$WORKSPACE"/}
  while IFS="$(printf '\t')" read -r rel _; do
    case " $dot_rel ${MIGRATION_LEAVE_OUT:-} " in
      *" $rel "*) echo "  leaving out $rel"; echo "$rel" >> "$STAGE/left-out.txt" ;;
      *) echo "$rel" >> "$STAGE/carried-repos.txt" ;;
    esac
  done < "$STAGE/carry.tsv"
else
  echo "  none: every recent repo is pushed"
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

say "== In ~/$(basename "$WORKSPACE") but not in any git repo (not carried by the repo copies)"
# Walk down through folders that only group repos; report what no repo contains.
non_repo() {
  for e in "$1"/* "$1"/.[!.]*; do
    [ -e "$e" ] || [ -L "$e" ] || continue
    case ${e##*/} in .DS_Store|.localized|.migration-*) continue ;; esac
    [ -e "$e/.git" ] && continue                                   # a repo
    if [ -d "$e" ] && [ ! -L "$e" ] && [ -n "$(find "$e" -maxdepth 4 -name .git -print -quit 2>/dev/null)" ]; then
      non_repo "$e"                                                # groups repos: look inside
    else
      size=$(du -sh "$e" 2>/dev/null | cut -f1)
      note=; case ${e#"$WORKSPACE"/} in go/pkg|go/bin|go/pkg/*) note=" (Go cache/tools: skip)" ;; esac
      printf '  %6s  %s%s\n' "$size" "${e#"$WORKSPACE"/}" "$note"
    fi
  done
}
non_repo "$WORKSPACE" | tee -a "$REPORT"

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
for z in Migration/*[Ww]ire[Gg]uard*.zip Desktop/*[Ww]ire[Gg]uard*.zip Downloads/*[Ww]ire[Gg]uard*.zip; do add "$z"; done

# Carried repos: .git plus every tracked and untracked file git doesn't ignore.
: > "$STAGE/repo-files"
ws_rel=${WORKSPACE#"$HOME"/}
while IFS= read -r rel; do
  r="$WORKSPACE/$rel"
  printf '%s\0' "$ws_rel/$rel/.git" >> "$STAGE/repo-files"   # whole .git: refs, stashes, objects
  git -C "$r" ls-files -z --cached --others --exclude-standard | while IFS= read -r -d '' f; do
    [ -d "$r/${f%/}/.git" ] && continue   # a nested repo: packed on its own
    { [ -e "$r/$f" ] || [ -L "$r/$f" ]; } && printf '%s\0' "$ws_rel/$rel/$f"
  done >> "$STAGE/repo-files"
  echo "  ~/$ws_rel/$rel"
done < "$STAGE/carried-repos.txt"

TAR_EXCLUDES=(--exclude='.claude*/cache' --exclude='.claude*/telemetry' --exclude='.claude*/shell-snapshots'
              --exclude='.claude*/session-env' --exclude='.claude*/statsig' --exclude='.claude*/sessions')
# Built in steps (tar can append only to an uncompressed archive), then compressed.
# pax: no limit on path or symlink length (older macOS tar appends in ustar otherwise).
# A file that can't be read is reported, and the rest is still packed.
: > "$STAGE/tar.err"
touch "$STAGE/left-out.txt"
tar --format pax -cf "$STAGE/bundle.tar" -C "$STAGE" repos.tsv report.txt carried-repos.txt 2>>"$STAGE/tar.err"
[ ${#paths[@]} -eq 0 ] || tar --format pax -rf "$STAGE/bundle.tar" "${TAR_EXCLUDES[@]}" "${paths[@]}" 2>>"$STAGE/tar.err"
[ ! -s "$STAGE/repo-files" ] || tar --format pax -rf "$STAGE/bundle.tar" --null -T "$STAGE/repo-files" 2>>"$STAGE/tar.err"
if [ -s "$STAGE/tar.err" ]; then
  sed 's/^/  /' "$STAGE/tar.err"
  echo "  Some files couldn't be read (Full Disk Access for this terminal?). The rest is packed."
fi
gzip -c "$STAGE/bundle.tar" > "$STAGE/bundle.tgz" && rm "$STAGE/bundle.tar" || exit 1
echo "  $(du -h "$STAGE/bundle.tgz" | cut -f1) before encryption"

# ---------------------------------------------------------------------------
step "Encrypting"
if [ -z "${MIGRATION_PASSPHRASE:-}" ] && [ -n "${MIGRATION_PASSPHRASE_FILE:-}" ]; then
  MIGRATION_PASSPHRASE=$(cat "$MIGRATION_PASSPHRASE_FILE") || exit 1
  export MIGRATION_PASSPHRASE
fi
if [ -z "${MIGRATION_PASSPHRASE:-}" ] && [ ! -t 0 ]; then
  echo "  No terminal to ask for a passphrase: set MIGRATION_PASSPHRASE_FILE to a file holding it."
  exit 1
fi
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

# ---------------------------------------------------------------------------
if [ -s "$STAGE/carried-repos.txt" ] || [ -s "$STAGE/left-out.txt" ]; then
  step "Summary: work that isn't on any remote"
  if [ -s "$STAGE/carried-repos.txt" ]; then
    echo "In the bundle (restored as is on the new Mac):"
    while IFS= read -r rel; do sh "$DOTFILES/git/unpushed-summary.sh" "$WORKSPACE/$rel"; done < "$STAGE/carried-repos.txt"
  fi
  if [ -s "$STAGE/left-out.txt" ]; then
    echo
    echo "LEFT OUT, so only on this Mac: push it or keep this Mac until you have:"
    while IFS= read -r rel; do sh "$DOTFILES/git/unpushed-summary.sh" "$WORKSPACE/$rel"; done < "$STAGE/left-out.txt"
  fi
fi
