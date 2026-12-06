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

pass() { printf '  \033[32mok\033[0m    %-28s %s\n' "$1" "$2"; }
fail() { printf '  \033[31mFAIL\033[0m  %-28s %s\n' "$1" "$2"; fails=$((fails + 1)); }
check() { # name, command that prints a value, expected-value test (shell pattern)
  value=$(sh -c "$2" 2>&1 | head -1)
  case $value in $3) pass "$1" "$value" ;; *) fail "$1" "${value:-(nothing)} — expected $3" ;; esac
}

echo "Homebrew"
check "brew" "brew --version" "Homebrew *"
check "Brewfile installed" "brew bundle check --no-upgrade --file=$DOTFILES/Brewfile >/dev/null 2>&1 && echo yes || echo 'no: run brew bundle check --verbose'" "yes"

echo "Shell and links"
for f in .zshrc .zshrc.bkp .gitconfig .gitignore_global .claude/settings.json .ssh/config; do
  check "~/$f" "readlink $HOME/$f || echo 'not a link'" "$DOTFILES/*"
done
check "~/.zshrc.secrets mode" "stat -f %Lp $HOME/.zshrc.secrets" "600"
check "zsh starts cleanly" "out=\$(env -u TERM_PROGRAM zsh -i -c exit 2>&1); [ -z \"\$out\" ] && echo clean || echo \"\$out\"" "clean"
check "login shell" "dscl . -read ~ UserShell | awk '{print \$2}'" "/bin/zsh"

echo "macOS"
check "computer name" "scutil --get ComputerName" "rfloriano-mac"
check "key repeat" "defaults read -g KeyRepeat" "1"
check "natural scrolling off" "defaults read -g com.apple.swipescrolldirection" "0"
check "screenshots folder" "defaults read com.apple.screencapture location" "$HOME/Desktop/Screenshots"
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

echo
if [ "$fails" -eq 0 ]; then
  echo "All checks passed."
else
  echo "$fails check(s) failed."
  exit 1
fi
