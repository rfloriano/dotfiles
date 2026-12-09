#!/bin/bash
#
# Tests for the migration scripts. Run before committing a change to
# migrate.sh, migrate-in.sh, migrate/ or migrate-dates.py:
#
#   tests/migrate.sh
#
# Unit tests (settings merge, dates, addresses), then a whole migration over a
# real SSH connection to this Mac, from a fake old home to a fake new one.
# Needs Remote Login on (System Settings › General › Sharing). It authorizes a
# throwaway key for 127.0.0.1 and puts ~/.ssh/authorized_keys back on exit.
# Real macOS settings aren't touched (MIGRATION_SKIP_SETTINGS).

set -u
REPO=$(cd "$(dirname "$0")/.." && pwd -P)
T=$(mktemp -d "${TMPDIR:-/tmp}/migrate-test.XXXXXX")
O=$T/old N=$T/new
AK="$HOME/.ssh/authorized_keys"
passed=0 failed=0
export GIT_CONFIG_GLOBAL=$T/gitconfig
printf '[user]\n\tname = Test\n\temail = test@example.com\n[init]\n\tdefaultBranch = main\n' > "$GIT_CONFIG_GLOBAL"

cleanup() {
  [ -f "$T/ak.backup" ] && cp "$T/ak.backup" "$AK"
  [ -f "$T/ak.absent" ] && rm -f "$AK"
  defaults delete "me.rfloriano.migrationtest.$$" >/dev/null 2>&1
  [ -n "${MIGRATE_TEST_KEEP:-}" ] && echo "kept: $T" || rm -rf "$T"
}
trap cleanup EXIT
ok() { # description, then a command that must succeed
  d=$1; shift
  if "$@" >/dev/null 2>&1; then passed=$((passed + 1)); printf '  \033[32mok\033[0m    %s\n' "$d"
  else failed=$((failed + 1)); printf '  \033[31mFAIL\033[0m  %s\n' "$d"; fi
}
has() { grep -q -- "$2" "$1"; }                   # file, text
same() { [ "$1" = "$2" ]; }
mkrepo() { git init -q "$1" && echo "$2" > "$1/f" && git -C "$1" add -A && git -C "$1" commit -qm init; }
added() { /usr/bin/python3 -I - "$1" <<'PY'
import ctypes, ctypes.util, struct, sys
libc = ctypes.CDLL(ctypes.util.find_library("c"))
class A(ctypes.Structure):
    _fields_ = [("b", ctypes.c_ushort), ("r", ctypes.c_uint16), ("c", ctypes.c_uint32), ("v", ctypes.c_uint32),
                ("d", ctypes.c_uint32), ("f", ctypes.c_uint32), ("k", ctypes.c_uint32)]
buf = ctypes.create_string_buffer(64)
libc.getattrlist(sys.argv[1].encode(), ctypes.byref(A(5, 0, 0x10000000, 0, 0, 0, 0)), buf, 64, 1)
print(struct.unpack_from("=q", buf.raw, 4)[0])
PY
}

# ---------------------------------------------------------------------------
echo "Settings (migrate/settings.py)"
D="me.rfloriano.migrationtest.$$"
defaults write "$D" keep -string old; defaults write "$D" onlyold -int 7; defaults write "$D" "NSWindow Frame x" -string skip
defaults write "$D" last-analytics-stamp -int 1
printf '%s -NSWindow*\n' "$D" > "$T/s.txt"
/usr/bin/python3 -I "$REPO/migrate/settings.py" export "$T/s.txt" "$T/sx" >/dev/null
defaults delete "$D"; defaults write "$D" keep -string new; defaults write "$D" onlyhere -string stays
/usr/bin/python3 -I "$REPO/migrate/settings.py" apply "$T/sx" >/dev/null
ok "old value wins" same "$(defaults read "$D" keep)" old
ok "old-only key added" same "$(defaults read "$D" onlyold)" 7
ok "new-only key kept" same "$(defaults read "$D" onlyhere)" stays
ok "filtered key left out" sh -c "! defaults read '$D' 'NSWindow Frame x'"
ok "bookkeeping key left out" sh -c "! defaults read '$D' last-analytics-stamp"

echo "Dates (migrate-dates.py)"
mkdir -p "$T/da/sub" "$T/db"; echo a > "$T/da/f"; echo b > "$T/da/sub/g"
/usr/bin/python3 -I "$REPO/migrate-dates.py" record "$T/da" "$T/d.tsv" >/dev/null
sleep 1; cp -R "$T/da/." "$T/db/"                 # a plain copy resets Date Added
/usr/bin/python3 -I "$REPO/migrate-dates.py" apply "$T/db" "$T/d.tsv" >/dev/null
ok "Date Added restored" same "$(added "$T/db/f")" "$(added "$T/da/f")"
ok "creation date restored" same "$(stat -f %B "$T/db/sub/g")" "$(stat -f %B "$T/da/sub/g")"

echo "Addresses (migrate/addresses.sh)"
ok "machine format rank|kind|device|address" sh -c "sh '$REPO/migrate/addresses.sh' --machine | grep -qE '^[123]\|(thunderbolt|ethernet|wifi)\|[a-z0-9]+\|[0-9.]+$'"

# ---------------------------------------------------------------------------
echo "Migration over SSH (fake homes)"
nc -z -G 2 localhost 22 >/dev/null 2>&1 || { echo "  skipped: Remote Login is off"; exit 1; }
mkdir -p "$O/.ssh" "$O/workspace" "$O/Downloads/photos" "$O/Movies" "$O/.config/tool" "$O/.claude/projects/p" \
         "$O/.hermes/hermes-agent" "$O/Library/Junk" "$N/workspace" "$N/.claude/projects/p" "$N/Downloads"
A=$O/workspace/proj/app
mkrepo "$A" app; echo wip >> "$A/f"; git -C "$A" stash -q; echo dirty >> "$A/f"
mkrepo "$A/nested" n; echo secret > "$A/.env"; echo .env > "$A/.gitignore"
long="$A/$(printf 'd%.0s' $(seq 60))/$(printf 'e%.0s' $(seq 60))/$(printf 'f%.0s' $(seq 60))/$(printf 'g%.0s' $(seq 60))"
mkdir -p "$long" && echo deep > "$long/file.txt"
ln -s "$(printf 'x%.0s' $(seq 150))" "$A/dangling"
mkrepo "$O/workspace/shared" OLD; mkdir -p "$O/workspace/notes"
# The new Mac has its own "shared": the old one's work that it lacks must come over.
S=$O/workspace/shared
git -C "$S" checkout -qb feature-x && echo fx > "$S/fx" && git -C "$S" add fx && git -C "$S" commit -qm fx && git -C "$S" checkout -q main
git -C "$S" tag v-old; echo stashed >> "$S/f"; git -C "$S" stash -q
git -C "$S" worktree add -q "$O/workspace/shared-wt" -b wt-branch && echo w > "$O/workspace/shared-wt/w" &&
  git -C "$O/workspace/shared-wt" add w && git -C "$O/workspace/shared-wt" commit -qm w
echo uncommitted >> "$S/f"
mkdir -p "$O/Music" "$N/Music" && echo song > "$O/Music/s.mp3"; touch "$O/Downloads/photos/.DS_Store" && echo note > "$O/workspace/notes/n.md"
mkdir -p "$O/workspace/go/pkg" && echo cache > "$O/workspace/go/pkg/c"
echo inst > "$O/Downloads/setup.dmg"; echo pic > "$O/Downloads/photos/a.jpg"; echo doc > "$O/Downloads/doc.pdf"
echo mov > "$O/Movies/m.mov"; echo cfg > "$O/.config/tool/c"; chmod 644 "$O/.config/tool/c"
echo old-cmd > "$O/.zsh_history"; echo '{"x":1}' > "$O/.claude/projects/p/old.jsonl"; echo '{"projects":{"/old":{}}}' > "$O/.claude.json"
echo clone > "$O/.hermes/hermes-agent/c"; echo st > "$O/.hermes/state.db"; echo junk > "$O/Library/Junk/j"
CU="Library/Application Support/Cursor/User"     # Cursor: chats and state come over; repo-linked files and extensions don't
mkdir -p "$O/$CU/globalStorage" "$O/.cursor/extensions/x.ext-1" "$O/.cursor/worktrees/w" "$O/.cursor/plans" "$N/$CU"
echo old > "$O/$CU/settings.json"; echo db > "$O/$CU/globalStorage/state.vscdb"; echo '{}' > "$O/.cursor/mcp.json"
echo e > "$O/.cursor/extensions/x.ext-1/p"; echo w > "$O/.cursor/worktrees/w/f"; echo plan > "$O/.cursor/plans/p.md"
echo repo > "$T/repo-settings.json"; ln -s "$T/repo-settings.json" "$N/$CU/settings.json"
mkrepo "$N/workspace/shared" NEW; ln -s "$REPO" "$N/workspace/dotfiles"
echo new-cmd > "$N/.zsh_history"; echo '{"y":1}' > "$N/.claude/projects/p/new.jsonl"; echo '{"projects":{"/new":{}}}' > "$N/.claude.json"
doc_added=$(added "$O/Downloads/doc.pdf")

ssh-keygen -q -t ed25519 -N "" -C migration-rsync -f "$O/.ssh/migration_rsync"
if [ -f "$AK" ]; then cp "$AK" "$T/ak.backup"; else touch "$T/ak.absent"; fi
printf 'from="127.0.0.1",restrict %s\n' "$(cat "$O/.ssh/migration_rsync.pub")" >> "$AK"
fp=$(ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub | awk '{print $2}')
run() { (cd "$REPO" && HOME=$O WORKSPACE=$O/workspace MIGRATION_TO=$USER@127.0.0.1 MIGRATION_TARGET_HOME=$N MIGRATION_YES=1 \
        MIGRATION_SKIP_SETTINGS=1 MIGRATE_IGNORE_RUNNING=1 "$@" </dev/null > "$T/out" 2>&1); }

run /bin/bash ./migrate.sh --check;                                   ok "unconfirmed host key stops" has "$T/out" "host key not confirmed"
run env MIGRATION_HOST_KEY=SHA256:wrong /bin/bash ./migrate.sh --check; ok "wrong host key stops" has "$T/out" "isn't MIGRATION_HOST_KEY"
run env MIGRATION_HOST_KEY="$fp" /bin/bash ./migrate.sh --check;     ok "right host key: --check passes" has "$T/out" "Check done"
ok "no comment lines in known_hosts" sh -c "! grep -q '^#' '$O/.ssh/known_hosts'"

chmod 000 "$N/Music"                     # like macOS keeping SSH out of ~/Music
run /bin/bash ./migrate.sh
ok "hidden folder on the new Mac stops the copy" sh -c "grep -q 'keeps SSH out of: Music' '$T/out' && [ ! -e '$N/Movies/m.mov' ]"
chmod 755 "$N/Music"

# A running Cursor (built here: macOS kills a copied system binary).
printf '#include <unistd.h>\nint main(void) { sleep(60); return 0; }\n' | cc -x c -o "$T/Cursor" -
"$T/Cursor" & fake=$!
sleep 1; run env MIGRATE_IGNORE_RUNNING= /bin/bash ./migrate.sh; { kill "$fake"; wait "$fake"; } 2>/dev/null
ok "running Cursor stops the copy before it starts" sh -c "grep -q 'Cursor is running here' '$T/out' && [ ! -e '$N/Movies/m.mov' ]"

run /bin/bash ./migrate.sh; cp "$T/out" "$T/run1"
W=$N/workspace/proj/app
ok "run finishes and verifies" has "$T/run1" "Verified: nothing missing"
ok "repo: changed file and stash" sh -c "[ \$(git -C '$W' stash list | wc -l) -eq 1 ] && git -C '$W' status --porcelain | grep -q '^ M f'"
ok "repo: ignored .env" same "$(cat "$W/.env" 2>/dev/null)" secret
ok "repo: nested repo" sh -c "git -C '$W/nested' log --oneline | grep -q init"
ok "repo: 240-char path" same "$(cat "$N/workspace/proj/app/${long#"$A"/}/file.txt" 2>/dev/null)" deep
ok "repo: dangling symlink" sh -c "[ -L '$W/dangling' ]"
ok "existing repo not overwritten" same "$(cat "$N/workspace/shared/f")" NEW
SN=$N/workspace/shared
ok "existing repo: missing branch added" same "$(git -C "$SN" rev-parse feature-x 2>/dev/null)" "$(git -C "$S" rev-parse feature-x)"
ok "existing repo: taken name as old-mac/" same "$(git -C "$SN" rev-parse old-mac/main 2>/dev/null)" "$(git -C "$S" rev-parse main)"
ok "existing repo: tag added" same "$(git -C "$SN" rev-parse v-old 2>/dev/null)" "$(git -C "$S" rev-parse v-old)"
ok "existing repo: stash added" same "$(git -C "$SN" stash list | wc -l | tr -d ' ')" 1
ok "existing repo: worktree elsewhere works" sh -c "[ \"\$(git -C '$N/workspace/shared-wt' rev-parse --abbrev-ref HEAD)\" = wt-branch ] && [ \"\$(cd '$N/workspace/shared-wt' && cd \"\$(git rev-parse --git-common-dir)\" && pwd -P)\" = \"\$(cd '$SN/.git' && pwd -P)\" ]"
ok "existing repo: uncommitted work reported" sh -c "grep -q 'shared: 1 uncommitted' '$N/Migration/report.txt'"
ok ".DS_Store left out below the top" sh -c "[ ! -e '$N/Downloads/photos/.DS_Store' ]"
ok "non-repo folder" same "$(cat "$N/workspace/notes/n.md" 2>/dev/null)" note
ok "go/pkg skipped" sh -c "[ ! -e '$N/workspace/go/pkg' ]"
ok "dotfiles untouched" sh -c "[ -L '$N/workspace/dotfiles' ]"
ok "Downloads copied, installer left" sh -c "[ -f '$N/Downloads/photos/a.jpg' ] && [ ! -e '$N/Downloads/setup.dmg' ]"
ok "Downloads: Date Added kept" same "$(added "$N/Downloads/doc.pdf")" "$doc_added"
ok "Library left out" sh -c "[ ! -e '$N/Library/Junk' ]"
ok ".config copied and private" sh -c "[ -f '$N/.config/tool/c' ] && [ \$(stat -f %Lp '$N/.config/tool/c') = 600 ]"
ok "Cursor: chats and state copied" sh -c "[ -f '$N/$CU/globalStorage/state.vscdb' ] && [ -f '$N/.cursor/plans/p.md' ]"
ok "Cursor: repo-linked files left alone" sh -c "[ -L '$N/$CU/settings.json' ] && [ ! -e '$N/.cursor/mcp.json' ]"
ok "Cursor: extensions and worktrees left out" sh -c "[ ! -e '$N/.cursor/extensions' ] && [ ! -e '$N/.cursor/worktrees' ]"
ok ".hermes state, not the clone" sh -c "[ -f '$N/.hermes/state.db' ] && [ ! -e '$N/.hermes/hermes-agent' ]"
ok "shell history merged" same "$(tr '\n' ' ' < "$N/.zsh_history")" "old-cmd new-cmd "
ok "Claude history merged" sh -c "[ -f '$N/.claude/projects/p/old.jsonl' ] && [ -f '$N/.claude/projects/p/new.jsonl' ]"
ok "Claude projects merged" same "$(jq -c '.projects|keys' "$N/.claude.json")" '["/new","/old"]'
ok "staging cleaned up" sh -c "[ ! -e '$N/.migration-staging' ]"
ok "report and unpushed list" sh -c "[ -s '$N/Migration/report.txt' ] && grep -q 'proj/app' '$N/Migration/unpushed.txt'"
ok "logs on both Macs" sh -c "ls '$O'/Migration/migrate-*.log && ls '$N'/Migration/migrate-*.log"
ok "speed reported" has "$T/run1" "/s$"

run /bin/bash ./migrate.sh; cp "$T/out" "$T/run2"
ok "rerun skips finished phases" has "$T/run2" "already copied"
ok "rerun keeps history single" same "$(tr '\n' ' ' < "$N/.zsh_history")" "old-cmd new-cmd "
ok "rerun adds no second stash" same "$(git -C "$SN" stash list | wc -l | tr -d ' ')" 1

run /bin/bash ./migrate.sh --final-check
ok "final check: nothing missing" has "$T/out" "Nothing from the copied folders is missing"
echo later > "$O/Downloads/later.txt"; echo changed >> "$O/workspace/notes/n.md"
run /bin/bash ./migrate.sh --final-check
ok "final check: new file found" has "$T/out" "Missing on the new Mac: 1 "
ok "final check: changed file found" sh -c "grep -q 'Different on both (changed since the copy, on either Mac): 1' '$T/out'"

run /bin/bash ./migrate.sh --cleanup
ok "cleanup: key gone here" sh -c "[ ! -e '$O/.ssh/migration_rsync' ]"

echo
echo "$passed passed, $failed failed"
[ "$failed" -eq 0 ]
