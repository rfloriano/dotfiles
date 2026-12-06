#!/bin/sh
#
# SSH: link ~/.ssh/config and the public keys to this repo. Private keys are
# never here: they come from Proton Pass (SSH agent) or the migration bundle.

src="$HOME/workspace/dotfiles/ssh"
mkdir -p "$HOME/.ssh" && chmod 700 "$HOME/.ssh"

link() { # repo file, destination: link it, keeping anything different as a backup
  if [ -L "$2" ] && [ "$(readlink "$2")" = "$1" ]; then return; fi
  if [ -e "$2" ]; then
    cmp -s "$1" "$2" || { mv "$2" "$2.bak-$(date +%Y%m%d%H%M%S)"; echo "  Kept the previous $2 as $2.bak-*"; }
    rm -f "$2"
  fi
  ln -s "$1" "$2" && echo "  Linked $2"
}

link "$src/config" "$HOME/.ssh/config"
for pub in "$src"/*.pub; do
  link "$pub" "$HOME/.ssh/${pub##*/}"
done

# Proton Pass SSH agent, started at login by launchd. Needs pass-cli signed in
# (ssh/pass-login.sh); until then ssh has no keys, unless key files are in ~/.ssh.
PASS_CLI=$(command -v pass-cli || echo /opt/homebrew/bin/pass-cli)
label=me.rfloriano.proton-pass-ssh-agent
plist="$HOME/Library/LaunchAgents/$label.plist"
if [ -x "$PASS_CLI" ] && "$PASS_CLI" info >/dev/null 2>&1; then
  mkdir -p "$HOME/Library/LaunchAgents"
  cat > "$plist.new" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$label</string>
  <key>ProgramArguments</key>
  <array>
    <string>$PASS_CLI</string><string>ssh-agent</string><string>start</string>
    <string>--vault-name</string><string>Personal</string>
    <string>--socket-path</string><string>$HOME/.ssh/proton-pass-agent.sock</string>
  </array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>ThrottleInterval</key><integer>30</integer>
  <key>StandardErrorPath</key><string>$HOME/Library/Logs/proton-pass-ssh-agent.log</string>
</dict>
</plist>
PLIST
  if cmp -s "$plist.new" "$plist" && launchctl print "gui/$(id -u)/$label" >/dev/null 2>&1; then
    rm "$plist.new"
  else
    mv "$plist.new" "$plist"
    launchctl bootout "gui/$(id -u)/$label" 2>/dev/null
    launchctl bootstrap "gui/$(id -u)" "$plist" && echo "  Started the Proton Pass SSH agent (at login from now on)"
  fi
else
  echo "  Proton Pass SSH agent: run ~/workspace/dotfiles/ssh/pass-login.sh (signs in and starts it)"
fi
