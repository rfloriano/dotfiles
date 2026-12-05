#!/bin/sh
#
# iTerm2 loads its settings from this folder and saves changes back here.
# Written while iTerm2 isn't running, or iTerm2 overwrites them when it quits.

if pgrep -xq iTerm2; then
  echo "  iTerm2 is running: quit it and run iterm2/install.sh again"
  exit 0
fi
defaults write com.googlecode.iterm2 LoadPrefsFromCustomFolder -bool true
defaults write com.googlecode.iterm2 PrefsCustomFolder -string "$HOME/workspace/dotfiles/iterm2"
defaults write com.googlecode.iterm2 NoSyncNeverRemindPrefsChangesLostForFile -bool true
defaults write com.googlecode.iterm2 NoSyncNeverRemindPrefsChangesLostForFile_selection -int 0
