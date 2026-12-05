#!/bin/sh
#
# oh-my-zsh + the custom plugins listed in zsh/zshrc.symlink

ZSH_DIR="$HOME/.oh-my-zsh"
CUSTOM_PLUGINS="$ZSH_DIR/custom/plugins"

if [ ! -d "$ZSH_DIR" ]; then
  echo "  Installing oh-my-zsh (keeping the dotfiles zshrc)."
  sh -c "$(curl -fsSL https://raw.githubusercontent.com/ohmyzsh/ohmyzsh/master/tools/install.sh)" "" --unattended --keep-zshrc
fi

clone_plugin () {
  name=$1 url=$2
  if [ ! -d "$CUSTOM_PLUGINS/$name" ]; then
    git clone --depth 1 "$url" "$CUSTOM_PLUGINS/$name"
  fi
}

clone_plugin zsh-completions https://github.com/zsh-users/zsh-completions
clone_plugin zsh-syntax-highlighting https://github.com/zsh-users/zsh-syntax-highlighting
