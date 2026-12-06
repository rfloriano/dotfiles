#!/bin/bash
#
# Move to a new Mac in one command. Run it on the OLD Mac, in Terminal, after
# bootstrap.sh has run on the new Mac and Remote Login is on there:
#
#   ~/workspace/dotfiles/migrate.sh             copy everything, restore it on the new Mac
#   ~/workspace/dotfiles/migrate.sh --check     find the new Mac, set up access, pick the link; copy nothing
#   ~/workspace/dotfiles/migrate.sh --cleanup   remove the temporary access on both Macs
#
# It asks how to reach the new Mac (Thunderbolt/USB4 cable, or the network),
# sets up a temporary SSH key (the new Mac's password once), shows what it will
# copy and asks to go on. Then, with rsync over SSH and never overwriting a file
# the new Mac already has:
#   - macOS settings listed in migrate/settings.txt, merged key by key
#   - ~/workspace as it is: every repo (branches, stashes, uncommitted and
#     ignored files) and everything else; repos already on the new Mac are left
#     alone; dotfiles, go/pkg and go/bin are skipped
#   - every folder in ~ except Library and what iCloud syncs (Downloads without
#     installers), plus the hidden items in migrate/home.txt
#   - Claude Code history, shell histories, browser sessions, known_hosts,
#     merged on the new Mac
#   - Finder's "Date Added" and creation dates of the copied folders
# and runs the new Mac's half (migrate-in.sh) over SSH. Running it again
# resumes. Settings and the report about what isn't copied end up in
# ~/Migration on the new Mac.
#
# Environment, to run it without questions:
#   MIGRATION_TO=user@host         the new Mac (skips the connection question)
#   MIGRATION_YES=1                don't ask to confirm
#   MIGRATION_SSH_KEYS=1           also copy ~/.ssh private keys (default: no;
#                                  they come from Proton Pass)
#   MIGRATION_HOST_KEY=SHA256:...  the new Mac's host key fingerprint, to confirm it
#                                  without a terminal (on it: ssh-keygen -lf
#                                  /etc/ssh/ssh_host_ed25519_key.pub)
#   MIGRATION_EXCLUDE=<file>       extra paths to leave out, relative to ~,
#                                  e.g. /Downloads/some-huge-dump

set -u
DOTFILES=$(cd "$(dirname "$0")" && pwd -P)
WORKSPACE=${WORKSPACE:-$HOME/workspace}
STATE="$HOME/Migration"                 # this Mac's working files; never synced
KEY="$HOME/.ssh/migration_rsync"
RSYNC=/opt/homebrew/bin/rsync
export PATH="/opt/homebrew/bin:$PATH"
mkdir -p "$STATE" && chmod 700 "$STATE"

step() { printf '\n\033[1m› %s\033[0m\n' "$1"; }
die() { echo "$*" >&2; exit 1; }
ask() { # question, default -> answer (default when not interactive)
  if [ -t 0 ] && [ -z "${MIGRATION_YES:-}" ]; then
    printf '%s [%s] ' "$1" "$2" >&2; read -r a; echo "${a:-$2}"
  else
    echo "$2"
  fi
}
q() { printf "'%s'" "$(printf '%s' "$1" | sed "s/'/'\\\\''/g")"; }   # quote for the new Mac's shell

SSH_OPTS="-4 -i $KEY -o IdentitiesOnly=yes -o StrictHostKeyChecking=accept-new -o ServerAliveInterval=30 -c aes128-gcm@openssh.com"
ssh_to() { ssh $SSH_OPTS -o BatchMode=yes "$TARGET" "$@"; }
on_new() { # run a shell command on the new Mac, in its home
  ssh_to "export HOME=$(q "$RH")${PASS_ENV:-}; cd \"\$HOME\" && $1" </dev/null
}

# Macs on the network or the Thunderbolt cable with Remote Login on: Bonjour
# browse for SSH, skipping this Mac. Prints "name|host.local|cable" lines, the
# one on the cable first ("cable" empty when it isn't on it).
dns_sd() { t=$(mktemp); dns-sd "$@" > "$t" 2>&1 & p=$!; sleep 3; kill $p 2>/dev/null; wait $p 2>/dev/null; cat "$t"; rm -f "$t"; }
find_macs() {
  bidx=$(/usr/bin/python3 -I -c "import socket; print(socket.if_nametoindex('bridge0'))" 2>/dev/null || echo none)
  self=$(scutil --get ComputerName)
  dns_sd -B _ssh._tcp local | awk -v b="$bidx" '$2=="Add" { i=$4; $1=$2=$3=$4=$5=$6=""; sub(/^ +/,""); n[$0]=1; if (i==b) c[$0]=1 }
      END { for (k in n) print (k in c ? "0" : "1") "|" k "|" (k in c ? "cable" : "") }' | sort |
  while IFS='|' read -r order name cable; do
    [ "$name" = "$self" ] && continue
    h=$(dns_sd -L "$name" _ssh._tcp local | sed -n 's/.*can be reached at \([^:]*\):.*/\1/p' | head -1)
    [ -n "$h" ] && echo "$name|${h%.}|$cable"
  done
}

# ---------------------------------------------------------------------------
if [ "${1:-}" = --cleanup ]; then
  [ -f "$STATE/target" ] || die "No migration target recorded in $STATE/target."
  TARGET=$(cat "$STATE/target"); RH=$(cat "$STATE/target-home" 2>/dev/null || echo '~')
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
    n=0
    printf '%s\n' "$macs" | while IFS='|' read -r name h cable; do
      n=$((n + 1)); printf '  %d. %s%s\n' "$n" "$name" "${cable:+  (on the Thunderbolt cable)}"
    done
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
keyscan() { ssh-keyscan -4 -t ed25519 "$1" 2>/dev/null | grep -v '^#'; }   # OpenSSH 10 adds a comment line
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
  while IFS='|' read -r rank kind dev ip; do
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
    [ "$kind" = wifi ] && echo "  (a Thunderbolt cable or Ethernet would be much faster)"
    if [ "$(ask "  Same address bootstrap.sh showed on the new Mac for $label? (y/n)" y)" = y ]; then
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
if [ "${1:-}" = --check ]; then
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
STAGE="$STATE/stage"; rm -rf "$STAGE"; mkdir -p "$STAGE/settings" "$STAGE/dates"
REPORT="$STAGE/report.txt"; : > "$REPORT"
say() { echo "$*" >> "$REPORT"; }

# Top-level folders in ~: all, except these, and what iCloud syncs.
skip_top="Library Applications Public Sites Migration $(basename "$WORKSPACE")"
[ "$(defaults read com.apple.finder FXICloudDriveDesktop 2>/dev/null)" = 1 ] && skip_top="$skip_top Desktop Documents"
skip_top="$skip_top Pictures"           # the Photos library: iCloud Photos (reported below)
: > "$STAGE/home.txt"; : > "$STATE/exclude.txt"
for e in "$HOME"/*; do
  n=${e##*/}
  case " $skip_top " in *" $n "*) continue ;; esac
  echo "$n" >> "$STAGE/home.txt"
done
# Hidden items from migrate/home.txt; "!" lines are left out.
sed 's/#.*//;s/[[:space:]]*$//' "$DOTFILES/migrate/home.txt" | while IFS= read -r l; do
  case $l in '') ;; '!'*) echo "/${l#!}/" >> "$STATE/exclude.txt" ;; *) [ -e "$HOME/$l" ] && echo "$l" >> "$STAGE/home.txt" ;; esac
done
[ "${MIGRATION_SSH_KEYS:-}" = 1 ] && for k in "$HOME"/.ssh/id_* "$HOME"/.ssh/*_id_*; do
  case $k in *.pub) ;; *) [ -f "$k" ] && echo ".ssh/${k##*/}" >> "$STAGE/home.txt" ;; esac
done
# Installers and disk images at the top of Downloads stay behind.
for f in "$HOME"/Downloads/*; do
  case ${f##*/} in *.dmg|*.pkg|*.mpkg|*.iso|*.exe|*.msi|*.apk|*.app|*.xip) echo "/Downloads/${f##*/}" >> "$STATE/exclude.txt" ;; esac
done
[ -n "${MIGRATION_EXCLUDE:-}" ] && grep -v '^#' "$MIGRATION_EXCLUDE" >> "$STATE/exclude.txt"
echo "/.DS_Store" >> "$STATE/exclude.txt"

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

# Repos in ~/workspace; the ones the new Mac already has are left alone (decided
# once, so a resumed run doesn't skip repos it copied itself).
find "$WORKSPACE" \( -name node_modules -o -name .venv -o -name venv -o -name .terraform \) -prune \
  -o -name .git -print -prune 2>/dev/null | sed "s#^$WORKSPACE/##; s#/\.git\$##" | sort > "$STAGE/repos-all.txt"
ws_rel=${WORKSPACE#"$HOME"/}
if [ ! -f "$STATE/workspace-skip.txt" ]; then
  { echo "/dotfiles/"; echo "/go/pkg/"; echo "/go/bin/"; echo ".DS_Store"
    ssh_to "cd $(q "$RH/$ws_rel") 2>/dev/null && while IFS= read -r r; do [ -e \"\$r/.git\" ] && printf '/%s/\n' \"\$r\"; done" < "$STAGE/repos-all.txt"
  } > "$STATE/workspace-skip.txt"
fi
grep -vxF -f <(sed 's#^/##;s#/$##' "$STATE/workspace-skip.txt") "$STAGE/repos-all.txt" > "$STAGE/repos.txt"

# Sizes
kb() { du -sk "$@" 2>/dev/null | awk '{s+=$1} END {print s+0}'; }
ws_kb=$(kb "$WORKSPACE"); home_kb=0
echo "  Repos in ~/$ws_rel: $(grep -c . "$STAGE/repos-all.txt"); already on the new Mac (left alone): $(( $(grep -c . "$STATE/workspace-skip.txt") - 4 ))"
echo "  To copy from ~ (folders, then hidden items):"
while IFS= read -r p; do
  k=$(kb "$HOME/$p"); home_kb=$((home_kb + k))
  [ "$k" -gt 51200 ] && printf '    %7s  %s\n' "$((k / 1024))M" "$p"
done < "$STAGE/home.txt"
dl_out=$(grep -c '^/Downloads/' "$STATE/exclude.txt")
echo "    (smaller items not listed; $dl_out installers left out of Downloads)"
total=$(( (ws_kb + home_kb) / 1024 / 1024 ))
echo "  About ${total} GB in all (less what the new Mac already has); new Mac free: $((free_kb / 1024 / 1024)) GB"

# The report: what this repo doesn't track yet, and what stays behind.
say "== Hidden items in ~ not copied (add them to migrate/home.txt if needed)"
for e in "$HOME"/.[!.]*; do
  n=${e##*/}
  grep -qxF "$n" "$STAGE/home.txt" "$STAGE/merge.txt" && continue
  case $n in .Trash|.DS_Store|.CFUserTextEncoding|.cache|.npm|.nvm|.pyenv|.rbenv|.rvm|.rustup|.cargo|.gem|.yarn|.gradle|.m2|.local|.oh-my-zsh|.zshrc|.zshrc.bkp|.gitconfig|.gitignore_global|.ssh|.vscode|.cursor|.docker|.ollama|.diffusionbee|.antigen|.virtualenvs|.android|.zcompdump*|.zsh_sessions|.viminfo|.wdm|.sonar|.openjfx) continue ;; esac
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
say "== Login keychain: $(security dump-keychain login.keychain-db 2>/dev/null | grep -c '^class:') items (not copied; export what's needed in Keychain Access)"
grep -E '^[0-9a-fA-F:.]+[[:space:]]' /etc/hosts | grep -vE 'localhost|broadcasthost' | sed 's/^/  \/etc\/hosts: /' >> "$REPORT"

if [ "$(ask "  Copy all this to $TARGET? (y/n)" y)" != y ]; then
  echo "  Stopped. To leave things out, add paths (relative to ~, e.g. /Downloads/big-folder) to a file"
  echo "  and run again with MIGRATION_EXCLUDE=<file>. Details of what stays: $REPORT"
  exit 0
fi

# ---------------------------------------------------------------------------
step "Settings and dates"
/usr/bin/python3 -I "$DOTFILES/migrate/settings.py" export "$DOTFILES/migrate/settings.txt" "$STAGE/settings"
while IFS= read -r p; do                        # Finder's Date Added and creation dates
  [ -d "$HOME/$p" ] && [ "${p#.}" = "$p" ] &&
    /usr/bin/python3 -I "$DOTFILES/migrate-dates.py" record "$HOME/$p" "$STAGE/dates/$p.tsv" >/dev/null
done < "$STAGE/home.txt"
echo "  dates recorded for $(ls "$STAGE/dates" | wc -l | tr -d ' ') folders"

RS=("$RSYNC" -a --info=progress2 -e "ssh $SSH_OPTS -o BatchMode=yes" --rsync-path=/opt/homebrew/bin/rsync)
step "To be merged on the new Mac (Claude Code, histories, browser sessions)"
on_new "mkdir -p .migration-staging/home && chmod 700 .migration-staging"
"${RS[@]}" -R -r --files-from="$STAGE/merge.txt" --exclude='.claude*/cache/' --exclude='.claude*/telemetry/' \
  --exclude='.claude*/shell-snapshots/' --exclude='.claude*/session-env/' --exclude='.claude*/statsig/' \
  --exclude='.claude*/sessions/' "$HOME/" "$TARGET:$RH/.migration-staging/home/" || die "Copy failed: run again to resume."
"${RS[@]}" "$STAGE/settings" "$STAGE/dates" "$STAGE/repos.txt" "$STAGE/report.txt" "$TARGET:$RH/.migration-staging/" ||
  die "Copy failed: run again to resume."

step "~/$ws_rel"
"${RS[@]}" --ignore-existing --exclude-from="$STATE/workspace-skip.txt" "$WORKSPACE/" "$TARGET:$RH/$ws_rel/" ||
  die "Copy failed: run again to resume (already-copied files are skipped)."

step "Your home folder"
"${RS[@]}" -R --ignore-existing --files-from="$STAGE/home.txt" -r --exclude-from="$STATE/exclude.txt" "$HOME/" "$TARGET:$RH/" ||
  die "Copy failed: run again to resume (already-copied files are skipped)."

# ---------------------------------------------------------------------------
step "Restoring on the new Mac"
on_new "workspace/dotfiles/migrate-in.sh --staging .migration-staging" || echo "  The new Mac's half reported a problem: see above."

step "Done"
echo "  On the new Mac: ~/Migration/report.txt (what isn't copied, what to add to the dotfiles)"
echo "  and ~/Migration/unpushed.txt (work in the copied repos that isn't on a remote)."
echo "  Log out and back in there for keyboard, trackpad and some Finder settings."
echo "  When you're done with the old Mac: $0 --cleanup, and Remote Login off on the new Mac."
