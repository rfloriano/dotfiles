#!/bin/sh
#
# Claude Code: link ~/.claude/settings.json to the tracked claude/settings.json.
# Secrets don't go in it: export them from ~/.zshrc.secrets instead (Claude Code
# inherits the shell's environment). An existing file is kept as a backup.

src="$HOME/workspace/dotfiles/claude/settings.json"
dst="$HOME/.claude/settings.json"

mkdir -p "$HOME/.claude"
if [ -L "$dst" ] && [ "$(readlink "$dst")" = "$src" ]; then
  exit 0
fi
if [ -e "$dst" ] || [ -L "$dst" ]; then
  mv "$dst" "$dst.bak-$(date +%Y%m%d%H%M%S)"
  echo "  Kept the previous Claude settings as $dst.bak-*"
fi
ln -s "$src" "$dst"
echo "  Linked $dst"
