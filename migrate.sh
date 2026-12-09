#!/bin/bash
#
# Move to a new Mac in one command. Run it on the OLD Mac, in Terminal, after
# bootstrap.sh has run on the new Mac (choose "move") and Remote Login is on:
#
#   ~/workspace/dotfiles/migrate.sh               copy everything, restore it, verify it
#   ~/workspace/dotfiles/migrate.sh --check       find the new Mac, set up access, pick the link; copy nothing
#   ~/workspace/dotfiles/migrate.sh --final-check before wiping this Mac: what's missing or changed
#                                                 on the new one, and what data exists only here
#   ~/workspace/dotfiles/migrate.sh --fresh       start over instead of resuming finished phases
#   ~/workspace/dotfiles/migrate.sh --cleanup     remove the temporary access on both Macs
#
# It finds the new Mac by name (Bonjour), confirms its host key, installs a
# temporary SSH key (the new Mac's password once) and picks the fastest link:
# Thunderbolt cable, then Ethernet, then Wi-Fi. It shows what it will copy and
# asks to go on. Then, with rsync over SSH and never overwriting a file the new
# Mac already has:
#   - macOS settings listed in migrate/settings.txt, merged key by key
#   - ~/workspace as it is: every repo (branches, stashes, uncommitted and
#     ignored files) and everything else; repos already on the new Mac are left
#     alone; dotfiles, go/pkg and go/bin are skipped
#   - every folder in ~ except Library and what iCloud syncs (Downloads without
#     installers or what you leave out), plus what migrate/home.txt lists: hidden
#     items, and app settings inside ~/Library (Cursor, VS Code)
#   - Claude Code history, shell histories, browser sessions, known_hosts,
#     merged on the new Mac
#   - Finder's "Date Added" and creation dates of the copied folders
# It runs the new Mac's half (migrate-in.sh) over SSH, then compares both Macs
# and reports anything missing. Finished phases are skipped when run again.
# Logs: ~/Migration/migrate-*.log on both Macs.
#
# Environment, to run it without questions:
#   MIGRATION_TO=user@host         the new Mac (skips finding it)
#   MIGRATION_YES=1                don't ask; take the defaults
#   MIGRATION_HOST_KEY=SHA256:...  the new Mac's host key fingerprint, to confirm it
#                                  without a terminal (on it: ssh-keygen -lf
#                                  /etc/ssh/ssh_host_ed25519_key.pub)
#   MIGRATION_SSH_KEYS=1           also copy ~/.ssh private keys (default: no;
#                                  they come from Proton Pass)
#   MIGRATION_EXCLUDE=<file>       extra paths to leave out, relative to ~,
#                                  e.g. /Downloads/some-huge-dump

set -u
DOTFILES=$(cd "$(dirname "$0")" && pwd -P)
WORKSPACE=${WORKSPACE:-$HOME/workspace}
ws_rel=${WORKSPACE#"$HOME"/}
STATE="$HOME/Migration"                 # this Mac's working files; never synced
STAGE="$STATE/stage"
PHASES="$STATE/phases"
KEY="$HOME/.ssh/migration_rsync"
RSYNC=/opt/homebrew/bin/rsync
MODE=${1:-run}
export PATH="/opt/homebrew/bin:$PATH"
mkdir -p "$STATE" "$PHASES" && chmod 700 "$STATE"
# Everything shown is also logged: run again through tee (a pipe, so the log
# is complete when the script ends).
if [ -z "${MIGRATE_LOG:-}" ]; then
  MIGRATE_LOG="$STATE/migrate-$(date +%Y%m%d-%H%M%S).log"; export MIGRATE_LOG
  "$0" "$@" 2>&1 | tee -a "$MIGRATE_LOG"
  exit "${PIPESTATUS[0]}"
fi
LOG=$MIGRATE_LOG

step() { printf '\n\033[1m› %s\033[0m\n' "$1"; }
die() { echo "$*" >&2; exit 1; }
ask() { # question, default -> answer (default when not interactive)
  if [ -t 0 ] && [ -z "${MIGRATION_YES:-}" ]; then
    printf '%s [%s] ' "$1" "$2" >&2; read -r a </dev/tty; echo "${a:-$2}"
  else
    echo "$2"
  fi
}
q() { printf "'%s'" "$(printf '%s' "$1" | sed "s/'/'\\\\''/g")"; }   # quote for the new Mac's shell
done_phase() { [ -f "$PHASES/$1" ]; }
mark_phase() { date > "$PHASES/$1"; }
human() { awk -v b="$1" 'BEGIN { split("B KB MB GB TB", u); i = 1; while (b >= 1024 && i < 5) { b /= 1024; i++ } printf "%.1f %s", b, u[i] }'; }

SSH_OPTS="-4 -i $KEY -o IdentitiesOnly=yes -o StrictHostKeyChecking=accept-new -o ServerAliveInterval=30 -c aes128-gcm@openssh.com"
ssh_to() { ssh $SSH_OPTS -o BatchMode=yes "$TARGET" "$@"; }
on_new() { # run a shell command on the new Mac, in its home
  ssh_to "export HOME=$(q "$RH")${PASS_ENV:-}; cd \"\$HOME\" && $1" </dev/null
}
keyscan() { ssh-keyscan -4 -t ed25519 "$1" 2>/dev/null | grep -v '^#'; }   # OpenSSH 10 adds a comment line

# Macs on the network or the Thunderbolt cable with Remote Login on: Bonjour
# browse for SSH, skipping this Mac. Prints "name|host.local|cable" lines, the
# one on the cable first ("cable" empty when it isn't on it).
dns_sd() { t=$(mktemp); dns-sd "$@" > "$t" 2>&1 & p=$!; sleep 3; kill $p 2>/dev/null; wait $p 2>/dev/null; cat "$t"; rm -f "$t"; }
find_macs() {
  bidx=$(/usr/bin/python3 -I -c "import socket; print(socket.if_nametoindex('bridge0'))" 2>/dev/null || echo none)
  self=$(scutil --get ComputerName)
  dns_sd -B _ssh._tcp local | awk -v b="$bidx" '$2=="Add" { i=$4; $1=$2=$3=$4=$5=$6=""; sub(/^ +/,""); n[$0]=1; if (i==b) c[$0]=1 }
      END { for (k in n) print (k in c ? "0" : "1") "|" k "|" (k in c ? "cable" : "") }' | sort |
  while IFS='|' read -r _order name cable; do
    [ "$name" = "$self" ] && continue
    h=$(dns_sd -L "$name" _ssh._tcp local | sed -n 's/.*can be reached at \([^:]*\):.*/\1/p' | head -1)
    [ -n "$h" ] && echo "$name|${h%.}|$cable"
  done
}

load_target() { # the recorded new Mac; MIGRATION_TO=user@host overrides it (e.g. cable unplugged, now on Wi-Fi)
  [ -f "$STATE/target" ] || [ -n "${MIGRATION_TO:-}" ] || die "No migration target recorded yet: run migrate.sh first."
  TARGET=${MIGRATION_TO:-$(cat "$STATE/target")}; RH=$(cat "$STATE/target-home" 2>/dev/null || echo '~'); PASS_ENV=""
}

# ---------------------------------------------------------------------------
case $MODE in
  run|--check|--final-check|--cleanup) ;;
  --fresh) rm -rf "$PHASES" "$STATE/workspace-skip.txt" "$STATE/exclude-picked.txt" "$STAGE"; mkdir -p "$PHASES"; MODE=run ;;
  *) sed -n '3,12p' "$0"; exit 1 ;;
esac

if [ "$MODE" = --cleanup ]; then
  load_target
  step "Removing the temporary access ($TARGET)"
  on_new "sed -i '' '/ migration-rsync\$/d' .ssh/authorized_keys 2>/dev/null; [ -s .ssh/authorized_keys ] || rm -f .ssh/authorized_keys; echo '  new Mac: key removed from authorized_keys'" ||
    echo "  Couldn't reach the new Mac: remove the 'migration-rsync' line from its ~/.ssh/authorized_keys by hand."
  rm -f "$KEY" "$KEY.pub" && echo "  this Mac: key deleted"
  ssh-keygen -R "${TARGET#*@}" >/dev/null 2>&1 && echo "  this Mac: known_hosts entry removed"
  rm -f "$STATE/target" "$STATE/target-home"
  echo "  On the new Mac: System Settings › General › Sharing › Remote Login off."
  exit 0
fi

[ -x "$RSYNC" ] && "$RSYNC" --version | head -1 | grep -q 'version 3' || die "Homebrew rsync is needed here: brew install rsync"
caffeinate -i -s -w $$ &                # keep this Mac awake while the script runs

# The lists of what to copy. Rebuilt each run (cheap); the user's picks persist.
plan_lists() {
  mkdir -p "$STAGE"
  skip_top="Library Applications Public Sites Migration $(basename "$WORKSPACE")"
  [ "$(defaults read com.apple.finder FXICloudDriveDesktop 2>/dev/null)" = 1 ] && skip_top="$skip_top Desktop Documents"
  skip_top="$skip_top Pictures"         # the Photos library: iCloud Photos (reported)
  : > "$STAGE/home.txt"; : > "$STATE/exclude.txt"
  for e in "$HOME"/*; do
    n=${e##*/}
    case " $skip_top " in *" $n "*) continue ;; esac
    echo "$n" >> "$STAGE/home.txt"
  done
  sed 's/#.*//;s/[[:space:]]*$//' "$DOTFILES/migrate/home.txt" | while IFS= read -r l; do
    case $l in '') ;; '!'*) echo "/${l#!}" >> "$STATE/exclude.txt" ;; *) [ -e "$HOME/$l" ] && echo "$l" >> "$STAGE/home.txt" ;; esac
  done
  if [ "${MIGRATION_SSH_KEYS:-}" = 1 ]; then
    for k in "$HOME"/.ssh/id_* "$HOME"/.ssh/*_id_*; do
      case $k in *.pub) ;; *) [ -f "$k" ] && echo ".ssh/${k##*/}" >> "$STAGE/home.txt" ;; esac
    done
  fi
  for f in "$HOME"/Downloads/*; do       # installers and disk images stay behind
    case ${f##*/} in *.dmg|*.pkg|*.mpkg|*.iso|*.exe|*.msi|*.apk|*.app|*.xip) echo "/Downloads/${f##*/}" >> "$STATE/exclude.txt" ;; esac
  done
  [ -f "$STATE/exclude-picked.txt" ] && cat "$STATE/exclude-picked.txt" >> "$STATE/exclude.txt"
  [ -n "${MIGRATION_EXCLUDE:-}" ] && grep -v '^#' "$MIGRATION_EXCLUDE" >> "$STATE/exclude.txt"
  echo ".DS_Store" >> "$STATE/exclude.txt"
  find "$WORKSPACE" \( -name node_modules -o -name .venv -o -name venv -o -name .terraform \) -prune \
    -o -name .git -print -prune 2>/dev/null | sed "s#^$WORKSPACE/##; s#/\.git\$##" | sort > "$STAGE/repos-all.txt"
}

# What's on this Mac but not on the new one. Without --ignore-existing it also
# lists files that differ (changed since the copy). Prints itemized lines.
compare() { # extra rsync options...
  "$RSYNC" -a -n --itemize-changes "$@" -e "ssh $SSH_OPTS -o BatchMode=yes" --rsync-path=/opt/homebrew/bin/rsync \
    --exclude-from="$STATE/workspace-skip.txt" "$WORKSPACE/" "$TARGET:$RH/$ws_rel/" 2>/dev/null | sed "s#^\(.\{11\}\) #\1 $ws_rel/#"
  "$RSYNC" -a -n --itemize-changes "$@" -R -r --files-from="$STAGE/home.txt" --exclude-from="$STATE/exclude.txt" \
    -e "ssh $SSH_OPTS -o BatchMode=yes" --rsync-path=/opt/homebrew/bin/rsync "$HOME/" "$TARGET:$RH/" 2>/dev/null
}
missing_only() { grep -E '^(<f|cd|cL|cS|cD)\+\+\+' | grep -vE ' \.migration-'; }
changed_only() { grep -E '^<f[^+]' | grep -vE '/\.git(/|$)'; }   # git's own files change with any use of a repo

# macOS keeps what runs over SSH out of Desktop, Documents, Downloads, Movies,
# Music and Pictures unless the new Mac allows it: then the copy can't write
# there and the comparison can't look inside. Stops with the steps if so.
need_remote_access() {
  blocked=$(ssh_to "cd $(q "$RH") && while IFS= read -r n; do [ -d \"\$n\" ] && ! ls \"\$n\" >/dev/null 2>&1 && echo \"\$n\"; done; true" < "$STAGE/home.txt")
  [ -z "$blocked" ] && return 0
  echo "  macOS on the new Mac keeps SSH out of: $(printf '%s\n' "$blocked" | paste -sd, - | sed 's/,/, /g')"
  echo "  On the new Mac: System Settings › General › Sharing › ⓘ next to Remote Login ›"
  echo "  \"Allow full disk access for remote users\" on. Turn it off again after the migration."
  die "Stopped: run again once that's on."
}

# ---------------------------------------------------------------------------
if [ "$MODE" = --final-check ]; then
  load_target
  ssh_to true || die "The new Mac isn't reachable with the key ($TARGET): is Remote Login still on?"
  [ -f "$STATE/workspace-skip.txt" ] || die "No migration recorded here yet."
  plan_lists
  need_remote_access
  step "Compared with the new Mac (every file; takes a few minutes)"
  compare > "$STATE/final-compare.txt"
  missing=$(missing_only < "$STATE/final-compare.txt" | wc -l | tr -d ' ')
  changed=$(changed_only < "$STATE/final-compare.txt" | wc -l | tr -d ' ')
  echo "  Missing on the new Mac: $missing   Different on both (changed since the copy, on either Mac): $changed"
  [ "$missing" -gt 0 ] && { missing_only < "$STATE/final-compare.txt" | head -15 | sed 's/^/    /'; echo "  Run migrate.sh again to copy what's missing."; }
  [ "$changed" -gt 0 ] && { changed_only < "$STATE/final-compare.txt" | head -15 | sed 's/^/    /'; echo "  (Full list: $STATE/final-compare.txt. The copy never overwrites, so copy a newer version by hand if needed.)"; }
  step "Data that exists only on this Mac (not copied by design)"
  sz() { du -sh "$1" 2>/dev/null | cut -f1; }
  for p in "Library/Application Support/Signal:Signal Desktop history (move with Signal's own transfer)" \
           "Library/Containers/com.docker.docker:Docker Desktop images and volumes" \
           ".ollama/models:Ollama models (most can be pulled again)" \
           "Library/Application Support/OpenEmu:OpenEmu games and saves" \
           "Library/Messages:Messages (comes back from iCloud if Messages in iCloud is on)"; do
    [ -e "$HOME/${p%%:*}" ] && printf '  %7s  %s\n' "$(sz "$HOME/${p%%:*}")" "${p#*:}"
  done
  command -v docker >/dev/null && docker volume ls -q 2>/dev/null | sed 's/^/           docker volume: /'
  command -v ollama >/dev/null && ollama list 2>/dev/null | tail -n +2 | awk '{print "           ollama model: " $1}'
  echo "  $(security dump-keychain login.keychain-db 2>/dev/null | grep -c '^class:') login keychain items: export what isn't in iCloud Keychain (Keychain Access › File › Export)"
  echo "  Biggest folders in ~/Library/Application Support (app data; most syncs or rebuilds):"
  du -sk "$HOME/Library/Application Support"/* 2>/dev/null | sort -rn | head -8 | while read -r k p; do printf '  %7s  %s\n' "$(human $((k * 1024)))" "${p##*/}"; done
  [ -s "$STAGE/report.txt" ] && echo "  Hidden items in ~ that weren't copied: see $STAGE/report.txt"
  echo
  [ "$missing" -eq 0 ] && echo "  Nothing from the copied folders is missing on the new Mac." || echo "  Not safe to wipe yet: $missing item(s) missing."
  exit 0
fi

# ---------------------------------------------------------------------------
step "The new Mac"
picked=""
if [ -n "${MIGRATION_TO:-}" ]; then
  TARGET=$MIGRATION_TO; picked=given
elif [ -f "$STATE/target" ] && [ "$(ask "  Resume the migration to $(cat "$STATE/target")? (y/n)" y)" = y ]; then
  TARGET=$(cat "$STATE/target"); picked=given
else
  echo "  Looking for Macs with Remote Login on (bootstrap.sh turns it on)..."
  macs=$(find_macs)
  host=""
  if [ -n "$macs" ]; then
    printf '%s\n' "$macs" | awk -F'|' '{ printf "  %d. %s%s\n", NR, $1, ($3 == "cable" ? "  (on the Thunderbolt cable)" : "") }'
    pick=$(ask "  Which is the new Mac (the name bootstrap.sh showed)? Number, or 0 to type an address" 1)
    [ "$pick" != 0 ] && host=$(printf '%s\n' "$macs" | sed -n "${pick}p" | cut -d'|' -f2)
  else
    echo "  None found (Remote Login off on the new Mac, or the network blocks Bonjour)."
  fi
  [ -n "$host" ] || host=$(ask "  New Mac's name or address (bootstrap.sh shows them)" "")
  [ -n "$host" ] || die "No new Mac given."
  TARGET="$(ask "  Your user name on the new Mac" "$USER")@$host"
fi
host=${TARGET#*@}

# ---------------------------------------------------------------------------
step "Access"
[ -f "$KEY" ] || ssh-keygen -q -t ed25519 -N "" -C migration-rsync -f "$KEY"
hostkey=$(keyscan "$host")
fp=$(printf '%s\n' "$hostkey" | ssh-keygen -lf - 2>/dev/null | awk '{print $2}')
[ -n "$fp" ] || die "Can't reach $host on port 22: is Remote Login on? (new Mac: System Settings › General › Sharing)"
# Confirm who the new Mac is the first time, even if a key already logs in: a
# server that accepts the key doesn't prove it's your Mac.
if ! ssh-keygen -F "$host" >/dev/null 2>&1; then
  echo "  New Mac's host key: $fp"
  echo "  On the new Mac, this must match: ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub"
  if [ -n "${MIGRATION_HOST_KEY:-}" ]; then
    [ "$MIGRATION_HOST_KEY" = "$fp" ] || die "Stopped: host key isn't MIGRATION_HOST_KEY."
  else
    [ "$(ask "  Does it match? (y/n)" n)" = y ] || die "Stopped: host key not confirmed (without a terminal, set MIGRATION_HOST_KEY=<fingerprint>)."
  fi
  printf '%s\n' "$hostkey" >> "$HOME/.ssh/known_hosts"
fi
if ! ssh_to true 2>/dev/null; then
  echo "  Installing the temporary key: enter the new Mac user's password."
  ssh-copy-id -i "$KEY.pub" -o AddressFamily=inet "$TARGET" >/dev/null || die "Couldn't install the key."
  # Only this Mac may use it (any of its addresses, cable included), and only to run commands.
  from=$( { ifconfig | awk '/inet /{print $2}' | grep -v '^127\.' | grep -v '^169\.254\.'; echo '169.254.*'; } | paste -sd, -)
  ssh_to "sed -i '' 's|^ssh-ed25519 \\(.*\\) migration-rsync\$|from=\"$from\",restrict ssh-ed25519 \\1 migration-rsync|' ~/.ssh/authorized_keys" ||
    die "Couldn't restrict the key."
fi
ssh_to true || die "The key doesn't work."
RH=${MIGRATION_TARGET_HOME:-$(ssh_to 'printf %s "$HOME"')}

# ---------------------------------------------------------------------------
if [ -z "$picked" ]; then
  step "Fastest link: Thunderbolt cable, then Ethernet, then Wi-Fi"
  best=""
  while IFS='|' read -r _rank kind dev ip; do
    [ -n "$ip" ] || continue
    [ "$kind" = thunderbolt ] && [ -z "$(ipconfig getifaddr bridge0 2>/dev/null)" ] && continue   # no cable here
    nc -z -G 3 "$ip" 22 >/dev/null 2>&1 || continue
    best="$kind|$dev|$ip"; break
  done <<EOF2
$(ssh_to "sh $(q "$RH")/workspace/dotfiles/migrate/addresses.sh --machine")
EOF2
  if [ -n "$best" ]; then
    IFS='|' read -r kind dev ip <<EOF2
$best
EOF2
    case $kind in thunderbolt) label="Thunderbolt cable" ;; ethernet) label="Ethernet" ;; *) label="Wi-Fi" ;; esac
    echo "  $label: $ip ($dev on the new Mac)"
    if [ "$(ask "  Same address bootstrap.sh showed on the new Mac for $label? (y/n)" y)" = y ]; then
      echo "$kind" > "$STATE/link"
      if [ "$ip" != "$host" ]; then
        k=$(keyscan "$ip")
        [ "$(printf '%s\n' "$k" | ssh-keygen -lf - 2>/dev/null | awk '{print $2}')" = "$fp" ] ||
          die "$ip answers with a different host key than $host: stopped."
        printf '%s\n' "$k" >> "$HOME/.ssh/known_hosts"
        TARGET="${TARGET%@*}@$ip"; host=$ip
      fi
    fi
  else
    echo "  Couldn't reach the new Mac on its other addresses: staying on $host."
  fi
fi
echo "$TARGET" > "$STATE/target"
echo "$RH" > "$STATE/target-home"
PASS_ENV=""
for v in MIGRATE_IGNORE_RUNNING MIGRATION_SKIP_SETTINGS MIGRATION_REPLACE_TABS; do
  eval "val=\${$v:-}"; [ -n "$val" ] && PASS_ENV="$PASS_ENV; export $v=$(q "$val")"
done
echo "  $TARGET (home $RH)"
if [ "$MODE" = --check ]; then
  echo "  Check done: the new Mac is reachable with the key; nothing was copied."
  exit 0
fi

on_new "test -x /opt/homebrew/bin/rsync && test -x workspace/dotfiles/migrate-in.sh" ||
  die "The new Mac isn't ready: run bootstrap.sh there first (it installs rsync and the dotfiles)."
mine=$(git -C "$DOTFILES" rev-parse --short HEAD) theirs=$(on_new "git -C workspace/dotfiles rev-parse --short HEAD")
[ "$mine" = "$theirs" ] || [ "$(ask "  Dotfiles differ (here $mine, new Mac $theirs): git pull on both is safest. Go on anyway? (y/n)" n)" = y ] ||
  die "Stopped: update the dotfiles on both Macs."
free_kb=$(on_new "df -k . | awk 'NR==2{print \$4}'")

# ---------------------------------------------------------------------------
step "Planning"
plan_lists
need_remote_access
REPORT="$STAGE/report.txt"; : > "$REPORT"
say() { echo "$*" >> "$REPORT"; }

# Merged on the new Mac (staged): Claude Code, shell histories, known_hosts, browser sessions.
: > "$STAGE/merge.txt"
for m in .claude .claude-work .claude.json .zsh_history .bash_history .psql_history .python_history \
         .node_repl_history .rediscli_history .irb_history .sqlite_history .lesshst .ssh/known_hosts; do
  [ -e "$HOME/$m" ] && echo "$m" >> "$STAGE/merge.txt"
done
for s in "$HOME/Library/Application Support/BraveSoftware/Brave-Browser"/*/Sessions \
         "$HOME/Library/Application Support/Google/Chrome"/*/Sessions; do
  [ -d "$s" ] && echo "${s#"$HOME"/}" >> "$STAGE/merge.txt"
done
for z in "$STATE"/*[Ww]ire[Gg]uard*.zip; do [ -f "$z" ] && echo "Migration/${z##*/}" >> "$STAGE/merge.txt"; done

# Repos the new Mac already has are left alone (decided once, so a resumed run
# doesn't skip repos it copied itself).
if [ ! -f "$STATE/workspace-skip.txt" ]; then
  { echo "/dotfiles/"; echo "/go/pkg/"; echo "/go/bin/"; echo ".DS_Store"; echo ".migration-*"
    ssh_to "cd $(q "$RH/$ws_rel") 2>/dev/null && while IFS= read -r r; do [ -e \"\$r/.git\" ] && printf '/%s/\n' \"\$r\"; done" < "$STAGE/repos-all.txt"
  } > "$STATE/workspace-skip.txt"
fi
grep -vxF -f <(sed 's#^/##;s#/$##' "$STATE/workspace-skip.txt") "$STAGE/repos-all.txt" > "$STAGE/repos.txt"

# The biggest things in Downloads: pick any to leave behind (remembered).
if [ -t 0 ] && [ -z "${MIGRATION_YES:-}" ] && ! done_phase home && [ -d "$HOME/Downloads" ]; then
  echo "  Biggest items in Downloads:"
  du -sk "$HOME"/Downloads/* 2>/dev/null | sort -rn | while read -r k p; do
    grep -qxF "/Downloads/${p##*/}" "$STATE/exclude.txt" || printf '%s\t%s\n' "$k" "${p##*/}"
  done | head -15 > "$STAGE/downloads-top.txt"
  awk -F'\t' '{ printf "  %2d. %8.1f MB  %s\n", NR, $1 / 1024, $2 }' "$STAGE/downloads-top.txt"
  out=$(ask "  Numbers to leave behind (e.g. 1 3 4), or Enter for none" "")
  for n in $out; do
    name=$(sed -n "${n}p" "$STAGE/downloads-top.txt" | cut -f2)
    [ -n "$name" ] && echo "/Downloads/$name" | tee -a "$STATE/exclude-picked.txt" >> "$STATE/exclude.txt" && echo "    leaving out: $name"
  done
fi

# Sizes (what's left to send)
kb() { du -sk "$@" 2>/dev/null | awk '{s+=$1} END {print s+0}'; }
ws_kb=$(kb "$WORKSPACE"); home_kb=0
echo "  Repos in ~/$ws_rel: $(grep -c . "$STAGE/repos-all.txt"); already on the new Mac (left alone): $(grep -c '^/.*/$' "$STATE/workspace-skip.txt" | awk '{print $1 - 3}')"
echo "  To copy from ~ (folders, then hidden items):"
while IFS= read -r p; do
  k=$(kb "$HOME/$p"); home_kb=$((home_kb + k))
  [ "$k" -gt 51200 ] && printf '    %7s  %s\n' "$((k / 1024))M" "$p"
done < "$STAGE/home.txt"
echo "    (smaller items not listed; $(grep -c '^/Downloads/' "$STATE/exclude.txt") Downloads items left out)"
total_b=$(( (ws_kb + home_kb) * 1024 ))
link=$(cat "$STATE/link" 2>/dev/null || echo unknown)
case $link in thunderbolt) rate=500 ;; ethernet) rate=100 ;; wifi) rate=20 ;; *) rate=40 ;; esac   # MB/s, measured 2026-12-06
echo "  About $(human $total_b) in all (less what the new Mac already has); new Mac free: $(human $((free_kb * 1024)))"
echo "  Over $link, about $(( total_b / 1024 / 1024 / rate / 60 + 1 )) min at ~${rate} MB/s"
[ "$link" = wifi ] && echo "  Wi-Fi is the slowest link: a Thunderbolt cable is ~25x faster (run again after plugging it in)."

# The report: what this repo doesn't track yet, and what stays behind.
say "== Hidden items in ~ not copied (add them to migrate/home.txt if needed)"
for e in "$HOME"/.[!.]*; do
  n=${e##*/}
  grep -qxF "$n" "$STAGE/home.txt" "$STAGE/merge.txt" && continue
  case $n in .Trash|.DS_Store|.CFUserTextEncoding|.cache|.npm|.nvm|.pyenv|.rbenv|.rvm|.rustup|.cargo|.gem|.yarn|.gradle|.m2|.local|.oh-my-zsh|.zshrc|.zshrc.bkp|.gitconfig|.gitignore_global|.ssh|.vscode|.docker|.ollama|.diffusionbee|.antigen|.virtualenvs|.android|.zcompdump*|.zsh_sessions|.viminfo|.wdm|.sonar|.openjfx) continue ;; esac
  say "  $(du -sh "$e" 2>/dev/null | cut -f1)  $n"
done
say "== Left out on purpose: $skip_top (iCloud-synced or system), installers in Downloads, ~/.ssh private keys (Proton Pass)"
say "== Pictures: $(du -sh "$HOME/Pictures" 2>/dev/null | cut -f1) (assumed in iCloud Photos)"
say "== In ~/$ws_rel but not in any git repo (copied too)"
non_repo() {
  for e in "$1"/* "$1"/.[!.]*; do
    [ -e "$e" ] || [ -L "$e" ] || continue
    case ${e##*/} in .DS_Store|.localized) continue ;; esac
    [ -e "$e/.git" ] && continue
    if [ -d "$e" ] && [ ! -L "$e" ] && [ -n "$(find "$e" -maxdepth 4 -name .git -print -quit 2>/dev/null)" ]; then non_repo "$e"
    else say "  $(du -sh "$e" 2>/dev/null | cut -f1)  ${e#"$WORKSPACE"/}"; fi
  done
}
non_repo "$WORKSPACE"
say "== Installed but not in the Brewfile"
brew bundle dump --file=- --no-vscode 2>/dev/null | grep -E '^(brew|cask|mas|tap) ' | sed -E 's/, (link|args|restart_service).*//' | sort > "$STAGE/installed"
grep -E "^(brew|cask|mas|tap) " "$DOTFILES/Brewfile" | sed -E "s/, (link|args|restart_service).*//; s/'/\"/g" | sort > "$STAGE/tracked"
comm -23 "$STAGE/installed" "$STAGE/tracked" | sed 's/^/  /' >> "$REPORT"
say "== Editor extensions not in editors/*/extensions.txt (the new Mac installs only those)"
for e in cursor:cursor code:vscode; do
  cli=${e%%:*} name=${e#*:}
  command -v "$cli" >/dev/null || continue
  "$cli" --list-extensions 2>/dev/null | tr '[:upper:]' '[:lower:]' | sort -u |
    comm -23 - <(sed 's/#.*//; s/[[:space:]]*$//' "$DOTFILES/editors/$name/extensions.txt" 2>/dev/null | grep . | tr '[:upper:]' '[:lower:]' | sort -u) |
    sed "s/^/  $name: /" >> "$REPORT"
done
say "== Login keychain: $(security dump-keychain login.keychain-db 2>/dev/null | grep -c '^class:') items (not copied; export what's needed in Keychain Access)"
grep -E '^[0-9a-fA-F:.]+[[:space:]]' /etc/hosts | grep -vE 'localhost|broadcasthost' | sed 's/^/  \/etc\/hosts: /' >> "$REPORT"

if [ "$(ask "  Copy all this to $TARGET? (y/n)" y)" != y ]; then
  echo "  Stopped. Details of what stays: $REPORT"
  exit 0
fi
# Cursor and VS Code keep settings and chats in SQLite databases: copy them closed.
for app in Cursor Code; do
  done_phase home || [ -n "${MIGRATE_IGNORE_RUNNING:-}" ] || ! pgrep -xq "$app" ||
    die "$app is running here: quit it so its databases copy whole, then run again."
done

# ---------------------------------------------------------------------------
# shellcheck disable=SC2054  # one rsync option, commas and all
RS=("$RSYNC" -a --info=progress2,stats2 -e "ssh $SSH_OPTS -o BatchMode=yes" --rsync-path=/opt/homebrew/bin/rsync)
timed() { # phase name, rsync arguments...: run, then print the average speed
  name=$1; shift; t0=$(date +%s)
  "${RS[@]}" "$@" | tee "$STAGE/rsync.out"
  rc=${PIPESTATUS[0]}; [ "$rc" = 0 ] || return "$rc"
  sent=$(tr '\r' '\n' < "$STAGE/rsync.out" | sed -n 's/^Total bytes sent: //p' | tail -1 | tr -cd '0-9')
  s=$(( $(date +%s) - t0 )); [ "$s" -gt 0 ] || s=1
  [ -n "$sent" ] && echo "  $name: $(human "$sent") in $((s / 60))m$((s % 60))s, $(human $((sent / s)))/s"
}

if done_phase export; then
  echo; echo "  Settings and dates: already recorded (migrate.sh --fresh to redo)"
else
  step "Settings and dates"
  rm -rf "$STAGE/settings" "$STAGE/dates"; mkdir -p "$STAGE/settings" "$STAGE/dates"
  /usr/bin/python3 -I "$DOTFILES/migrate/settings.py" export "$DOTFILES/migrate/settings.txt" "$STAGE/settings"
  while IFS= read -r p; do                      # Finder's Date Added and creation dates
    [ -d "$HOME/$p" ] && [ "${p#.}" = "$p" ] &&
      /usr/bin/python3 -I "$DOTFILES/migrate-dates.py" record "$HOME/$p" "$STAGE/dates/$p.tsv" >/dev/null
  done < "$STAGE/home.txt"
  echo "  dates recorded for $(ls "$STAGE/dates" | wc -l | tr -d ' ') folders"
  mark_phase export
fi

# Repos the new Mac already had are left alone. What only this Mac has in them
# goes over anyway: branches and tags the new Mac lacks, stashes and detached
# worktree commits, in one git bundle per repo (only the commits it lacks),
# added by migrate-in.sh; so do the admin entries of their worktrees elsewhere
# in ~/workspace (those get copied), so they keep working. Uncommitted changes
# in those repos stay here: the report lists them.
step "Repos the new Mac already had: work only this Mac has"
rm -rf "$STAGE/bundles"; mkdir -p "$STAGE/bundles"; : > "$STAGE/bundles/list.txt"; : > "$STAGE/bundles/worktrees.txt"
skipped=$(sed -n 's#^/\(.*\)/$#\1#p' "$STATE/workspace-skip.txt")
is_skipped() { printf '%s\n' "$skipped" | while IFS= read -r s; do case "$1/" in "$s"/*) echo y; break ;; esac; done | grep -q y; }
say "== Repos the new Mac already had (its copy kept)"
WS_REAL=$(cd "$WORKSPACE" && pwd -P)    # git prints worktree paths resolved
nb=0
while IFS= read -r r <&3; do
  R="$WORKSPACE/$r"; [ -d "$R/.git" ] || continue
  g() { git -C "$R" "$@"; }
  { g for-each-ref --format='%(objectname) %(refname)' refs/heads refs/tags
    g stash list --format='%H' | awk '{ print $1, "stash/" NR - 1 }'
    g worktree list --porcelain | awk '/^worktree /{ n = substr($0, 10); sub(/.*\//, "", n) } /^HEAD /{ h = $2 } /^detached/{ print h, "wt/" n }'
  } > "$STAGE/refs.txt"
  ssh_to "cd $(q "$RH") && workspace/dotfiles/migrate-in.sh --which-refs $(q "$RH/$ws_rel/$r")" < "$STAGE/refs.txt" > "$STAGE/answer.txt" || continue
  if grep -qE '^(need|point) ' "$STAGE/answer.txt"; then
    nb=$((nb + 1))
    grep -E '^(need|point) ' "$STAGE/answer.txt" | cut -d' ' -f2- > "$STAGE/bundles/$nb.refs"
    if grep -q '^need ' "$STAGE/answer.txt"; then
      g for-each-ref --format='%(refname)' refs/old-mac | while read -r x; do g update-ref -d "$x"; done
      i=0
      grep '^need ' "$STAGE/answer.txt" | while read -r _ sha _; do i=$((i + 1)); g update-ref "refs/old-mac/$i" "$sha"; done
      { g for-each-ref --format='%(refname)' refs/old-mac
        sed -n 's/^have //p' "$STAGE/answer.txt" | g cat-file --batch-check='%(objectname) %(objecttype)' | awk '$2 != "missing" { print "^" $1 }'
      } | g bundle create "$STAGE/bundles/$nb.bundle" --stdin 2>/dev/null || say "  $r: couldn't bundle its work"
      g for-each-ref --format='%(refname)' refs/old-mac | while read -r x; do g update-ref -d "$x"; done
    fi
    printf '%s\t%s\n' "$nb" "$ws_rel/$r" >> "$STAGE/bundles/list.txt"
    say "  $r: $(wc -l < "$STAGE/bundles/$nb.refs" | tr -d ' ') branch(es), tag(s), stash(es) or worktree commit(s) brought over"
  fi
  g worktree list --porcelain | sed -n 's/^worktree //p' | while IFS= read -r p; do
    case $p in
      "$WS_REAL/$r"|"$WS_REAL/$r"/*) d=$(git -C "$p" status --porcelain 2>/dev/null | wc -l | tr -d ' ')
                   [ "$d" -gt 0 ] && say "  ${p#"$WS_REAL"/}: $d uncommitted change(s), left on this Mac" ;;
      "$WS_REAL"/*) rel=${p#"$WS_REAL"/}; is_skipped "$rel" && continue
                   admin=$(git -C "$p" rev-parse --absolute-git-dir 2>/dev/null) || continue
                   "${RS[@]}" -q --ignore-existing --mkpath "$admin/" "$TARGET:$RH/$ws_rel/$r/.git/worktrees/${admin##*/}/" &&
                     printf '%s\t%s\n' "$ws_rel/$r" "$ws_rel/$rel" >> "$STAGE/bundles/worktrees.txt" ;;
    esac
  done
done 3< <(printf '%s\n' "$skipped")
echo "  $nb repo(s) with work to bring over; $(wc -l < "$STAGE/bundles/worktrees.txt" | tr -d ' ') worktree(s) elsewhere relinked"

step "To be merged on the new Mac (Claude Code, histories, browser sessions)"
on_new "mkdir -p .migration-staging/home && chmod 700 .migration-staging"
timed "Merge items" -R -r --files-from="$STAGE/merge.txt" --exclude='.claude*/cache/' --exclude='.claude*/telemetry/' \
  --exclude='.claude*/shell-snapshots/' --exclude='.claude*/session-env/' --exclude='.claude*/statsig/' \
  --exclude='.claude*/sessions/' "$HOME/" "$TARGET:$RH/.migration-staging/home/" || die "Copy failed: run again to resume."
"${RS[@]}" -q -r "$STAGE/settings" "$STAGE/dates" "$STAGE/bundles" "$STAGE/repos.txt" "$STAGE/report.txt" "$LOG" "$TARGET:$RH/.migration-staging/" ||
  die "Copy failed: run again to resume."

if done_phase workspace; then echo; echo "  ~/$ws_rel: already copied (verified below)"; else
  # shellcheck disable=SC2088  # a heading
  step "~/$ws_rel"
  # shellcheck disable=SC2088  # a label
  timed "~/$ws_rel" --ignore-existing --exclude-from="$STATE/workspace-skip.txt" "$WORKSPACE/" "$TARGET:$RH/$ws_rel/" ||
    die "Copy failed: run again to resume (already-copied files are skipped)."
  mark_phase workspace
fi

if done_phase home; then echo; echo "  Home folder: already copied (verified below)"; else
  step "Your home folder"
  timed "Home folder" -R --ignore-existing --files-from="$STAGE/home.txt" -r --exclude-from="$STATE/exclude.txt" "$HOME/" "$TARGET:$RH/" ||
    die "Copy failed: run again to resume (already-copied files are skipped)."
  mark_phase home
fi

# ---------------------------------------------------------------------------
step "Restoring on the new Mac"
on_new "workspace/dotfiles/migrate-in.sh --staging .migration-staging" || echo "  The new Mac's half reported a problem: see above."

step "Verifying: every copied file on the new Mac?"
compare --ignore-existing | missing_only > "$STATE/missing.txt"
if [ -s "$STATE/missing.txt" ]; then
  echo "  $(wc -l < "$STATE/missing.txt" | tr -d ' ') missing on the new Mac, e.g.:"
  head -10 "$STATE/missing.txt" | sed 's/^/    /'
  echo "  Run migrate.sh again to copy them (full list: $STATE/missing.txt)."
  rm -f "$PHASES/workspace" "$PHASES/home"
else
  echo "  Verified: nothing missing."
fi
"${RS[@]}" -q "$LOG" "$TARGET:$RH/Migration/" 2>/dev/null

step "Done"
echo "  On the new Mac: ~/Migration/report.txt (what isn't copied, what to add to the dotfiles)"
echo "  and ~/Migration/unpushed.txt (work in the copied repos that isn't on a remote)."
echo "  Log out and back in there for keyboard, trackpad and some Finder settings."
echo "  Before wiping this Mac: $0 --final-check. When done: $0 --cleanup, and Remote Login off on the new Mac."
echo "  Log: $LOG"
