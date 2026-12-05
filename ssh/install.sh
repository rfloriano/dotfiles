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
