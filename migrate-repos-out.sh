#!/bin/bash
#
# Run on the OLD Mac, e.g. overnight: every git repo under ~/workspace, however
# old, packed as it is (whole .git plus tracked and untracked files; files git
# ignores, like node_modules, stay behind) into encrypted parts of up to 10 GB.
# On the new Mac, migrate-in.sh restores the parts, adding only repos it
# doesn't have. Asks nothing once started, so it can run unattended:
#
#   mkdir -p ~/Migration; umask 077; openssl rand -base64 32 > ~/Migration/passphrase.txt
#   MIGRATION_PASSPHRASE_FILE=~/Migration/passphrase.txt \
#     ~/workspace/dotfiles/migrate-repos-out.sh
#
# Settings (environment):
#   MIGRATION_VIA=rsync            no parts: copy each repo straight into the new
#                                  Mac's ~/workspace over SSH (fast, resumable, no
#                                  clicks). Needs MIGRATION_RSYNC_DEST, e.g.
#                                  rfloriano@<new Mac's WIRED IP>:workspace (its
#                                  Wi-Fi address doubles the wireless hops), Remote
#                                  Login on the new Mac, and Homebrew rsync on both.
#                                  MIGRATION_RSYNC_KEY: SSH key to log in with.
#   MIGRATION_VIA=airdrop|icloud   airdrop (default): parts go to ~/Migration (not
#                                  ~/Desktop, which iCloud may sync) and the
#                                  "dotfiles AirDrop" shortcut sends them all at
#                                  the end (one device pick); icloud: parts go to
#                                  iCloud Drive and upload by themselves.
#   MIGRATION_SKIP_LIST=<file>     repo paths (relative to ~/workspace, one per
#                                  line) to leave out, e.g. those the new Mac has.
#   MIGRATION_PART_GB=10           target size of each part before compression.
#   MIGRATION_DIR=<dir>            write the parts here instead (tests).

set -u
DOTFILES=$(cd "$(dirname "$0")" && pwd -P)
WORKSPACE=${WORKSPACE:-$HOME/workspace}
ws_rel=${WORKSPACE#"$HOME"/}
VIA=${MIGRATION_VIA:-airdrop}
PART_BYTES=${MIGRATION_PART_BYTES:-$(( ${MIGRATION_PART_GB:-10} * 1024 * 1024 * 1024 ))}   # bytes override: tests
ICLOUD="$HOME/Library/Mobile Documents/com~apple~CloudDocs/dotfiles-migration"
case $VIA in icloud) DEST=$ICLOUD ;; *) DEST="$HOME/Migration" ;; esac
DEST=${MIGRATION_DIR:-$DEST}
export PATH="/opt/homebrew/bin:$PATH"
STAGE=$(mktemp -d)
trap 'rm -rf "$STAGE"' EXIT

step() { printf '\n\033[1m› %s\033[0m\n' "$1"; }
log() { printf '%s %s\n' "$(date +%H:%M:%S)" "$*"; }

# Passphrase first: nothing below should stop to ask. (rsync needs none: SSH encrypts.)
if [ "$VIA" = rsync ]; then MIGRATION_PASSPHRASE=unused; fi
if [ -z "${MIGRATION_PASSPHRASE:-}" ] && [ -n "${MIGRATION_PASSPHRASE_FILE:-}" ]; then
  MIGRATION_PASSPHRASE=$(cat "$MIGRATION_PASSPHRASE_FILE") || exit 1
fi
if [ -z "${MIGRATION_PASSPHRASE:-}" ]; then
  [ -t 0 ] || { echo "No terminal to ask for a passphrase: set MIGRATION_PASSPHRASE_FILE."; exit 1; }
  while :; do
    printf 'Passphrase (save it in Proton Pass): '; read -rs p1; echo
    printf 'Again: '; read -rs p2; echo
    [ -n "$p1" ] && [ "$p1" = "$p2" ] && break
    echo "They don't match, or it's empty. Try again."
  done
  MIGRATION_PASSPHRASE=$p1
fi
export MIGRATION_PASSPHRASE
[ "$VIA" = rsync ] || mkdir -p "$DEST"

# ---------------------------------------------------------------------------
step "Finding repos under ~/$ws_rel"
dot_rel=${DOTFILES#"$WORKSPACE"/}
find "$WORKSPACE" \( -name node_modules -o -name vendor -o -name .venv -o -name venv \
    -o -name .terraform -o -name Pods -o -name .cache -o -name .claude \) -prune \
  -o -name .git -type d -print -prune 2>/dev/null |
  sed "s#^$WORKSPACE/##; s#/\.git\$##" | sort > "$STAGE/all.txt"
: > "$STAGE/skip.txt"
[ -n "${MIGRATION_SKIP_LIST:-}" ] && sed '/^$/d' "$MIGRATION_SKIP_LIST" | sort -u > "$STAGE/skip.txt"
echo "$dot_rel" >> "$STAGE/skip.txt"
grep -vxF -f "$STAGE/skip.txt" "$STAGE/all.txt" > "$STAGE/todo.txt"
total=$(grep -c . "$STAGE/todo.txt")
echo "  $(grep -c . "$STAGE/all.txt") repos; $((total)) to $([ "$VIA" = rsync ] && echo copy || echo pack), $(( $(grep -c . "$STAGE/all.txt") - total )) left out (already on the new Mac, or dotfiles)"
[ "$total" -gt 0 ] || exit 0

# A repo's files: whole .git plus tracked and untracked files git doesn't ignore,
# leaving out nested repos (each is handled on its own). NUL-separated, relative to
# ~/workspace (rsync) or ~ (tar), per $2.
repo_files() {
  r="$WORKSPACE/$1" prefix=$2
  printf '%s\0' "$prefix$1/.git"
  git -C "$r" ls-files -z --cached --others --exclude-standard 2>/dev/null | while IFS= read -r -d '' f; do
    [ -d "$r/${f%/}/.git" ] && continue
    { [ -e "$r/$f" ] || [ -L "$r/$f" ]; } && printf '%s\0' "$prefix$1/$f"
  done
}

# ---------------------------------------------------------------------------
if [ "$VIA" = rsync ]; then
  RSYNC=$(command -v /opt/homebrew/bin/rsync rsync | head -1)
  "$RSYNC" --version | head -1 | grep -q 'version 3' || { echo "Homebrew rsync is needed: brew install rsync"; exit 1; }
  target=${MIGRATION_RSYNC_DEST:?set MIGRATION_RSYNC_DEST, e.g. rfloriano@rfloriano-mac.local:workspace}
  ssh_cmd="ssh -o BatchMode=yes -o StrictHostKeyChecking=accept-new -o ServerAliveInterval=30${MIGRATION_RSYNC_KEY:+ -o IdentitiesOnly=yes -i $MIGRATION_RSYNC_KEY}"
  case $target in
    *:*) host=${target%%:*} rws=${target#*:}
         on_target() { $ssh_cmd "$host" "cd && $1" </dev/null; }   # ssh would eat the loop's input
         rsync_remote=(--rsync-path=/opt/homebrew/bin/rsync -e "$ssh_cmd") ;;
    *)   rws=$target; on_target() { (cd && eval "$1"); }; rsync_remote=() ;;
  esac
  q() { printf "'%s'" "$(printf '%s' "$1" | sed "s/'/'\\''/g")"; }   # quote for the target's shell
  on_target "mkdir -p $(q "$rws") && echo ok" >/dev/null || { echo "Can't reach $target (Remote Login on? key authorized?)"; exit 1; }

  step "Copying with rsync to $target"
  n=0 copied=0 skipped=0 failed=0
  # The repo list comes in on fd 3, so nothing in the loop (ssh, rsync) can consume it.
  while IFS= read -r rel <&3; do
    n=$((n + 1))
    d="$rws/$rel"
    # Never merge into a repo already there, unless it's one this script left half-copied.
    state=$(on_target "if [ -e $(q "$d/.migration-incomplete") ]; then echo resume; elif [ -e $(q "$d/.git") ]; then echo exists; else echo new; fi")
    if [ "$state" = exists ]; then
      skipped=$((skipped + 1)); log "[$n/$total] $rel: already on the new Mac, left alone"; continue
    fi
    on_target "mkdir -p $(q "$d") && touch $(q "$d/.migration-incomplete")"
    repo_files "$rel" "" > "$STAGE/files"
    if "$RSYNC" -a -r --from0 --files-from="$STAGE/files" ${rsync_remote[@]+"${rsync_remote[@]}"} "$WORKSPACE/" "$target/" 2>"$STAGE/err"; then
      on_target "rm -f $(q "$d/.migration-incomplete") && echo $(q "$rel") >> $(q "$rws/.migration-rsynced.txt")"
      copied=$((copied + 1)); log "[$n/$total] $rel  ($(du -sh "$WORKSPACE/$rel/.git" 2>/dev/null | cut -f1) .git)"
    else
      failed=$((failed + 1)); log "[$n/$total] $rel FAILED: $(head -2 "$STAGE/err" | tr '\n' ' ')"
    fi
  done 3< "$STAGE/todo.txt"
  step "Done: $copied copied, $skipped already there, $failed failed"
  [ "$failed" -eq 0 ] || echo "  Run it again: it resumes the failed and unfinished repos."
  echo "  On the new Mac: ~/workspace/dotfiles/migrate-in.sh --after-rsync (identities and the unpushed-work summary)."
  exit "$failed"
fi

# ---------------------------------------------------------------------------
host=$(scutil --get LocalHostName 2>/dev/null || hostname -s)
stamp=$(date +%Y%m%d-%H%M)
part=0 outputs=() errors=0

start_part() {
  part=$((part + 1))
  tarfile="$STAGE/part.tar"
  : > "$STAGE/carried-repos.txt"
  echo repos > "$STAGE/bundle-kind"
  tar --format pax -cf "$tarfile" -C "$STAGE" bundle-kind
}

finish_part() {
  tar --format pax -rf "$tarfile" -C "$STAGE" carried-repos.txt
  out="$DEST/repos-$host-$stamp-part$(printf '%02d' "$part").tgz.enc"
  gzip -c "$tarfile" | /usr/bin/openssl enc -aes-256-cbc -pbkdf2 -iter 600000 -salt \
    -pass env:MIGRATION_PASSPHRASE -out "$out" || { log "ERROR encrypting part $part"; exit 1; }
  chmod 600 "$out"
  rm -f "$tarfile"
  outputs+=("$out")
  log "part $part done: $(du -h "$out" | cut -f1), $(grep -c . "$STAGE/carried-repos.txt") repos → $out"
}

step "Packing (parts of up to ${MIGRATION_PART_GB:-10} GB before compression)"
start_part
n=0
while IFS= read -r rel; do
  n=$((n + 1))
  r="$WORKSPACE/$rel"
  # Room for this part's archive and its encrypted copy.
  free=$(( $(df -k "$STAGE" | awk 'NR==2{print $4}') * 1024 ))
  if [ "$free" -lt $(( PART_BYTES * 2 + 2 * 1024 * 1024 * 1024 )) ]; then
    log "ERROR: only $((free / 1024 / 1024 / 1024)) GB free; stopping. Packed parts are kept."
    break
  fi
  repo_files "$rel" "$ws_rel/" > "$STAGE/files"
  if (cd "$HOME" && tar --format pax -rf "$tarfile" --null -T "$STAGE/files") 2>"$STAGE/err"; then :; else
    errors=$((errors + 1)); log "WARNING $rel: $(head -3 "$STAGE/err" | tr '\n' ' ')"
  fi
  echo "$rel" >> "$STAGE/carried-repos.txt"
  log "[$n/$total] $rel  (part $part: $(du -h "$tarfile" | cut -f1))"
  if [ "$(stat -f %z "$tarfile")" -ge "$PART_BYTES" ] && [ "$n" -lt "$total" ]; then
    finish_part
    start_part
  fi
done < "$STAGE/todo.txt"
finish_part

# ---------------------------------------------------------------------------
step "Done: ${#outputs[@]} part(s), $n repo(s), $errors warning(s)"
for o in "${outputs[@]}"; do echo "  $(du -h "$o" | cut -f1)  $o"; done
case $VIA in
  airdrop)
    if [ -z "${MIGRATION_DIR:-}" ] && shortcuts list 2>/dev/null | grep -qxF "dotfiles AirDrop"; then
      args=(); for o in "${outputs[@]}"; do args+=(-i "$o"); done
      echo "  AirDrop: pick the new Mac in the window that opens (they land in its ~/Downloads)."
      shortcuts run "dotfiles AirDrop" "${args[@]}"
    elif [ -z "${MIGRATION_DIR:-}" ]; then
      open -R "${outputs[0]}"
      echo "  AirDrop the parts above to the new Mac (no \"dotfiles AirDrop\" shortcut: run osx/shortcuts/install.sh)."
    fi
    ;;
  icloud) echo "  In iCloud Drive (dotfiles-migration): wait until they've uploaded." ;;
esac
echo "  On the new Mac: ~/workspace/dotfiles/migrate-in.sh restores all the parts."
