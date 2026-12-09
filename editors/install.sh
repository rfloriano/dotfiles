#!/bin/sh
#
# Cursor and VS Code: link their settings from this repo and install the
# extensions it lists. Cursor keeps all of this only on disk (no account sync),
# so the repo is the copy that moves to a new Mac.
#
#   editors/<editor>/settings.json, keybindings.json, snippets/
#       linked into ~/Library/Application Support/<Cursor|Code>/User
#   editors/cursor/mcp.json
#       linked to ~/.cursor/mcp.json (Cursor's MCP servers)
#   editors/<editor>/extensions.txt
#       one extension ID per line; the missing ones are installed
#
# An editor that isn't installed is skipped. A file it already had is kept as a
# backup. No secrets in settings.json: reference an environment variable.

DOTFILES="$HOME/workspace/dotfiles"
export PATH="/opt/homebrew/bin:$PATH"

link() { # src, dst
  [ -e "$1" ] || return 0
  [ -L "$2" ] && [ "$(readlink "$2")" = "$1" ] && return 0
  mkdir -p "$(dirname "$2")"
  if [ -d "$2" ] && [ ! -L "$2" ] && [ -z "$(ls -A "$2")" ]; then
    rmdir "$2"                                    # the empty folder the editor made
  elif [ -e "$2" ] || [ -L "$2" ]; then
    mv "$2" "$2.bak-$(date +%Y%m%d%H%M%S)"
    echo "  Kept the previous $(basename "$2") as $2.bak-*"
  fi
  ln -s "$1" "$2" && echo "  Linked $2"
}

# editor folder in this repo : command line tool : folder in Application Support
for e in cursor:cursor:Cursor vscode:code:Code; do
  name=${e%%:*} rest=${e#*:}
  cli=${rest%%:*} user="$HOME/Library/Application Support/${rest#*:}/User"
  src="$DOTFILES/editors/$name"
  command -v "$cli" >/dev/null || { echo "  $name: not installed, skipped"; continue; }
  for f in settings.json keybindings.json snippets; do
    link "$src/$f" "$user/$f"
  done
  [ "$name" = cursor ] && link "$src/mcp.json" "$HOME/.cursor/mcp.json"
  [ -f "$src/extensions.txt" ] || continue
  have=$("$cli" --list-extensions 2>/dev/null | tr '[:upper:]' '[:lower:]')
  sed 's/#.*//; s/[[:space:]]*$//' "$src/extensions.txt" | grep . | while IFS= read -r x; do
    printf '%s\n' "$have" | grep -qxF "$(printf '%s' "$x" | tr '[:upper:]' '[:lower:]')" && continue
    if "$cli" --install-extension "$x" >/dev/null 2>&1; then echo "  $name: installed $x"
    else echo "  $name: couldn't install $x (try: $cli --install-extension $x)"; fi
  done
done
