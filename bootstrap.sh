#!/bin/sh
#
# Set up this Mac from the dotfiles. Run it in Terminal (it asks for your
# password once, and pauses for a few things only you can do):
#
#   xcode-select --install
#   git clone https://github.com/rfloriano/dotfiles.git ~/workspace/dotfiles
#   ~/workspace/dotfiles/bootstrap.sh
#
# It first asks whether this is a fresh setup or a move from another Mac; when
# moving, it turns on Remote Login, shows this Mac's addresses and waits while
# migrate.sh runs on the old Mac. Safe to run again: every step skips what's
# already done.

cd "$(dirname "$0")" || exit 1
DOTFILES=$(pwd -P)
[ "$DOTFILES" = "$HOME/workspace/dotfiles" ] ||
  echo "  Warning: the symlinks and iTerm2 expect the repo at ~/workspace/dotfiles"

step() { printf '\n\033[1m› %s\033[0m\n' "$1"; }
pause() { printf '  %s\n  Press Enter when done (or to skip). ' "$1"; read -r _ </dev/tty; }

if [ ! -t 0 ]; then
  echo "Run bootstrap.sh in Terminal: it needs your password and a few confirmations."
  exit 1
fi

step "Fresh setup, or moving from another Mac?"
sh ./migrate/addresses.sh
echo "  1. Set this Mac up fresh"
echo "  2. Move from another Mac: after the setup, the old Mac sends everything (migrate.sh)"
printf '  1 or 2? [1] '
read -r MODE </dev/tty
[ "$MODE" = 2 ] && MODE=move || MODE=fresh
[ "$MODE" = move ] && echo "  Connect the Macs with a Thunderbolt cable now, if you have one: it's the fastest link."

step "Your password, once (kept valid until bootstrap finishes)"
sudo -v || exit 1
while true; do sudo -n true; sleep 50; kill -0 "$$" 2>/dev/null || exit; done 2>/dev/null &

step "Full Disk Access for this terminal (for Safari's settings and browser data)"
if ls "$HOME/Library/Safari" >/dev/null 2>&1; then
  echo "  ok"
else
  open "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles"
  echo "  Turn on Full Disk Access for ${TERM_PROGRAM:-this terminal}, then quit it (⌘Q),"
  echo "  reopen it and run bootstrap.sh again. Or press Enter to go on without it:"
  pause "Safari's settings will be skipped until you rerun osx/install.sh."
fi

step "App Store sign-in (for the App Store apps in the Brewfile)"
open -a "App Store"
pause "Sign in to the App Store with your Apple ID."

step "Old shell profiles"
rm -f ~/.profile ~/.bashrc ~/.zprofile

step "Homebrew"
./homebrew/install.sh
if [ -x /opt/homebrew/bin/brew ]; then
  eval "$(/opt/homebrew/bin/brew shellenv)"
elif [ -x /usr/local/bin/brew ]; then
  eval "$(/usr/local/bin/brew shellenv)"
fi

step "Trust the Brewfile's third-party taps"
{ grep "^tap '" Brewfile | cut -d"'" -f2
  grep -E "^(brew|cask) '[^'/]+/[^'/]+/" Brewfile | cut -d"'" -f2 | cut -d/ -f1-2
} | sort -u | while IFS= read -r tap; do
  brew tap "$tap" >/dev/null && brew trust "$tap" >/dev/null 2>&1
  echo "  $tap"
done

step "Links (~/.zshrc, ~/.gitconfig, ...)"
./dotfiles.sh

step "Brewfile and every */install.sh"
./installall.sh

step "Dock"
sh osx/dock.sh

if [ "$MODE" = move ]; then
  step "Moving from the old Mac"
  sudo systemsetup -f -setremotelogin on >/dev/null 2>&1 && echo "  Remote Login on (migrate.sh --cleanup reminds you to turn it off after)" ||
    { echo "  Turn on Remote Login: System Settings › General › Sharing"; open "x-apple.systempreferences:com.apple.Sharing-Settings.extension"; }
  echo "  Also there, in the ⓘ next to Remote Login: \"Allow full disk access for remote users\" on,"
  echo "  or macOS keeps the copy out of Downloads, Movies, Music... (migrate.sh checks and stops)."
  echo "  Turn it off again after the migration."
  open "x-apple.systempreferences:com.apple.Sharing-Settings.extension"
  sh ./migrate/addresses.sh
  echo "  On the old Mac, in Terminal:"
  echo "      git -C ~/workspace/dotfiles pull && ~/workspace/dotfiles/migrate.sh"
  echo "  It finds this Mac by name and picks the fastest link (Thunderbolt cable, then Ethernet,"
  echo "  then Wi-Fi): confirm the name and the address match the ones above."
  marker=$(mktemp)
  echo "  Waiting for the migration: this continues by itself when it's done (or press Enter)."
  while :; do
    [ "$HOME/Migration/report.txt" -nt "$marker" ] && { echo "  Migration done."; break; }
    # shellcheck disable=SC3045  # macOS's sh is bash: read -t works
    read -r -t 15 _ </dev/tty && break
  done
  rm -f "$marker"
  [ -f "$HOME/Migration/report.txt" ] && echo "  Read ~/Migration/report.txt (what wasn't copied) and ~/Migration/unpushed.txt."
fi

step "Things only you can do"
cat <<'EOF'
  1. Sign in: Proton Pass, 1Password (work), Brave and Chrome sync, Claude app.
     iCloud: System Settings › your name › iCloud › iCloud Drive › Desktop & Documents Folders on.
  2. SSH: ~/workspace/dotfiles/ssh/pass-login.sh (signs in to pass-cli; Proton Pass serves the keys).
  3. gh auth login -h github.com -p ssh --skip-ssh-key -w   (rfloriano, then rfloriano-tc)
  4. Claude Code: claude, then claude-work; /login in each.
  5. iTerm2 › Install Claude Code Integration (puts the status hooks back).
  6. Licences and permissions: Rectangle Pro (import rectangle/RectangleProConfig.json),
     Accessibility prompts, WireGuard tunnels (Import Tunnel(s) from File).
EOF
pause "Do what you can now; doctor.sh shows what's left."

step "Checks"
./doctor.sh

step "Restart"
echo "  Some settings (natural scrolling, trackpad, keyboard) apply only after a restart."
printf '  Restart now? [y/N] '
read -r answer </dev/tty
case $answer in
  [yY]*) sudo shutdown -r now ;;
  *) echo "  Restart later to apply everything." ;;
esac
