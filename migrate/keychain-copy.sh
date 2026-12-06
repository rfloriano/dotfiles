#!/bin/bash
#
# Copy an app's saved passwords (the generic passwords of one keychain service)
# from the old Mac to the new one, without showing them anywhere.
#
#   Old Mac:  migrate/keychain-copy.sh send "<service>" [accounts-file]
#   New Mac:  migrate/keychain-copy.sh receive [/Applications/The App.app]
#
# send reads each item from the login keychain, then from any older
# login_renamed_* keychain (a reset keychain; macOS asks its old password).
# macOS asks for the keychain password per item: "Always Allow" is fine, as the
# copy ends here. accounts-file limits it to those accounts, one per line
# (default: every account of the service). The items go in a private file,
# over the migration link (migrate.sh's key; the recorded new Mac, or
# MIGRATION_TO=user@host), to ~/Migration/keychain-items.tsv on the new Mac.
#
# receive adds them to the new Mac's login keychain (an existing item is
# updated), lets the given app read them without asking, and deletes the file.
# Run it in the new Mac's own session (Terminal or Claude Code), not over SSH.

set -u
STATE="$HOME/Migration"
FILE=keychain-items.tsv
mkdir -p "$STATE" && chmod 700 "$STATE"

accounts_of() { # keychain, service -> account names (metadata only, no secrets)
  security dump-keychain "$1" 2>/dev/null | awk -v want="$2" '
    function flush() { if (c == "genp" && s == want && a != "") print a; c = s = a = "" }
    /^keychain: /              { flush() }
    /^class: /                 { c = $2; gsub(/"/, "", c) }
    /^ *"acct"<blob>="/        { a = $0; sub(/^[^=]*="/, "", a); sub(/"$/, "", a) }
    /^ *"svce"<blob>="/        { s = $0; sub(/^[^=]*="/, "", s); sub(/"$/, "", s) }
    END                        { flush() }'
}

# A password's exact bytes, base64, never shown. -w would print non-ASCII
# passwords as bare hex; -g marks hex with 0x, so both forms are told apart.
secret_b64() { # keychain, service, account
  line=$(security find-generic-password -s "$2" -a "$3" -g "$1" 2>&1 >/dev/null | grep '^password: ') || return 1
  case $line in
    'password: 0x'*) h=${line#password: 0x}; printf '%s' "${h%% *}" | xxd -r -p | base64 ;;
    'password: "'*) v=${line#password: \"}; printf '%s' "${v%\"}" | base64 ;;
    *) return 1 ;;
  esac
}

case ${1:-} in
send)
  svc=${2:?service name, e.g. "Postico Saved Password"}; only=${3:-}
  TARGET=${MIGRATION_TO:-$(cat "$STATE/target" 2>/dev/null)}
  [ -n "$TARGET" ] || { echo "No new Mac recorded: set MIGRATION_TO=user@host." >&2; exit 1; }
  out=$(mktemp "$STATE/keychain.XXXXXX"); chmod 600 "$out"
  trap 'rm -f "$out"' EXIT
  printf 'service\t%s\n' "$svc" > "$out"
  kcs=("$HOME/Library/Keychains/login.keychain-db")
  for k in "$HOME"/Library/Keychains/login_renamed_*.keychain-db; do [ -f "$k" ] && kcs+=("$k"); done
  sent=0 failed=0; : > "$out.done"
  for kc in "${kcs[@]}"; do
    while IFS= read -r a; do
      [ -n "$only" ] && ! grep -qxF "$a" "$only" && continue
      grep -qxF "$a" "$out.done" && continue
      if b64=$(secret_b64 "$kc" "$svc" "$a"); then
        printf '%s\t%s\n' "$a" "$b64" >> "$out"; echo "$a" >> "$out.done"; sent=$((sent + 1))
      else
        failed=$((failed + 1))
      fi
    done < <(accounts_of "$kc" "$svc")
  done
  missing=""; [ -n "$only" ] && missing=$(grep -vxF -f "$out.done" "$only")
  rm -f "$out.done"
  echo "  $sent item(s) read; $failed couldn't be read (denied, or a keychain left locked)."
  [ -n "$missing" ] && echo "  Not found or not read, re-enter these in the app: $(printf '%s\n' "$missing" | wc -l | tr -d ' ') account(s)."
  [ "$sent" -gt 0 ] || exit 1
  # Asks to confirm the new Mac's host key if this Mac hasn't seen it (on the new Mac:
  # ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub).
  ssh -4 -i "$HOME/.ssh/migration_rsync" -o IdentitiesOnly=yes -o UserKnownHostsFile="$HOME/.ssh/known_hosts" "$TARGET" \
    "umask 077; mkdir -p Migration && cat > Migration/$FILE" < "$out" || { echo "  Couldn't send them to $TARGET." >&2; exit 1; }
  echo "  Sent to $TARGET:~/Migration/$FILE. On the new Mac: migrate/keychain-copy.sh receive [app]"
  ;;
receive)
  app=${2:-}; f="$STATE/$FILE"
  [ -f "$f" ] || { echo "Nothing to import: $f is missing." >&2; exit 1; }
  [ -z "$app" ] || [ -d "$app" ] || { echo "No such app: $app" >&2; exit 1; }
  svc=$(head -1 "$f" | cut -f2); ok=0 bad=0
  while IFS=$'\t' read -r a b64; do
    hex=$(printf '%s' "$b64" | base64 -D | xxd -p | tr -d '\n')     # exact bytes, as hex
    if security add-generic-password -U -s "$svc" -a "$a" -X "$hex" ${app:+-T "$app"} 2>/dev/null; then ok=$((ok + 1)); else bad=$((bad + 1)); fi
  done < <(tail -n +2 "$f")
  rm -f "$f"
  echo "  \"$svc\": $ok item(s) added to the login keychain${app:+, readable by ${app##*/}}; $bad failed. File deleted."
  [ "$bad" -eq 0 ]
  ;;
*)
  sed -n '3,8p' "$0"; exit 1 ;;
esac
