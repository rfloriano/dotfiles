#!/bin/sh
#
# Check that this Mac is set up as the dotfiles describe. Safe to run any time:
# it only reads. Prints one line per check; exits 1 if any check fails.
#
#   ~/workspace/dotfiles/doctor.sh

DOTFILES="$HOME/workspace/dotfiles"
export PATH="/opt/homebrew/bin:$PATH"
unset GIT_SSH_COMMAND
fails=0
warns=0

pass() { printf '  \033[32mok\033[0m    %-28s %s\n' "$1" "$2"; }
fail() { printf '  \033[31mFAIL\033[0m  %-28s %s\n' "$1" "$2"; fails=$((fails + 1)); }
warn() { printf '  \033[33mwarn\033[0m  %-28s %s\n' "$1" "$2"; warns=$((warns + 1)); }
check() { # name, command that prints a value, expected-value test (shell pattern)
  value=$(sh -c "$2" 2>&1 | head -1)
  # shellcheck disable=SC2254  # the expected value is a pattern on purpose
  case $value in $3) pass "$1" "$value" ;; *) fail "$1" "${value:-(nothing)} — expected $3" ;; esac
}

echo "Homebrew"
check "brew" "brew --version" "Homebrew *"
check "Brewfile installed" "brew bundle check --no-upgrade --file=$DOTFILES/Brewfile >/dev/null 2>&1 && echo yes || echo 'no: run brew bundle check --verbose'" "yes"

echo "Shell and links"
for f in .zshrc .zshrc.bkp .gitconfig .gitignore_global .claude/settings.json .ssh/config; do
  # shellcheck disable=SC2088  # a label
  check "~/$f" "readlink $HOME/$f || echo 'not a link'" "$DOTFILES/*"
done
# shellcheck disable=SC2088  # a label
check "~/.zshrc.secrets mode" "stat -f %Lp $HOME/.zshrc.secrets" "600"
check "zsh starts cleanly" "out=\$(env -u TERM_PROGRAM zsh -i -c exit 2>&1); [ -z \"\$out\" ] && echo clean || echo \"\$out\"" "clean"
check "login shell" "dscl . -read ~ UserShell | awk '{print \$2}'" "/bin/zsh"

echo "macOS"
check "computer name" "scutil --get ComputerName" "rfloriano-mac"
check "key repeat" "defaults read -g KeyRepeat" "1"
check "natural scrolling off" "defaults read -g com.apple.swipescrolldirection" "0"
check "text replacements off" "defaults read -g NSUserDictionaryReplacementItemsEnabled" "0"
check "screenshots folder" "defaults read com.apple.screencapture location" "*/Desktop/Screenshots"
check "Dock on the left" "defaults read com.apple.dock orientation" "left"
check "Safari Develop menu" "defaults read com.apple.Safari IncludeDevelopMenu 2>/dev/null || echo 'unset: needs Full Disk Access, rerun osx/install.sh'" "1"
check "iCloud Desktop & Documents" "[ \"\$(defaults read com.apple.finder FXICloudDriveDesktop 2>/dev/null)\" = 1 ] && echo on || echo 'off: System Settings › your name › iCloud › iCloud Drive › Desktop & Documents Folders'" "on"
check "iTerm2 settings folder" "defaults read com.googlecode.iterm2 PrefsCustomFolder" "$DOTFILES/iterm2"

echo "GitHub and git"
check "ssh personal" "ssh -o BatchMode=yes -T git@github-rfloriano 2>&1 | cut -c1-15" "Hi rfloriano!*"
check "ssh work" "ssh -o BatchMode=yes -T git@github.com 2>&1 | cut -c1-18" "Hi rfloriano-tc!*"
check "gh accounts" "gh auth status 2>&1 | grep -c 'Logged in'" "2"
check "Proton Pass SSH agent" "SSH_AUTH_SOCK=$HOME/.ssh/proton-pass-agent.sock ssh-add -l 2>/dev/null | wc -l | tr -d ' '" "[1-9]*"
check "dotfiles remote" "git -C $DOTFILES remote get-url origin" "git@github-rfloriano:*"
t=$(mktemp -d)
git init -q "$t/p" && git -C "$t/p" remote add origin git@github-rfloriano:rfloriano/x.git
git init -q "$t/w" && git -C "$t/w" remote add origin git@github.com:tucowsinc/x.git
check "identity: personal repo" "git -C $t/p config user.email" "rflorianobr@gmail.com"
check "identity: work repo" "git -C $t/w config user.email" "rsilva@wavelo.com"
rm -rf "$t"

echo "Languages"
check "python" "env -u TERM_PROGRAM zsh -i -c 'python --version'" "Python 3.*"
check "python is the latest" "[ \"\$(env -u TERM_PROGRAM zsh -i -c 'python --version' 2>&1 | cut -d' ' -f2)\" = \"\$(pyenv latest -k 3)\" ] && echo yes || echo 'no: run python/install.sh'" "yes"
check "node" "env -u TERM_PROGRAM zsh -i -c 'node --version'" "v*"
check "go" "go version" "go version go*"
check "gopls" "env -u TERM_PROGRAM zsh -i -c 'gopls version'" "golang.org/x/tools/gopls*"
check "poetry" "env -u TERM_PROGRAM zsh -i -c 'poetry --version'" "Poetry*"

echo "Editors"
for e in cursor:cursor:Cursor vscode:code:Code; do
  name=${e%%:*} rest=${e#*:}
  cli=${rest%%:*} user="$HOME/Library/Application Support/${rest#*:}/User"
  command -v "$cli" >/dev/null || continue
  for f in settings.json keybindings.json snippets; do
    [ -e "$DOTFILES/editors/$name/$f" ] || continue
    check "$name $f" "readlink '$user/$f' || echo 'not a link: run editors/install.sh'" "$DOTFILES/*"
  done
  [ "$name" = cursor ] && check "cursor mcp.json" "readlink '$HOME/.cursor/mcp.json' || echo 'not a link: run editors/install.sh'" "$DOTFILES/*"
  [ -f "$DOTFILES/editors/$name/extensions.txt" ] || continue
  want=$(mktemp) have=$(mktemp)
  sed 's/#.*//; s/[[:space:]]*$//' "$DOTFILES/editors/$name/extensions.txt" | grep . | tr '[:upper:]' '[:lower:]' | sort -u > "$want"
  "$cli" --list-extensions 2>/dev/null | tr '[:upper:]' '[:lower:]' | sort -u > "$have"
  missing=$(comm -23 "$want" "$have") extra=$(comm -13 "$want" "$have")
  rm -f "$want" "$have"
  if [ -z "$missing" ]; then pass "$name extensions" "everything listed is installed"
  else fail "$name extensions" "$(printf '%s\n' "$missing" | wc -l | tr -d ' ') missing, e.g. $(printf '%s\n' "$missing" | head -1): run editors/install.sh"; fi
  [ -n "$extra" ] && warn "$name extensions not listed" "$(printf '%s\n' "$extra" | wc -l | tr -d ' '): $(printf '%s\n' "$extra" | head -4 | paste -sd, - | sed 's/,/, /g') (add them to editors/$name/extensions.txt)"
done

echo "Safety"
# Credential files: nobody else may read or write them.
open_files=$(cd "$HOME" && for p in .zshrc.secrets .netrc .pgpass .npmrc .pypirc .aws .aws-personal .gnupg .kube .serpro \
    .config/stripe .config/filezilla .config/temporal .config/ariadne .config/google-docs-mcp .ssh; do
  [ -e "$p" ] && find "$p" \( -type f -o -type d \) \( -perm +044 -o -perm +022 \) ! -name '*.pub' ! -name 'config' \
    ! -name 'known_hosts*' ! -name '.DS_Store' ! -type l 2>/dev/null
done | grep -v '^\.ssh$'
# Keychains are encrypted and readable by default; only writable by others is wrong.
find Library/Keychains -maxdepth 1 -type f -perm +022 2>/dev/null)
if [ -z "$open_files" ]; then pass "credentials private" "only you can read them"
else fail "credentials private" "$(printf '%s\n' "$open_files" | wc -l | tr -d ' ') open to others, e.g. ~/$(printf '%s\n' "$open_files" | head -1): chmod -R go-rwx <path>"; fi
# Migration access left open (on purpose until the user cleans up).
if grep -q 'migration-rsync$' "$HOME/.ssh/authorized_keys" 2>/dev/null; then
  warn "migration access" "a migration-rsync key is authorized: migrate.sh --cleanup on the old Mac when done"
elif nc -z -G 2 localhost 22 >/dev/null 2>&1; then
  warn "Remote Login" "on: System Settings › General › Sharing, turn it off unless you need it"
else pass "migration access" "closed"; fi
# Secrets in folders iCloud syncs.
synced=""
[ "$(defaults read com.apple.finder FXICloudDriveDesktop 2>/dev/null)" = 1 ] && synced="$HOME/Desktop $HOME/Documents"
synced="$synced $HOME/Library/Mobile Documents/com~apple~CloudDocs"
leaks=$(for d in $synced; do [ -d "$d" ] && find "$d" -maxdepth 4 \( -name '*.pem' -o -name '*.p12' -o -name '*.pfx' -o -name '*.key' \
  -o -name '.env' -o -name '*.env' -o -name '*export*.json' -o -name 'id_rsa*' -o -name 'id_ed25519*' -o -name '*.kdbx' \
  -o -name '*passphrase*' -o -name '*secret*' \) ! -name '*.pub' 2>/dev/null; done)
if [ -z "$leaks" ]; then pass "no secrets in iCloud" "Desktop, Documents, iCloud Drive"
else warn "secrets in iCloud folders" "$(printf '%s\n' "$leaks" | wc -l | tr -d ' '): $(printf '%s\n' "$leaks" | head -3 | sed "s#$HOME/#~/#" | paste -sd, - | sed 's/,/, /g')"; fi
# Brewfile drift: installed on request but not in the Brewfile.
tracked=$(mktemp)
{ grep -E "^(brew|cask|mas) " "$DOTFILES/Brewfile" | sed -E "s/, (link|args|restart_service).*//; s/'/\"/g"
  grep -v '^#' "$DOTFILES/homebrew/untracked-ok.txt"; } > "$tracked"
drift=$(brew bundle dump --file=- --no-vscode 2>/dev/null | grep -E '^(brew|cask|mas) ' | sed -E 's/, (link|args|restart_service).*//' | grep -vxF -f "$tracked")
rm -f "$tracked"
if [ -z "$drift" ]; then pass "Brewfile up to date" "everything installed is listed"
else warn "not in the Brewfile" "$(printf '%s\n' "$drift" | wc -l | tr -d ' '): $(printf '%s\n' "$drift" | head -4 | paste -sd, - | sed 's/,/, /g') (add them, or to homebrew/untracked-ok.txt)"; fi

echo
if [ "$fails" -eq 0 ]; then
  echo "All checks passed.$([ "$warns" -gt 0 ] && echo " $warns warning(s).")"
else
  echo "$fails check(s) failed.$([ "$warns" -gt 0 ] && echo " $warns warning(s).")"
  exit 1
fi
